import Foundation
import UIKit
import AVFoundation
import CoreMedia
import CoreImage
import WebRTC

final class NativeKVMDClient {
    private(set) var endpoint: NativeEndpoint
    private let transport: NativeDeviceTransport
    private let ownsTransport: Bool
    private let cookieJar: NativeCookieJar
    private var closed = false
    private(set) var token: String?

    init(endpoint: NativeEndpoint, transport: NativeDeviceTransport? = nil,
         cookieJar: NativeCookieJar = NativeCookieJar()) {
        self.endpoint = endpoint
        self.cookieJar = cookieJar
        if let transport {
            self.transport = transport
            self.ownsTransport = false
        } else {
            self.transport = NativeURLSessionTransport(timeout: 15)
            self.ownsTransport = true
        }
    }

    deinit {
        close()
    }

    func close() {
        guard !closed else { return }
        closed = true
        if ownsTransport { transport.close() }
        cookieJar.clear()
    }

    func routingCookie(for url: URL) -> String? {
        cookieJar.cookieHeader(for: url)
    }

    private func sameOrigin(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https",
              url.host?.lowercased() == endpoint.host,
              (url.port ?? 443) == endpoint.port,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    private func recordBootstrap(_ statusCode: Int, _ category: NativeBootstrapCategory) {
        Diagnostics.shared.record(.nativeRelayBootstrap(statusCode: statusCode, category: category))
    }

    private func recordAuth(_ statusCode: Int, _ category: NativeDeviceAuthCategory) {
        Diagnostics.shared.record(.nativeDeviceAuth(statusCode: statusCode, category: category))
    }

    private func ensureActive() throws {
        if closed || Task.isCancelled { throw NativeSessionError.cancelled }
    }

    private func bootstrapRelayIfNeeded() async throws -> URL {
        guard !endpoint.isLocal else {
            return endpoint.relayEntry ?? endpoint.origin
        }
        guard let entry = endpoint.relayEntry else {
            recordBootstrap(0, .httpFailure)
            throw NativeSessionError.relayUnavailable
        }
        var current = entry
        var redirects = 0
        while true {
            try ensureActive()
            var request = URLRequest(url: current)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue("text/html,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            if let cookie = cookieJar.cookieHeader(for: current) {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            let response: HTTPURLResponse
            do {
                let output = try await transport.send(request)
                try ensureActive()
                response = output.1
            } catch is CancellationError {
                recordBootstrap(0, .cancelled)
                throw NativeSessionError.cancelled
            } catch let error as URLError where error.code == .cancelled {
                recordBootstrap(0, .cancelled)
                throw NativeSessionError.cancelled
            } catch let error as NativeSessionError {
                if error == .cancelled {
                    recordBootstrap(0, .cancelled)
                    throw error
                }
                recordBootstrap(0, .network)
                throw NativeSessionError.loginUnavailable
            } catch {
                recordBootstrap(0, .network)
                throw NativeSessionError.loginUnavailable
            }
            guard sameOrigin(response.url ?? current) else {
                recordBootstrap(response.statusCode, .httpFailure)
                throw NativeSessionError.invalidOrigin
            }
            cookieJar.absorb(response: response, for: current)
            if (300..<400).contains(response.statusCode) {
                guard let location = NativeSetCookieParser.header("Location", from: response),
                      let next = NativeRelayBootstrap.redirectURL(
                        location, relativeTo: current, endpoint: endpoint) else {
                    recordBootstrap(response.statusCode, .redirectBlocked)
                    throw NativeSessionError.relayUnavailable
                }
                guard redirects < NativeRelayBootstrap.maxRedirects else {
                    recordBootstrap(response.statusCode, .redirectLimit)
                    throw NativeSessionError.relayUnavailable
                }
                redirects += 1
                current = next
                continue
            }
            guard (200..<300).contains(response.statusCode) else {
                recordBootstrap(response.statusCode, .httpFailure)
                throw NativeSessionError.relayUnavailable
            }
            recordBootstrap(response.statusCode, redirects > 0 ? .redirectFollowed : .success)
            return current
        }
    }

    private func recordPreflight(_ statusCode: Int, probe: NativeRelayProbe, route: NativeRelayRoute,
                                 flags: (routeCookie: Bool, cloudSession: Bool),
                                 category: NativeRelayPreflightCategory) {
        Diagnostics.shared.record(.nativeRelayPreflight(statusCode: statusCode, probe: probe, route: route,
                                                       routeCookie: flags.routeCookie,
                                                       cloudSession: flags.cloudSession,
                                                       category: category))
    }

    private func probeRequest(_ candidate: NativeEndpoint, path: String, probe: NativeRelayProbe,
                              route: NativeRelayRoute) async throws -> (Data, HTTPURLResponse) {
        try ensureActive()
        guard let url = candidate.httpURL(path: path) else {
            throw NativeSessionError.invalidOrigin
        }
        let flags = cookieJar.cookieFlags(for: url)
        let request = NativeHTTP.request(url: url, method: "GET", accept: "application/json",
                                         timeout: 10, routingCookie: cookieJar.cookieHeader(for: url))
        let output: (Data, HTTPURLResponse)
        do {
            output = try await transport.send(request)
            try ensureActive()
        } catch is CancellationError {
            recordPreflight(0, probe: probe, route: route, flags: flags, category: .cancelled)
            throw NativeSessionError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            recordPreflight(0, probe: probe, route: route, flags: flags, category: .cancelled)
            throw NativeSessionError.cancelled
        } catch let error as NativeSessionError {
            if error == .cancelled {
                recordPreflight(0, probe: probe, route: route, flags: flags, category: .cancelled)
                throw error
            }
            recordPreflight(0, probe: probe, route: route, flags: flags, category: .network)
            throw NativeSessionError.loginUnavailable
        } catch {
            recordPreflight(0, probe: probe, route: route, flags: flags, category: .network)
            throw NativeSessionError.loginUnavailable
        }
        let (data, http) = output
        guard sameOrigin(http.url ?? url) else {
            recordPreflight(http.statusCode, probe: probe, route: route, flags: flags, category: .gateway)
            throw NativeSessionError.invalidOrigin
        }
        cookieJar.absorb(response: http, for: url)
        return (data, http)
    }

    private static func isKVMDInitResponse(_ data: Data, statusCode: Int) -> Bool {
        guard statusCode == 200,
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any],
              object["ok"] as? Bool == true,
              let result = object["result"] as? [String: Any],
              result["is_inited"] as? Bool != nil else { return false }
        return true
    }

    private static func isKVMDAuthCheckResponse(_ data: Data, statusCode: Int) -> Bool {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any],
              let ok = object["ok"] as? Bool,
              let result = object["result"] as? [String: Any] else { return false }
        if statusCode == 200, ok { return true }
        guard statusCode == 401 || statusCode == 403, !ok,
              let error = result["error"] as? String, !error.isEmpty else { return false }
        return true
    }

    private func probeBase(_ candidate: NativeEndpoint, route: NativeRelayRoute) async throws -> Bool {
        let initProbe = try await probeRequest(candidate, path: "/api/init/is_inited",
                                               probe: .initState, route: route)
        let status = initProbe.1.statusCode
        if Self.isKVMDInitResponse(initProbe.0, statusCode: status) {
            let flags = cookieJar.cookieFlags(for: candidate.httpURL(path: "/api/auth/login") ?? candidate.origin)
            recordPreflight(status, probe: .initState, route: route, flags: flags, category: .success)
            return true
        }
        guard status == 404 || status == 405 else {
            let flags = cookieJar.cookieFlags(for: candidate.httpURL(path: "/api/auth/login") ?? candidate.origin)
            recordPreflight(status, probe: .initState, route: route, flags: flags, category: .gateway)
            throw NativeSessionError.relayUnavailable
        }
        let missingFlags = cookieJar.cookieFlags(for: candidate.httpURL(path: "/api/auth/check") ?? candidate.origin)
        recordPreflight(status, probe: .initState, route: route, flags: missingFlags, category: .routeMissing)
        let checkProbe = try await probeRequest(candidate, path: "/api/auth/check",
                                                probe: .authCheck, route: route)
        let checkStatus = checkProbe.1.statusCode
        let checkFlags = cookieJar.cookieFlags(for: candidate.httpURL(path: "/api/auth/check") ?? candidate.origin)
        if Self.isKVMDAuthCheckResponse(checkProbe.0, statusCode: checkStatus) {
            recordPreflight(checkStatus, probe: .authCheck, route: route, flags: checkFlags, category: .success)
            return true
        }
        if checkStatus == 404 || checkStatus == 405 {
            recordPreflight(checkStatus, probe: .authCheck, route: route, flags: checkFlags, category: .routeMissing)
            return false
        }
        recordPreflight(checkStatus, probe: .authCheck, route: route, flags: checkFlags, category: .gateway)
        throw NativeSessionError.relayUnavailable
    }

    private func preflightRelay(landingURL: URL) async throws -> NativeEndpoint {
        var prefixes: [String] = []
        if let directory = NativeEndpoint.directoryPrefix(from: landingURL) {
            prefixes.append(directory)
        }
        if !prefixes.contains("/") { prefixes.append("/") }
        for prefix in prefixes {
            try ensureActive()
            guard let candidate = endpoint.withRoutePrefix(prefix) else { continue }
            let route: NativeRelayRoute = prefix == "/" ? .root : .prefixed
            if try await probeBase(candidate, route: route) {
                return candidate
            }
        }
        throw NativeSessionError.relayUnavailable
    }

    func login(password: String) async throws -> String {
        do {
            try ensureActive()
            if !endpoint.isLocal {
                let landing = try await bootstrapRelayIfNeeded()
                try ensureActive()
                let verified = try await preflightRelay(landingURL: landing)
                try ensureActive()
                endpoint = verified
            }
            guard let url = endpoint.httpURL(path: "/api/auth/login") else {
                throw NativeSessionError.invalidOrigin
            }
            var request = NativeHTTP.request(
                url: url, method: "POST",
                body: NativeFormEncoder.loginBody(user: "admin", password: password, expire: 0),
                contentType: "application/x-www-form-urlencoded", timeout: 15,
                routingCookie: cookieJar.cookieHeader(for: url))
            if !endpoint.isLocal {
                request.setValue("https://\(endpoint.host)", forHTTPHeaderField: "Origin")
                request.setValue(endpoint.refererString, forHTTPHeaderField: "Referer")
            }
            try ensureActive()
            let output: (Data, HTTPURLResponse)
            do {
                output = try await transport.send(request)
                try ensureActive()
            } catch is CancellationError {
                recordAuth(0, .cancelled)
                throw NativeSessionError.cancelled
            } catch let error as URLError where error.code == .cancelled {
                recordAuth(0, .cancelled)
                throw NativeSessionError.cancelled
            } catch let error as NativeSessionError {
                if error == .cancelled {
                    recordAuth(0, .cancelled)
                    throw error
                }
                recordAuth(0, .network)
                throw NativeSessionError.loginUnavailable
            } catch {
                recordAuth(0, .network)
                throw NativeSessionError.loginUnavailable
            }
            let (data, http) = output
            guard sameOrigin(http.url) else {
                throw NativeSessionError.invalidOrigin
            }
            let setCookies = NativeSetCookieParser.headerValues(from: http)
            cookieJar.absorb(response: http, for: url)
            let classified = NativeLoginParser.classify(data: data, statusCode: http.statusCode,
                                                        setCookieHeaders: setCookies, requestURL: url)
            recordAuth(http.statusCode, classified.category)
            switch classified.result {
            case .success(let value):
                token = value
                return value
            case .failure(let error):
                throw error
            }
        } catch let error as NativeSessionError {
            throw error
        } catch is CancellationError {
            throw NativeSessionError.cancelled
        } catch {
            throw NativeSessionError.loginUnavailable
        }
    }

    struct APIResponse {
        let data: Data
        let statusCode: Int
    }

    func authenticatedAPI(method: String, path: String, query: [URLQueryItem] = [],
                          body: Data? = nil, contentType: String? = nil,
                          timeout: TimeInterval = 12) async throws -> APIResponse {
        try ensureActive()
        guard let token, let url = endpoint.httpURL(path: path, query: query), sameOrigin(url) else {
            throw NativeSessionError.invalidOrigin
        }
        let request = NativeHTTP.request(url: url, method: method, token: token, body: body,
                                         contentType: contentType, timeout: timeout,
                                         routingCookie: cookieJar.cookieHeader(for: url))
        do {
            let (data, http) = try await transport.send(request)
            try ensureActive()
            guard sameOrigin(http.url) else { throw NativeSessionError.invalidOrigin }
            cookieJar.absorb(response: http, for: url)
            return APIResponse(data: data, statusCode: http.statusCode)
        } catch let error as NativeSessionError {
            throw error
        } catch is CancellationError {
            throw NativeSessionError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw NativeSessionError.cancelled
        } catch {
            throw NativeSessionError.loginUnavailable
        }
    }

    func turnServers() async -> [NativeIceServer] {
        guard !closed, !Task.isCancelled, let token,
              let url = endpoint.httpURL(path: "/api/turn/get_turn") else { return [] }
        let request = NativeHTTP.request(url: url, method: "GET", token: token, timeout: 8,
                                         routingCookie: cookieJar.cookieHeader(for: url))
        do {
            try ensureActive()
            let (data, response) = try await transport.send(request)
            try ensureActive()
            guard let http = response as? HTTPURLResponse, sameOrigin(http.url) else { return [] }
            cookieJar.absorb(response: http, for: url)
            return NativeTurnParser.parse(data: data, statusCode: http.statusCode)
        } catch {
            return []
        }
    }
}

final class NativeFallbackSocket {
    var onReady: ((Bool) -> Void)?
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private var closed = false
    private var ready = false
    private var pingTimer: Timer?
    private var queue: [String] = []
    private var sending = false

    var isReady: Bool { ready && !closed }

    init?(endpoint: NativeEndpoint, token: String, routingCookie: String? = nil) {
        guard let url = endpoint.websocketURL(path: "/api/ws", token: token) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
        self.session = session
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if let cookie = NativeHTTP.cookieHeader(routingCookie: routingCookie, token: token) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        request.setValue(token, forHTTPHeaderField: "token")
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        listen()
        sendPing()
    }

    deinit {
        pingTimer?.invalidate()
    }

    private func listen() {
        guard !closed else { return }
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                switch result {
                case .success:
                    self.listen()
                case .failure:
                    self.setReady(false)
                }
            }
        }
    }

    private func sendPing() {
        guard !closed else { return }
        let text = "{\"event_type\":\"ping\",\"event\":{}}"
        task.send(.string(text)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                if error == nil {
                    self.setReady(true)
                    self.schedulePing()
                } else {
                    self.setReady(false)
                }
            }
        }
    }

    private func schedulePing() {
        pingTimer?.invalidate()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            guard let self, !self.closed else { return }
            self.task.send(.string("{\"event_type\":\"ping\",\"event\":{}}")) { _ in }
        }
        RunLoop.main.add(timer, forMode: .common)
        pingTimer = timer
    }

    private func setReady(_ value: Bool) {
        guard ready != value else { return }
        ready = value
        onReady?(value)
        if value { drain() }
    }

    func enqueue(_ text: String) {
        guard !closed, ready else { return }
        queue.append(text)
        drain()
    }

    private func drain() {
        guard !closed, ready, !sending, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        sending = true
        task.send(.string(next)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                self.sending = false
                if error != nil {
                    self.setReady(false)
                } else {
                    self.drain()
                }
            }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        ready = false
        pingTimer?.invalidate()
        pingTimer = nil
        queue.removeAll()
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

enum NativeWebRTCFrameConverter {
    static func pixelBuffer(from frame: RTCVideoFrame) -> CVPixelBuffer? {
        pixelBuffer(from: frame.buffer, rotationRawValue: frame.rotation.rawValue)
    }

    static func pixelBuffer(from buffer: RTCVideoFrameBuffer,
                            rotationRawValue: Int = 0) -> CVPixelBuffer? {
        if let cv = buffer as? RTCCVPixelBuffer {
            let source = cv.pixelBuffer
            let width = CVPixelBufferGetWidth(source)
            let height = CVPixelBufferGetHeight(source)
            if rotationRawValue == 0, !cv.requiresCropping(), width > 0, height > 0 {
                return source
            }
        }
        let i420 = buffer.toI420()
        let width = Int(i420.width)
        let height = Int(i420.height)
        return makeNV12(width: width, height: height,
                        dataY: i420.dataY, strideY: Int(i420.strideY),
                        dataU: i420.dataU, strideU: Int(i420.strideU),
                        dataV: i420.dataV, strideV: Int(i420.strideV))
    }

    static func makeNV12(width: Int, height: Int,
                         dataY: UnsafePointer<UInt8>, strideY: Int,
                         dataU: UnsafePointer<UInt8>, strideU: Int,
                         dataV: UnsafePointer<UInt8>, strideV: Int) -> CVPixelBuffer? {
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        let chromaWidth = (width + 1) / 2
        let chromaHeight = (height + 1) / 2
        guard strideY >= width, strideU >= chromaWidth, strideV >= chromaWidth else { return nil }
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var created: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  attributes as CFDictionary, &created) == kCVReturnSuccess,
              let output = created else { return nil }
        guard CVPixelBufferLockBaseAddress(output, CVPixelBufferLockFlags(rawValue: 0)) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let baseY = CVPixelBufferGetBaseAddressOfPlane(output, 0),
              let baseUV = CVPixelBufferGetBaseAddressOfPlane(output, 1) else { return nil }
        let dstStrideY = CVPixelBufferGetBytesPerRowOfPlane(output, 0)
        let dstStrideUV = CVPixelBufferGetBytesPerRowOfPlane(output, 1)
        guard dstStrideY >= width, dstStrideUV >= chromaWidth * 2 else { return nil }
        for y in 0..<height {
            let src = dataY.advanced(by: y * strideY)
            let dst = baseY.advanced(by: y * dstStrideY).assumingMemoryBound(to: UInt8.self)
            dst.update(from: src, count: width)
        }
        for y in 0..<chromaHeight {
            let srcU = dataU.advanced(by: y * strideU)
            let srcV = dataV.advanced(by: y * strideV)
            let dst = baseUV.advanced(by: y * dstStrideUV).assumingMemoryBound(to: UInt8.self)
            for x in 0..<chromaWidth {
                dst[x * 2] = srcU[x]
                dst[x * 2 + 1] = srcV[x]
            }
        }
        return output
    }
}

final class NativeWebRTCVideoRenderer: NSObject, RTCVideoRenderer {
    let videoView: DirectVideoView
    var onFirstFrame: ((CGSize) -> Void)?
    var onFrameSize: ((CGSize) -> Void)?
    var onDisplayFailure: (() -> Void)?
    var enqueueHandler: (CMSampleBuffer, AVSampleBufferDisplayLayer) -> Bool = {
        NativeVideoDisplay.enqueue($0, on: $1)
    }
    private let lock = NSLock()
    private let conversionQueue = DispatchQueue(label: "io.github.luojuly.GLKVMTouch.webrtc.render", qos: .userInitiated)
    private let snapshotQueue = DispatchQueue(label: "io.github.luojuly.GLKVMTouch.webrtc.snapshot", qos: .userInitiated)
    private var pendingFrame: (buffer: RTCVideoFrameBuffer, timeStampNs: Int64, rotationRawValue: Int)?
    private var pendingDisplay: (sample: CMSampleBuffer, size: CGSize, generation: Int)?
    private var latestSnapshotFrame: RTCVideoFrame?
    private var processing = false
    private var displayScheduled = false
    private var closed = false
    private var generation = 0
    private var firstReceivedLogged = false
    private var firstEnqueuedLogged = false
    private var displayFailureReported = false
    private var lastNotifiedSize: CGSize?

    init(frame: CGRect = CGRect(x: 0, y: 0, width: 16, height: 16)) {
        videoView = DirectVideoView(frame: frame)
        super.init()
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        accept(buffer: frame.buffer, timeStampNs: frame.timeStampNs,
               rotationRawValue: frame.rotation.rawValue, snapshotFrame: frame)
    }

    func renderForTesting(buffer: RTCVideoFrameBuffer, timeStampNs: Int64 = 1) {
        accept(buffer: buffer, timeStampNs: timeStampNs, rotationRawValue: 0, snapshotFrame: nil)
    }

    func renderTestPixelBuffer(_ pixelBuffer: CVPixelBuffer) {
        renderForTesting(buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer), timeStampNs: 1)
    }

    private func accept(buffer: RTCVideoFrameBuffer, timeStampNs: Int64,
                        rotationRawValue: Int, snapshotFrame: RTCVideoFrame?) {
        var logFirst = false
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        if let snapshotFrame { latestSnapshotFrame = snapshotFrame }
        if !firstReceivedLogged {
            firstReceivedLogged = true
            logFirst = true
        }
        pendingFrame = (buffer, timeStampNs, rotationRawValue)
        let shouldStart = !processing
        if shouldStart { processing = true }
        let token = generation
        lock.unlock()
        if logFirst { Diagnostics.shared.record(.nativeVideoFrame(stage: .firstReceived)) }
        if shouldStart {
            conversionQueue.async { [weak self] in self?.drainPendingFrames(generation: token) }
        }
    }

    private func drainPendingFrames(generation token: Int) {
        while true {
            lock.lock()
            if closed || generation != token {
                processing = false
                pendingFrame = nil
                lock.unlock()
                return
            }
            guard let frame = pendingFrame else {
                processing = false
                lock.unlock()
                return
            }
            pendingFrame = nil
            lock.unlock()
            guard let pixelBuffer = NativeWebRTCFrameConverter.pixelBuffer(
                from: frame.buffer, rotationRawValue: frame.rotationRawValue) else { continue }
            let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
            guard size.width > 0, size.height > 0 else { continue }
            let timestamp = max(0, frame.timeStampNs)
            let sample = NativeVideoDisplay.makeSampleBuffer(
                pixelBuffer: pixelBuffer,
                presentationTimeStamp: CMTime(value: timestamp, timescale: 1_000_000_000))
            guard let sample else { continue }
            var schedule = false
            lock.lock()
            if closed || generation != token {
                processing = false
                pendingFrame = nil
                lock.unlock()
                return
            }
            pendingDisplay = (sample, size, token)
            if !displayScheduled {
                displayScheduled = true
                schedule = true
            }
            lock.unlock()
            if schedule {
                DispatchQueue.main.async { [weak self] in self?.drainPendingDisplay() }
            }
        }
    }

    private func drainPendingDisplay() {
        lock.lock()
        let item = pendingDisplay
        pendingDisplay = nil
        displayScheduled = false
        let token = generation
        let isClosedNow = closed
        lock.unlock()
        guard let item, !isClosedNow, item.generation == token else { return }
        let layer = videoView.displayLayer
        if enqueueHandler(item.sample, layer) {
            videoView.recordingFrame?(item.sample)
            var logEnqueued = false
            var notifyFirst = false
            var notifySize = false
            lock.lock()
            if !closed, generation == token {
                if !firstEnqueuedLogged {
                    firstEnqueuedLogged = true
                    logEnqueued = true
                }
                if lastNotifiedSize == nil {
                    lastNotifiedSize = item.size
                    notifyFirst = true
                } else if lastNotifiedSize != item.size {
                    lastNotifiedSize = item.size
                    notifySize = true
                }
            }
            lock.unlock()
            if logEnqueued { Diagnostics.shared.record(.nativeVideoFrame(stage: .firstEnqueued)) }
            if notifyFirst {
                onFirstFrame?(item.size)
            } else if notifySize {
                onFrameSize?(item.size)
            }
        } else if layer.status == .failed {
            var report = false
            lock.lock()
            if !closed, generation == token, !displayFailureReported {
                displayFailureReported = true
                report = true
            }
            lock.unlock()
            if report {
                Diagnostics.shared.record(.nativeVideoFrame(stage: .displayFailed))
                onDisplayFailure?()
            }
        } else {
            var retry = false
            lock.lock()
            if !closed, generation == token, pendingDisplay == nil {
                pendingDisplay = item
                if !displayScheduled {
                    displayScheduled = true
                    retry = true
                }
            }
            lock.unlock()
            if retry {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.drainPendingDisplay()
                }
            }
        }
    }

    func clear() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        generation += 1
        pendingFrame = nil
        pendingDisplay = nil
        latestSnapshotFrame = nil
        processing = false
        displayScheduled = false
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.videoView.displayLayer.flush() }
    }

    func snapshot(_ request: NativePixelSnapshot, completion: @escaping (UIImage?) -> Void) {
        lock.lock()
        let frame = closed ? nil : latestSnapshotFrame
        let token = generation
        lock.unlock()
        guard let frame else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        snapshotQueue.async { [weak self] in
            let image: UIImage?
            switch request {
            case .loupe(let center):
                let nx = min(1, max(0, center.x.isFinite ? center.x : 0.5))
                let ny = min(1, max(0, center.y.isFinite ? center.y : 0.5))
                image = Self.crop(buffer: frame.buffer, nx: nx, ny: ny)
            case .desktop:
                image = NativeWebRTCFrameConverter.pixelBuffer(from: frame).flatMap { request.render($0) }
            }
            DispatchQueue.main.async {
                guard let self else { completion(nil); return }
                self.lock.lock()
                let current = !self.closed && self.generation == token
                self.lock.unlock()
                completion(current ? image : nil)
            }
        }
    }

    private static func crop(buffer: RTCVideoFrameBuffer, nx: CGFloat, ny: CGFloat) -> UIImage? {
        if let cv = buffer as? RTCCVPixelBuffer {
            return NativePixelSnapshot.crop(cv.pixelBuffer, nx: nx, ny: ny)
        }
        let i420 = buffer.toI420()
        let width = Int(i420.width)
        let height = Int(i420.height)
        guard width > 0, height > 0 else { return nil }
        let side = max(16, min(120, Int(CGFloat(min(width, height)) * 0.16)))
        let x = max(0, min(width - side, Int(nx * CGFloat(width) - CGFloat(side) / 2)))
        let y = max(0, min(height - side, Int(ny * CGFloat(height) - CGFloat(side) / 2)))
        let strideY = Int(i420.strideY)
        let strideU = Int(i420.strideU)
        let strideV = Int(i420.strideV)
        let dataY = i420.dataY
        let dataU = i420.dataU
        let dataV = i420.dataV
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for py in 0..<side {
            let sy = min(height - 1, y + py)
            for px in 0..<side {
                let sx = min(width - 1, x + px)
                let luma = CGFloat(dataY[sy * strideY + sx])
                let chromaIndexU = (sy / 2) * strideU + (sx / 2)
                let chromaIndexV = (sy / 2) * strideV + (sx / 2)
                let u = CGFloat(dataU[chromaIndexU]) - 128
                let v = CGFloat(dataV[chromaIndexV]) - 128
                let r = max(0, min(255, luma + 1.402 * v))
                let g = max(0, min(255, luma - 0.344136 * u - 0.714136 * v))
                let b = max(0, min(255, luma + 1.772 * u))
                let index = (py * side + px) * 4
                pixels[index] = UInt8(r)
                pixels[index + 1] = UInt8(g)
                pixels[index + 2] = UInt8(b)
                pixels[index + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

final class NativeWebRTCPeer: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private static let sslInitialized: Bool = RTCInitializeSSL()
    private let renderer = NativeWebRTCVideoRenderer()
    var videoView: DirectVideoView { renderer.videoView }
    var onLocalCandidate: ((JanusRemoteCandidate) -> Void)?
    var onConnectionState: ((RTCPeerConnectionState) -> Void)?
    var onIceState: ((RTCIceConnectionState) -> Void)?
    var onDataChannelOpen: ((Bool) -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    var onDisplayFailure: (() -> Void)?
    private var factory: RTCPeerConnectionFactory?
    private var peerConnection: RTCPeerConnection?
    private var dataChannel: RTCDataChannel?
    private var closed = false
    private var remoteDescriptionSet = false
    private var pendingRemote: [RTCIceCandidate] = []
    private var pendingLocal: [JanusRemoteCandidate] = []
    private var localTrickleEnabled = false
    private var attachedTracks: [RTCVideoTrack] = []

    let localMedia = LocalMedia()
    var options = SessionMedia()
    init(iceServers: [NativeIceServer]) {
        super.init()
        renderer.onFirstFrame = { [weak self] size in
            guard let self, !self.closed else { return }
            self.onVideoSize?(size)
        }
        renderer.onFrameSize = { [weak self] size in
            guard let self, !self.closed else { return }
            self.onVideoSize?(size)
        }
        renderer.onDisplayFailure = { [weak self] in
            guard let self, !self.closed else { return }
            self.onDisplayFailure?()
        }
        _ = Self.sslInitialized
        let factory = RTCPeerConnectionFactory()
        self.factory = factory
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.iceServers = iceServers.map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            return
        }
        peerConnection = connection
        let channelConfig = RTCDataChannelConfiguration()
        channelConfig.isOrdered = true
        channelConfig.isNegotiated = true
        channelConfig.channelId = 1
        if let channel = connection.dataChannel(forLabel: "hid", configuration: channelConfig) {
            channel.delegate = self
            dataChannel = channel
        }
    }

    deinit {
        dataChannel?.delegate = nil
        peerConnection?.delegate = nil
    }

    var isDataChannelOpen: Bool {
        dataChannel?.readyState == .open && !closed
    }

    func sendBinary(_ data: Data) -> Bool {
        guard !closed, let dataChannel, dataChannel.readyState == .open else { return false }
        return dataChannel.sendData(RTCDataBuffer(data: data, isBinary: true))
    }

    func acceptOffer(sdp: String, completion: @escaping (String?, NativeSessionError?) -> Void) {
        guard !closed, let peerConnection else {
            completion(nil, .connectionFailed)
            return
        }
        let offer = RTCSessionDescription(type: .offer, sdp: sdp)
        peerConnection.setRemoteDescription(offer) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                if error != nil {
                    completion(nil, .connectionFailed)
                    return
                }
                guard let factory = self.factory,
                      self.localMedia.attach(options: self.options, offer: sdp, factory: factory, peer: peerConnection) else {
                    completion(nil, .invalidResponse)
                    return
                }
                self.remoteDescriptionSet = true
                let buffered = self.pendingRemote
                self.pendingRemote.removeAll()
                for candidate in buffered {
                    peerConnection.add(candidate) { _ in }
                }
                let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
                peerConnection.answer(for: constraints) { [weak self] answer, answerError in
                    DispatchQueue.main.async {
                        guard let self, !self.closed else { return }
                        guard answerError == nil, let answer else {
                            completion(nil, .connectionFailed)
                            return
                        }
                        peerConnection.setLocalDescription(answer) { [weak self] localError in
                            DispatchQueue.main.async {
                                guard let self, !self.closed else { return }
                                if localError != nil {
                                    completion(nil, .connectionFailed)
                                } else {
                                    completion(answer.sdp, nil)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func releaseLocalCandidates() {
        guard !closed else { return }
        localTrickleEnabled = true
        let buffered = pendingLocal
        pendingLocal.removeAll()
        buffered.forEach { onLocalCandidate?($0) }
    }

    func addRemoteCandidate(_ candidate: JanusRemoteCandidate) {
        guard !closed, let peerConnection else { return }
        let rawIndex = candidate.sdpMLineIndex ?? 0
        guard (0...65535).contains(rawIndex), let index = Int32(exactly: rawIndex) else { return }
        let ice = RTCIceCandidate(sdp: candidate.candidate, sdpMLineIndex: index, sdpMid: candidate.sdpMid)
        if remoteDescriptionSet {
            peerConnection.add(ice) { _ in }
        } else {
            pendingRemote.append(ice)
        }
    }

    private func attach(_ track: RTCVideoTrack) {
        guard !closed else { return }
        guard !attachedTracks.contains(where: { $0 === track }) else { return }
        attachedTracks.append(track)
        track.add(renderer)
    }

    func snapshot(_ request: NativePixelSnapshot, completion: @escaping (UIImage?) -> Void) {
        guard !closed else { completion(nil); return }
        renderer.snapshot(request, completion: completion)
    }

    func statistics(completion: @escaping (RTCStatisticsReport?) -> Void) {
        guard !closed, let connection = peerConnection else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        connection.statistics { [weak self, weak connection] report in
            DispatchQueue.main.async {
                guard let self, let connection, self.peerConnection === connection, !self.closed else {
                    completion(nil)
                    return
                }
                completion(report)
            }
        }
    }

    private func deliverLocalCandidate(_ candidate: RTCIceCandidate) {
        let value = JanusRemoteCandidate(candidate: candidate.sdp,
                                         sdpMid: candidate.sdpMid,
                                         sdpMLineIndex: Int(candidate.sdpMLineIndex))
        if localTrickleEnabled {
            onLocalCandidate?(value)
        } else {
            pendingLocal.append(value)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        localMedia.stop()
        onLocalCandidate = nil
        onConnectionState = nil
        onIceState = nil
        onDataChannelOpen = nil
        dataChannel?.delegate = nil
        dataChannel?.close()
        dataChannel = nil
        for track in attachedTracks {
            track.remove(renderer)
        }
        attachedTracks.removeAll()
        renderer.clear()
        renderer.onFirstFrame = nil
        renderer.onFrameSize = nil
        renderer.onDisplayFailure = nil
        onVideoSize = nil
        onDisplayFailure = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        factory = nil
        pendingLocal.removeAll()
        pendingRemote.removeAll()
        videoView.removeFromSuperview()
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for track in stream.videoTracks { self.attach(track) }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.onIceState?(newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.deliverLocalCandidate(candidate)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.onConnectionState?(newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let track = transceiver.receiver.track as? RTCVideoTrack { self.attach(track) }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver,
                        streams mediaStreams: [RTCMediaStream]) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let track = rtpReceiver.track as? RTCVideoTrack { self.attach(track) }
        }
    }

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.onDataChannelOpen?(dataChannel.readyState == .open)
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {}
}

final class NativeWebRTCSession {
    private var endpoint: NativeEndpoint
    private let preference: NativeTransportPreference
    private var peer: NativeWebRTCPeer?
    private var direct: NativeDirectStream?
    private var client: NativeKVMDClient?
    private var signaling: JanusSignaling?
    private var fallback: NativeFallbackSocket?
    private var mapper = NativeHIDMapper()
    let remoteVideo = RemoteVideoTools()
    private(set) var media = SessionMedia()
    private(set) var fecStatus = "使用 WebRTC 时自动协商"
    private(set) var mediaNotice: String?
    private var retryCount = 0
    private var retryWork: DispatchWorkItem?
    private var stableWork: DispatchWorkItem?
    private var pendingMedia = false
    var onRestart: (() -> Void)?
    var onNotice: ((String) -> Void)?
    var relativeHID: Bool { mapper.relative }
    var canPlayInBackground: Bool {
        ready && !media.captures && (remoteVideo.isPictureInPictureActive ||
            (media.sound && media.backgroundAudio && activeTransport == .webRTC))
    }

    func setRelativeHID(_ enabled: Bool) {
        guard !closed, mapper.relative != enabled else { return }
        transmit(mapper.releaseHeld())
        mapper.setRelative(enabled)
    }

    func changeMedia(_ options: SessionMedia) {
        guard ready, !closed, !paused, media != options else { return }
        let previous = media
        media = options
        mediaNotice = nil
        guard previous.sound != options.sound || previous.camera != options.camera ||
              previous.microphone != options.microphone else { return }
        pendingMedia = options.needsRTC
        restart(after: 0)
    }

    func stopCapture() {
        media.stopCapture()
        peer?.localMedia.stop()
    }

    private func restart(after delay: TimeInterval) {
        guard pauseForBackground() else { return }
        onRestart?()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, self.paused else { return }
            self.retryWork = nil
            _ = self.resumeAfterBackground()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelRetry() {
        retryWork?.cancel()
        retryWork = nil
        stableWork?.cancel()
        stableWork = nil
    }

    func enteringBackground() {
        cancelRetry()
        stopCapture()
    }
    private var token: String?
    private var closed = false
    private var ready = false
    private var paused = false
    private var resumeArmed = false
    private var mediaGeneration = 0
    private var autoFallbackUsed = false
    private var activeTransport: NativeActiveTransport?
    private var firstFrameSize: CGSize?
    private var firstFrameWork: DispatchWorkItem?
    private var disconnectWork: DispatchWorkItem?
    private var inputLossWork: DispatchWorkItem?
    var isBackgroundPaused: Bool { paused }
    var isResumeArmed: Bool { resumeArmed }
    var isAuthenticated: Bool { client != nil && token != nil }

    func settingsClient() -> NativeKVMDClient? {
        guard !closed, !paused, isAuthenticated else { return nil }
        return client
    }

    var activeNativeTransport: NativeActiveTransport? { activeTransport }

    func directMetrics(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> DirectStreamMetrics? {
        guard !closed, !paused, activeTransport == .directH264 else { return nil }
        return direct?.metrics(at: now)
    }

    func webRTCStatistics(completion: @escaping (WebRTCStatsSample?) -> Void) {
        guard !closed, !paused, activeTransport == .webRTC, let peer else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        peer.statistics { [weak self, weak peer] report in
            guard let self, let peer, self.peer === peer, !self.closed, !self.paused,
                  self.activeTransport == .webRTC else {
                completion(nil)
                return
            }
            guard let report else {
                completion(nil)
                return
            }
            completion(WebRTCStatsParser.sample(from: report))
        }
    }

    var videoView: UIView? {
        if let direct { return direct.videoView }
        if let peer { return peer.videoView }
        return nil
    }
    var onReady: ((CGSize) -> Void)?
    var onFrameSize: ((CGSize) -> Void)?
    var onFailure: ((NativeSessionError) -> Void)?
    var onInputTransport: ((NativeInputTransport) -> Void)?
    var onTransportChange: ((NativeActiveTransport) -> Void)?
    var onVideoViewChanged: ((UIView?) -> Void)?

    init(endpoint: NativeEndpoint,
         preference: NativeTransportPreference = .automatic) {
        self.endpoint = endpoint
        self.preference = preference
    }

    func start(password: String, completion: @escaping (NativeSessionError?) -> Void) {
        guard !closed else {
            completion(.cancelled)
            return
        }
        let client = NativeKVMDClient(endpoint: endpoint)
        self.client = client
        Task { [weak self] in
            do {
                let token = try await client.login(password: password)
                let verifiedEndpoint = client.endpoint
                DispatchQueue.main.async {
                    guard let self, !self.closed else {
                        completion(.cancelled)
                        return
                    }
                    self.endpoint = verifiedEndpoint
                    self.token = token
                    self.resumeArmed = true
                    self.startFallbackSocket(token: token)
                    completion(nil)
                    let initial = NativeTransportPolicy.initial(preference: self.preference)
                    if initial == .directH264 {
                        self.startDirect(token: token)
                    } else {
                        self.startWebRTC(token: token)
                    }
                }
            } catch let error as NativeSessionError {
                DispatchQueue.main.async {
                    guard let self, !self.closed else {
                        completion(.cancelled)
                        return
                    }
                    self.close()
                    completion(error)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, !self.closed else {
                        completion(.cancelled)
                        return
                    }
                    self.close()
                    completion(.loginUnavailable)
                }
            }
        }
    }

    private func startFallbackSocket(token: String) {
        fallback?.close()
        let wsURL = endpoint.websocketURL(path: "/api/ws", token: token)
        let routing = wsURL.flatMap { client?.routingCookie(for: $0) }
        let fallback = NativeFallbackSocket(endpoint: endpoint, token: token, routingCookie: routing)
        self.fallback = fallback
        fallback?.onReady = { [weak self, weak fallback] _ in
            guard let self, let fallback, self.fallback === fallback, !self.closed, !self.paused else { return }
            self.reportInputTransport()
        }
    }

    func pauseForBackground() -> Bool {
        guard NativeStartupResumePolicy.canPause(closed: closed, authenticated: isAuthenticated) else {
            return false
        }
        cancelRetry()
        if paused { return resumeArmed }
        remoteVideo.disconnect()
        mediaGeneration += 1
        let release = mapper.releaseHeld()
        transmit(release)
        paused = true
        cancelFirstFrameTimeout()
        disconnectWork?.cancel()
        disconnectWork = nil
        inputLossWork?.cancel()
        inputLossWork = nil
        signaling?.sendStop()
        signaling?.close()
        signaling = nil
        direct?.close()
        direct = nil
        peer?.close()
        peer = nil
        fallback?.close()
        fallback = nil
        onVideoViewChanged?(nil)
        firstFrameSize = nil
        ready = false
        activeTransport = nil
        autoFallbackUsed = false
        Diagnostics.shared.record(.nativeSessionPause(resumeArmed: resumeArmed))
        return resumeArmed
    }

    func resumeAfterBackground() -> Bool {
        guard NativeStartupResumePolicy.canResume(closed: closed, nativeTransport: true,
                                                   pending: true, resuming: false,
                                                   paused: paused, armed: resumeArmed,
                                                   authenticated: isAuthenticated),
              let token else { return false }
        mediaGeneration += 1
        paused = false
        ready = false
        firstFrameSize = nil
        autoFallbackUsed = false
        activeTransport = nil
        let initial: NativeActiveTransport = media.needsRTC ? .webRTC : NativeTransportPolicy.initial(preference: preference)
        startFallbackSocket(token: token)
        if initial == .directH264 {
            startDirect(token: token)
        } else {
            startWebRTC(token: token)
        }
        return !closed
    }

    private func notifyTransport(_ transport: NativeActiveTransport) {
        guard activeTransport != transport else { return }
        activeTransport = transport
        onTransportChange?(transport)
    }

    private func startDirect(token: String) {
        mediaGeneration += 1
        notifyTransport(.directH264)
        let wsURL = endpoint.websocketURL(path: "/api/media/ws", token: token)
        let routing = wsURL.flatMap { client?.routingCookie(for: $0) }
        guard let stream = NativeDirectStream(endpoint: endpoint, token: token, routingCookie: routing) else {
            handleDirectFailure(.directConnection)
            return
        }
        direct = stream
        onVideoViewChanged?(stream.videoView)
        stream.onFirstFrame = { [weak self, weak stream] size in
            guard let self, let stream, self.direct === stream else { return }
            self.handleVideoSize(size)
        }
        stream.onFrameSize = { [weak self, weak stream] size in
            guard let self, let stream, self.direct === stream else { return }
            self.handleVideoSize(size)
        }
        stream.onFailure = { [weak self, weak stream] error in
            guard let self, let stream, self.direct === stream else { return }
            self.handleDirectFailure(error)
        }
        armFirstFrameTimeout(seconds: 8)
        stream.start()
    }

    private func handleDirectFailure(_ error: NativeSessionError) {
        guard !closed else { return }
        if paused { return }
        cancelFirstFrameTimeout()
        direct?.close()
        direct = nil
        onVideoViewChanged?(peer?.videoView)
        if let next = NativeTransportPolicy.fallback(
            from: .directH264, preference: preference, alreadyUsed: autoFallbackUsed,
            ready: ready, error: error), next == .webRTC, let token {
            autoFallbackUsed = true
            firstFrameSize = nil
            startWebRTC(token: token)
            return
        }
        fail(error)
    }

    private func startWebRTC(token: String) {
        mediaGeneration += 1
        let generation = mediaGeneration
        notifyTransport(.webRTC)
        guard let client else {
            fail(.signalingUnavailable)
            return
        }
        Task { [weak self] in
            let servers = await client.turnServers()
            DispatchQueue.main.async {
                guard let self, !self.closed, !self.paused,
                      self.mediaGeneration == generation else { return }
                if !self.beginWebRTCMedia(servers: servers, token: token) {
                    self.fail(.connectionFailed)
                }
            }
        }
    }

    @discardableResult
    private func beginWebRTCMedia(servers: [NativeIceServer], token: String) -> Bool {
        guard !closed, !paused else { return false }
        let peer = NativeWebRTCPeer(iceServers: servers)
        self.peer = peer
        peer.options = media
        onVideoViewChanged?(peer.videoView)
        peer.onLocalCandidate = { [weak self, weak peer] candidate in
            guard let self, let peer, self.peer === peer else { return }
            self.signaling?.sendTrickle(candidate)
        }
        peer.onConnectionState = { [weak self, weak peer] state in
            guard let self, let peer, self.peer === peer else { return }
            self.handleConnectionState(state)
        }
        peer.onIceState = { [weak self, weak peer] state in
            guard let self, let peer, self.peer === peer else { return }
            self.handleIceState(state)
        }
        peer.onDataChannelOpen = { [weak self, weak peer] open in
            guard let self, let peer, self.peer === peer else { return }
            self.handleDataChannel(open)
        }
        peer.onVideoSize = { [weak self, weak peer] size in
            guard let self, let peer, self.peer === peer else { return }
            self.handleVideoSize(size)
        }
        peer.onDisplayFailure = { [weak self, weak peer] in
            guard let self, let peer, self.peer === peer else { return }
            self.fail(.videoDisplayUnavailable)
        }
        let janusURL = endpoint.websocketURL(path: "/janus/ws", token: token)
        let routing = janusURL.flatMap { client?.routingCookie(for: $0) }
        guard let signaling = JanusSignaling.live(endpoint: endpoint, token: token, routingCookie: routing) else {
            self.peer = nil
            peer.close()
            return false
        }
        self.signaling = signaling
        signaling.onEvent = { [weak self, weak signaling] event in
            guard let self, let signaling, self.signaling === signaling else { return }
            self.handle(event)
        }
        signaling.start { [weak self, weak signaling] error in
            guard let self, let signaling, self.signaling === signaling, !self.closed else { return }
            if let error {
                self.fail(error)
                return
            }
            signaling.sendFeatures()
            signaling.sendWatch(audio: self.media.sound, mic: self.media.microphone, camera: self.media.camera)
            self.armFirstFrameTimeout(seconds: 20)
        }
        return true
    }

    func snapshotForLoupe(atContainerPoint point: CGPoint, layout: DesktopPresentation,
                          completion: @escaping (UIImage?) -> Void) {
        let raw = layout.rawRect
        guard raw.width > 1, raw.height > 1 else {
            completion(nil)
            return
        }
        let host = layout.inverseHost(point)
        let nx = (host.x - raw.minX) / raw.width
        let ny = (host.y - raw.minY) / raw.height
        guard nx.isFinite, ny.isFinite else {
            completion(nil)
            return
        }
        let center = CGPoint(x: min(1, max(0, nx)), y: min(1, max(0, ny)))
        let show: (UIImage?) -> Void = { image in
            guard let image, let cgImage = image.cgImage else { completion(image); return }
            let orientation: UIImage.Orientation
            switch layout.options.rotation {
            case .upright: completion(image); return
            case .right: orientation = .right
            case .inverted: orientation = .down
            case .left: orientation = .left
            }
            completion(UIImage(cgImage: cgImage, scale: image.scale, orientation: orientation))
        }
        snapshot(.loupe(center), completion: show)
    }

    func snapshot(_ request: NativePixelSnapshot, completion: @escaping (UIImage?) -> Void) {
        guard ready, !closed, !paused else { completion(nil); return }
        let generation = mediaGeneration
        let deliver: (UIImage?) -> Void = { [weak self] image in
            guard let self, self.ready, !self.closed, !self.paused,
                  self.mediaGeneration == generation else { completion(nil); return }
            completion(image)
        }
        if activeTransport == .directH264, let direct {
            direct.snapshot(request, completion: deliver)
        } else if activeTransport == .webRTC, let peer {
            peer.snapshot(request, completion: deliver)
        } else {
            completion(nil)
        }
    }

    private func handle(_ event: JanusEvent) {
        guard !closed, !paused else { return }
        switch event {
        case .offer(let sdp):
            guard let targetPeer = peer else { return }
            targetPeer.acceptOffer(sdp: sdp) { [weak self, weak targetPeer] answer, error in
                guard let self, let targetPeer, self.peer === targetPeer,
                      !self.closed, !self.paused else { return }
                if let error {
                    self.fail(error)
                    return
                }
                guard let answer else {
                    self.fail(.connectionFailed)
                    return
                }
                self.fecStatus = SessionMedia.fecDescription(answer)
                self.signaling?.sendAnswer(sdp: answer)
                self.peer?.releaseLocalCandidates()
            }
        case .started:
            break
        case .stopped:
            fail(.signalLost)
        case .remoteCandidate(let candidate):
            peer?.addRemoteCandidate(candidate)
        case .error:
            fail(.signalingUnavailable)
        case .hangup:
            fail(.signalLost)
        }
    }

    private func hasInputTransport() -> Bool {
        peer?.isDataChannelOpen == true || fallback?.isReady == true
    }

    private func currentInputTransport() -> NativeInputTransport {
        if peer?.isDataChannelOpen == true { return .dataChannel }
        if fallback?.isReady == true { return .webSocket }
        return .unavailable
    }

    private func reportInputTransport() {
        guard !closed, !paused else { return }
        onInputTransport?(currentInputTransport())
        maybeCompleteReady()
        updateInputLossTimer()
    }

    private func maybeCompleteReady() {
        guard !closed, !paused, !ready, let size = firstFrameSize, hasInputTransport() else { return }
        ready = true
        remoteVideo.bind(view: videoView as? DirectVideoView, media: media)
        pendingMedia = false
        let stable = DispatchWorkItem { [weak self] in self?.retryCount = 0 }
        stableWork = stable
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: stable)
        resumeArmed = true
        cancelFirstFrameTimeout()
        onReady?(size)
        if let message = mediaNotice ?? peer?.localMedia.error { onNotice?(message) }
        if let client {
            let revision = mediaGeneration
            Task { [weak self] in
                guard let result = try? await client.deviceInfo(.hid) else { return }
                await MainActor.run {
                    guard let self, self.ready, !self.closed, self.mediaGeneration == revision else { return }
                    self.setRelativeHID(DeviceHID(result).relative)
                }
            }
        }
        onInputTransport?(currentInputTransport())
        updateInputLossTimer()
    }

    private func updateInputLossTimer() {
        let available = hasInputTransport()
        if NativeInputLossPolicy.shouldSchedule(closed: closed, ready: ready, inputAvailable: available) {
            guard inputLossWork == nil else { return }
            let generation = mediaGeneration
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.paused, self.mediaGeneration == generation else { return }
                let available = self.hasInputTransport()
                guard NativeInputLossPolicy.shouldFail(closed: self.closed, ready: self.ready,
                                                       inputAvailable: available) else {
                    self.inputLossWork = nil
                    return
                }
                self.inputLossWork = nil
                self.fail(.signalingUnavailable)
            }
            inputLossWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + NativeInputLossPolicy.graceSeconds,
                                          execute: work)
        } else {
            inputLossWork?.cancel()
            inputLossWork = nil
        }
    }

    private func handleVideoSize(_ size: CGSize) {
        guard !closed, !paused else { return }
        if !ready {
            firstFrameSize = size
            maybeCompleteReady()
        } else {
            onFrameSize?(size)
        }
    }

    private func handleDataChannel(_: Bool) {
        guard !closed, !paused else { return }
        reportInputTransport()
    }

    private func handleConnectionState(_ state: RTCPeerConnectionState) {
        guard !closed, !paused else { return }
        switch state {
        case .failed:
            fail(.connectionFailed)
        case .disconnected:
            scheduleDisconnectFailure()
        case .connected, .connecting:
            cancelDisconnectFailure()
        case .closed:
            fail(.signalLost)
        default:
            break
        }
    }

    private func handleIceState(_ state: RTCIceConnectionState) {
        guard !closed, !paused else { return }
        switch state {
        case .failed:
            fail(.connectionFailed)
        case .disconnected:
            scheduleDisconnectFailure()
        case .connected, .completed, .checking:
            cancelDisconnectFailure()
        case .closed:
            fail(.signalLost)
        default:
            break
        }
    }

    private func armFirstFrameTimeout(seconds: TimeInterval) {
        cancelFirstFrameTimeout()
        let generation = mediaGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, !self.paused, !self.ready,
                  self.mediaGeneration == generation else { return }
            let error: NativeSessionError = self.firstFrameSize == nil ? .firstFrameTimeout : .signalingUnavailable
            if self.activeTransport == .directH264, self.direct != nil {
                self.handleDirectFailure(error)
            } else {
                self.fail(error)
            }
        }
        firstFrameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func cancelFirstFrameTimeout() {
        firstFrameWork?.cancel()
        firstFrameWork = nil
    }

    private func scheduleDisconnectFailure() {
        guard disconnectWork == nil else { return }
        let generation = mediaGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, !self.paused,
                  self.mediaGeneration == generation else { return }
            self.disconnectWork = nil
            if !self.ready || self.peer?.isDataChannelOpen == false {
                self.fail(.signalLost)
            }
        }
        disconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func cancelDisconnectFailure() {
        disconnectWork?.cancel()
        disconnectWork = nil
    }

    func send(_ command: Command) {
        if command.op == "hide" {
            let events = mapper.releaseHeld()
            if !closed, ready { transmit(events) }
            return
        }
        guard !closed, !paused, ready else { return }
        if command.op == "preview" {
            _ = mapper.handle(command)
            return
        }
        if command.op == "show" || command.op == "native" || command.op == "remote" { return }
        guard hasInputTransport() else {
            reportInputTransport()
            return
        }
        transmit(mapper.handle(command))
    }

    private func transmit(_ events: [NativeHIDEvent]) {
        guard !events.isEmpty else { return }
        for event in events {
            if let peer, peer.isDataChannelOpen, peer.sendBinary(event.binary) { continue }
            if let fallback, fallback.isReady, let json = event.jsonString {
                fallback.enqueue(json)
            }
        }
    }

    private func fail(_ error: NativeSessionError) {
        guard !closed, !paused else { return }
        if pendingMedia {
            pendingMedia = false
            media = SessionMedia()
            mediaNotice = "设备未能建立所选音视频通道，已恢复默认视频"
            restart(after: 0)
            return
        }
        if (ready || retryCount > 0), retryCount < 3, isAuthenticated,
           [.signalLost, .connectionFailed, .connectionTimeout, .directConnection,
            .firstFrameTimeout, .signalingUnavailable].contains(error) {
            retryCount += 1
            stopCapture()
            restart(after: TimeInterval(1 << (retryCount - 1)))
            return
        }
        let release = mapper.releaseHeld()
        transmit(release)
        closed = true
        cleanup()
        let callback = onFailure
        onReady = nil
        onFrameSize = nil
        onFailure = nil
        onInputTransport = nil
        onTransportChange = nil
        onVideoViewChanged = nil
        callback?(error)
    }

    private func cleanup() {
        remoteVideo.close()
        mediaGeneration += 1
        paused = false
        resumeArmed = false
        cancelRetry()
        firstFrameWork?.cancel()
        firstFrameWork = nil
        disconnectWork?.cancel()
        disconnectWork = nil
        inputLossWork?.cancel()
        inputLossWork = nil
        signaling?.sendStop()
        signaling?.close()
        signaling = nil
        direct?.close()
        direct = nil
        peer?.close()
        peer = nil
        fallback?.close()
        fallback = nil
        client?.close()
        client = nil
        token = nil
    }

    func close() {
        guard !closed else { return }
        let release = mapper.releaseHeld()
        transmit(release)
        closed = true
        cleanup()
        onReady = nil
        onFrameSize = nil
        onFailure = nil
        onInputTransport = nil
        onTransportChange = nil
        onVideoViewChanged = nil
    }
}

extension WebRTCStatsParser {
    static func sample(from report: RTCStatisticsReport) -> WebRTCStatsSample {
        var entries: [String: ConnectionStatistic] = [:]
        for (id, stat) in report.statistics {
            entries[id] = ConnectionStatistic(type: stat.type, values: stat.values)
        }
        return sample(entries)
    }
}
