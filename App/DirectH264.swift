import Foundation
import UIKit
import AVFoundation
import CoreImage
import ImageIO
import CoreMedia
import VideoToolbox

enum NativePixelSnapshot {
    case loupe(CGPoint)
    case desktop(DesktopViewOptions.Rotation)

    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func render(_ buffer: CVPixelBuffer) -> UIImage? {
        switch self {
        case .loupe(let center):
            return Self.crop(buffer, nx: center.x, ny: center.y)
        case .desktop(let rotation):
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            guard width > 0, height > 0, width <= 8192, height <= 8192,
                  width * height <= 4096 * 4096 else { return nil }
            let orientation: CGImagePropertyOrientation
            switch rotation {
            case .upright: orientation = .up
            case .right: orientation = .right
            case .inverted: orientation = .down
            case .left: orientation = .left
            }
            let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            guard let cg = Self.ciContext.createCGImage(image, from: image.extent) else { return nil }
            return UIImage(cgImage: cg)
        }
    }

    static func crop(_ buffer: CVPixelBuffer, nx: CGFloat, ny: CGFloat, maxSide: CGFloat = 160) -> UIImage? {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return nil }
        let clampedX = min(1, max(0, nx.isFinite ? nx : 0.5))
        let clampedY = min(1, max(0, ny.isFinite ? ny : 0.5))
        let w = CGFloat(width)
        let h = CGFloat(height)
        let side = max(16, min(maxSide, min(w, h) * 0.16))
        let cx = clampedX * w
        let cy = (1 - clampedY) * h
        let x = max(0, min(w - side, cx - side / 2))
        let y = max(0, min(h - side, cy - side / 2))
        let ci = CIImage(cvPixelBuffer: buffer)
        let crop = ci.cropped(to: CGRect(x: x, y: y, width: side, height: side))
        guard let cg = ciContext.createCGImage(crop, from: crop.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

enum DirectH264Protocol {
    static let maxMessageBytes = 8 * 1024 * 1024
    static let heartbeat = Data([0x00])
    static let pong = Data([0xFF])

    enum Packet: Equatable {
        case pong
        case video(keyframe: Bool, payload: Data)
    }

    static func negotiatedH264(_ text: String) -> Bool? {
        guard let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let json = raw as? [String: Any] else { return nil }
        guard json["event_type"] as? String == "media" else { return nil }
        guard let event = json["event"] as? [String: Any],
              let video = event["video"] as? [String: Any] else { return false }
        guard let h264 = video["h264"], !(h264 is NSNull) else { return false }
        return true
    }

    static func startMessage() -> String {
        let payload: [String: Any] = [
            "event_type": "start",
            "event": ["type": "video", "format": "h264"]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{\"event\":{\"format\":\"h264\",\"type\":\"video\"},\"event_type\":\"start\"}" }
        return text
    }

    static func parseBinary(_ data: Data) -> Packet? {
        guard !data.isEmpty, data.count <= maxMessageBytes else { return nil }
        let bytes = [UInt8](data)
        if bytes[0] == 0xFF { return .pong }
        guard bytes[0] == 0x01, bytes.count >= 3 else { return nil }
        let payload = data.subdata(in: data.startIndex + 2..<data.endIndex)
        guard !payload.isEmpty, payload.count <= maxMessageBytes - 2 else { return nil }
        return .video(keyframe: bytes[1] != 0, payload: payload)
    }
}

struct DirectH264AccessUnit: Equatable {
    let sps: Data?
    let pps: Data?
    let hasIDR: Bool
    let avcc: Data
}

struct DirectHeartbeatTracker {
    static let maxMissed = 5
    private(set) var missed = 0

    mutating func sent() { missed += 1 }
    mutating func pong() { missed = 0 }
    var timedOut: Bool { missed >= Self.maxMissed }
}

enum DirectH264Parser {
    static let maxNALUnits = 64
    private struct StartCode {
        let offset: Int
        let length: Int
    }

    static func parse(_ data: Data) -> DirectH264AccessUnit? {
        guard !data.isEmpty, data.count <= DirectH264Protocol.maxMessageBytes else { return nil }
        let bytes = [UInt8](data)
        let count = bytes.count
        func findStartCode(from start: Int) -> StartCode? {
            var i = start
            while i + 2 < count {
                if i + 3 < count, bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 0, bytes[i + 3] == 1 {
                    return StartCode(offset: i, length: 4)
                }
                if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                    return StartCode(offset: i, length: 3)
                }
                i += 1
            }
            return nil
        }
        var starts: [StartCode] = []
        var search = 0
        while let found = findStartCode(from: search) {
            guard starts.count < maxNALUnits else { return nil }
            starts.append(found)
            search = found.offset + found.length
        }
        guard let first = starts.first else { return nil }
        if first.offset > 0 {
            guard bytes[0..<first.offset].allSatisfy({ $0 == 0 }) else { return nil }
        }
        var sps: Data?
        var pps: Data?
        var hasIDR = false
        var avcc = Data()
        for (index, start) in starts.enumerated() {
            let nalStart = start.offset + start.length
            let declaredEnd = index + 1 < starts.count ? starts[index + 1].offset : count
            var nalEnd = declaredEnd
            while nalEnd > nalStart + 1, bytes[nalEnd - 1] == 0 {
                nalEnd -= 1
            }
            guard nalStart < nalEnd else { return nil }
            let nal = Data(bytes[nalStart..<nalEnd])
            let type = nal[nal.startIndex] & 0x1f
            if type == 7 {
                sps = nal
            } else if type == 8 {
                pps = nal
            } else if type == 9 {
                continue
            } else {
                if type == 5 { hasIDR = true }
                var length = UInt32(nal.count).bigEndian
                withUnsafeBytes(of: &length) { avcc.append(contentsOf: $0) }
                avcc.append(nal)
            }
        }
        guard sps != nil || pps != nil || !avcc.isEmpty else { return nil }
        return DirectH264AccessUnit(sps: sps, pps: pps, hasIDR: hasIDR, avcc: avcc)
    }
}

final class DirectVideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    // Both native renderers deliver decoded samples on the main queue.
    var recordingFrame: ((CMSampleBuffer) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        isUserInteractionEnabled = false
        displayLayer.backgroundColor = UIColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { fatalError() }
}

enum NativeVideoDisplay {
    static func makeSampleBuffer(pixelBuffer: CVPixelBuffer,
                                 presentationTimeStamp: CMTime) -> CMSampleBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
            formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: presentationTimeStamp.isValid ? presentationTimeStamp : .zero,
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        return sample
    }

    static func enqueue(_ sample: CMSampleBuffer, on layer: AVSampleBufferDisplayLayer) -> Bool {
        if layer.status == .failed { layer.flush() }
        guard layer.status != .failed, layer.isReadyForMoreMediaData else { return false }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        layer.enqueue(sample)
        if layer.status == .failed {
            layer.flush()
            return false
        }
        return true
    }
}

final class NativeDirectDecoder {
    static let maxQueuedFrames = 6

    let videoView = DirectVideoView(frame: .zero)
    var onFirstFrame: ((CGSize) -> Void)?
    var onFrameSize: ((CGSize) -> Void)?
    var onDecodedFrame: ((CGSize) -> Void)?
    var onFailure: ((NativeSessionError) -> Void)?
    private let queue = DispatchQueue(label: "io.github.luojuly.GLKVMTouch.direct.decode", qos: .userInteractive)
    private let snapshotQueue = DispatchQueue(label: "io.github.luojuly.GLKVMTouch.direct.snapshot", qos: .userInitiated)
    private let lock = NSLock()
    private var closed = false
    private var failed = false
    private var queued = 0
    private var awaitingKeyframe = false
    private var resyncRequested = false
    private var sps: Data?
    private var pps: Data?
    private var formatDescription: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var needsKeyframe = true
    private var frameIndex: Int64 = 0
    private var firstSize: CGSize?
    private var latestFrame: (sample: CMSampleBuffer, size: CGSize)?
    private var latestPixelBuffer: CVPixelBuffer?
    private var displayScheduled = false
    private var firstFrameReceivedLogged = false
    private var firstFrameEnqueuedLogged = false
    private(set) var rebuildCount = 0

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    func feed(_ annexB: Data, keyframe: Bool) {
        lock.lock()
        if closed || failed {
            lock.unlock()
            return
        }
        if queued >= Self.maxQueuedFrames {
            awaitingKeyframe = true
            resyncRequested = true
            lock.unlock()
            return
        }
        if awaitingKeyframe {
            guard keyframe else {
                lock.unlock()
                return
            }
            awaitingKeyframe = false
        }
        queued += 1
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.queued = max(0, self.queued - 1)
            let resync = self.resyncRequested
            self.resyncRequested = false
            self.lock.unlock()
            if resync {
                self.needsKeyframe = true
            }
            self.process(annexB)
        }
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        let keepAlive = self
        lock.unlock()
        queue.async {
            keepAlive.teardown()
        }
    }

    private func isClosed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    private func process(_ annexB: Data) {
        guard !isClosed(), !isFailed() else { return }
        guard let unit = DirectH264Parser.parse(annexB) else { return }
        var parameterChanged = false
        if let newSPS = unit.sps, newSPS != sps {
            sps = newSPS
            parameterChanged = true
        }
        if let newPPS = unit.pps, newPPS != pps {
            pps = newPPS
            parameterChanged = true
        }
        if parameterChanged {
            invalidateSession()
            needsKeyframe = true
        }
        if session == nil || formatDescription == nil {
            guard let sps, let pps else { return }
            guard unit.hasIDR else {
                needsKeyframe = true
                return
            }
            guard buildSession(sps: sps, pps: pps) else {
                reportFailure(.directDecoderUnavailable)
                return
            }
            needsKeyframe = false
        } else if needsKeyframe {
            guard unit.hasIDR else { return }
            needsKeyframe = false
        }
        guard let session, let formatDescription, !unit.avcc.isEmpty else { return }
        guard let sample = makeSampleBuffer(avcc: unit.avcc, format: formatDescription) else { return }
        frameIndex += 1
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { [weak self] status, flags, imageBuffer, presentationTimeStamp, _ in
            self?.receivedFrame(status: status, flags: flags, imageBuffer: imageBuffer,
                                presentationTimeStamp: presentationTimeStamp)
        }
        if status != noErr {
            reportFailure(.directDecoderUnavailable)
        }
    }

    private func isFailed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    private func invalidateSession() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        formatDescription = nil
    }

    private func buildSession(sps: Data, pps: Data) -> Bool {
        guard let description = makeFormatDescription(sps: sps, pps: pps) else { return false }
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: description,
            decoderSpecification: nil, imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &newSession)
        guard status == noErr, let newSession else { return false }
        _ = VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime,
                                 value: kCFBooleanTrue)
        formatDescription = description
        session = newSession
        rebuildCount += 1
        return true
    }

    private func makeFormatDescription(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        guard !sps.isEmpty, !pps.isEmpty else { return nil }
        var description: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsRaw -> OSStatus in
            pps.withUnsafeBytes { ppsRaw -> OSStatus in
                guard let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                      let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                let pointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                let sizes: [Int] = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { pointerBuffer in
                    sizes.withUnsafeBufferPointer { sizeBuffer in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault, parameterSetCount: 2,
                            parameterSetPointers: pointerBuffer.baseAddress!,
                            parameterSetSizes: sizeBuffer.baseAddress!,
                            nalUnitHeaderLength: 4, formatDescriptionOut: &description)
                    }
                }
            }
        }
        return status == noErr ? description : nil
    }

    private func makeSampleBuffer(avcc: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        let length = avcc.count
        guard length > 0 else { return nil }
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer) == noErr, let blockBuffer else { return nil }
        let copyStatus = avcc.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: blockBuffer,
                                                 offsetIntoDestination: 0, dataLength: length)
        }
        guard copyStatus == noErr else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: frameIndex, timescale: 30),
            decodeTimeStamp: .invalid)
        var size = length
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: blockBuffer,
            formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sampleBuffer)
        return status == noErr ? sampleBuffer : nil
    }

    private func receivedFrame(status: OSStatus, flags: VTDecodeInfoFlags,
                               imageBuffer: CVImageBuffer?, presentationTimeStamp: CMTime) {
        guard !isClosed(), !isFailed() else { return }
        guard status == noErr else {
            reportFailure(.directDecoderUnavailable)
            return
        }
        guard let imageBuffer else { return }
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        guard width > 0, height > 0 else { return }
        var imageFormat: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: imageBuffer,
            formatDescriptionOut: &imageFormat) == noErr, let imageFormat else { return }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: imageFormat,
            sampleTiming: &timing, sampleBufferOut: &sampleBuffer) == noErr,
              let sampleBuffer else { return }
        let size = CGSize(width: width, height: height)
        lock.lock()
        if closed || failed {
            lock.unlock()
            return
        }
        let logReceived = !firstFrameReceivedLogged
        if logReceived { firstFrameReceivedLogged = true }
        latestFrame = (sampleBuffer, size)
        latestPixelBuffer = imageBuffer
        let schedule = !displayScheduled
        if schedule { displayScheduled = true }
        lock.unlock()
        if logReceived { Diagnostics.shared.record(.nativeVideoFrame(stage: .firstReceived)) }
        if schedule {
            DispatchQueue.main.async { [weak self] in self?.drainLatestFrame() }
        }
    }

    private func drainLatestFrame() {
        lock.lock()
        let frame = latestFrame
        latestFrame = nil
        displayScheduled = false
        let isClosedNow = closed
        lock.unlock()
        guard let frame, !isClosedNow else { return }
        let layer = videoView.displayLayer
        let enqueued = NativeVideoDisplay.enqueue(frame.sample, on: layer)
        guard enqueued else {
            if layer.status == .failed {
                Diagnostics.shared.record(.nativeVideoFrame(stage: .displayFailed))
                reportFailure(.directDecoderUnavailable)
            }
            return
        }
        videoView.recordingFrame?(frame.sample)
        let logEnqueued: Bool
        lock.lock()
        logEnqueued = !firstFrameEnqueuedLogged
        if logEnqueued { firstFrameEnqueuedLogged = true }
        lock.unlock()
        if logEnqueued { Diagnostics.shared.record(.nativeVideoFrame(stage: .firstEnqueued)) }
        let size = frame.size
        if firstSize == nil {
            firstSize = size
            onFirstFrame?(size)
        } else if firstSize != size {
            firstSize = size
            onFrameSize?(size)
        }
        onDecodedFrame?(size)
    }

    private func reportFailure(_ error: NativeSessionError) {
        guard !isClosed() else { return }
        lock.lock()
        if failed {
            lock.unlock()
            return
        }
        failed = true
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed() else { return }
            self.onFailure?(error)
        }
    }

    func snapshot(_ request: NativePixelSnapshot, completion: @escaping (UIImage?) -> Void) {
        lock.lock()
        let buffer = latestPixelBuffer
        let closedNow = closed
        lock.unlock()
        guard !closedNow, let buffer else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        snapshotQueue.async {
            let image = request.render(buffer)
            DispatchQueue.main.async {
                guard !self.isClosed() else { completion(nil); return }
                completion(image)
            }
        }
    }

    private func teardown() {
        invalidateSession()
        sps = nil
        pps = nil
        lock.lock()
        latestFrame = nil
        latestPixelBuffer = nil
        displayScheduled = false
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.videoView.displayLayer.flush()
        }
    }
}

final class DirectMediaSocket {
    var onText: ((String) -> Void)?
    var onBinary: ((Data) -> Void)?
    var onFailure: ((NativeSessionError) -> Void)?
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private var closed = false

    init?(endpoint: NativeEndpoint, token: String, routingCookie: String? = nil) {
        guard let url = endpoint.websocketURL(path: "/api/media/ws", token: token) else { return nil }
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
        task.maximumMessageSize = DirectH264Protocol.maxMessageBytes + 2
        self.task = task
    }

    func start() {
        guard !closed else { return }
        task.resume()
        listen()
    }

    private func listen() {
        guard !closed else { return }
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        self.onText?(text)
                    case .data(let data):
                        self.onBinary?(data)
                    @unknown default:
                        break
                    }
                    self.listen()
                case .failure:
                    self.fail()
                }
            }
        }
    }

    func sendText(_ text: String) {
        guard !closed else { return }
        task.send(.string(text)) { [weak self] error in
            guard error != nil, let self else { return }
            DispatchQueue.main.async { self.fail() }
        }
    }

    func sendBinary(_ data: Data) {
        guard !closed else { return }
        task.send(.data(data)) { [weak self] error in
            guard error != nil, let self else { return }
            DispatchQueue.main.async { self.fail() }
        }
    }

    private func fail() {
        guard !closed else { return }
        closed = true
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
        let callback = onFailure
        onText = nil
        onBinary = nil
        onFailure = nil
        callback?(.directConnection)
    }

    func close() {
        guard !closed else { return }
        closed = true
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
        onText = nil
        onBinary = nil
        onFailure = nil
    }
}

struct DirectStreamMetrics: Equatable {
    var payloadBytes: UInt64
    var decodedFrames: UInt64
    var rttMilliseconds: Double?
}

final class NativeDirectStream {
    static let rttFreshness: TimeInterval = 3
    let videoView: DirectVideoView
    var onFirstFrame: ((CGSize) -> Void)?
    var onFrameSize: ((CGSize) -> Void)?
    var onFailure: ((NativeSessionError) -> Void)?
    private let socket: DirectMediaSocket
    private let decoder: NativeDirectDecoder
    private var closed = false
    private var started = false
    private var established = false
    private var heartbeat = DirectHeartbeatTracker()
    private var heartbeatTimer: DispatchSourceTimer?
    private var heartbeatSentAt: TimeInterval?
    private var outstandingHeartbeats = 0
    private var payloadBytes: UInt64 = 0
    private var decodedFrames: UInt64 = 0
    private var rttMilliseconds: Double?
    private var rttUpdatedAt: TimeInterval?

    init?(endpoint: NativeEndpoint, token: String, routingCookie: String? = nil) {
        guard let socket = DirectMediaSocket(endpoint: endpoint, token: token, routingCookie: routingCookie) else { return nil }
        self.socket = socket
        self.decoder = NativeDirectDecoder()
        self.videoView = decoder.videoView
        socket.onText = { [weak self] text in self?.handleText(text) }
        socket.onBinary = { [weak self] data in self?.handleBinary(data) }
        socket.onFailure = { [weak self] error in self?.fail(error) }
        decoder.onFirstFrame = { [weak self] size in
            guard let self, !self.closed else { return }
            self.onFirstFrame?(size)
        }
        decoder.onFrameSize = { [weak self] size in
            guard let self, !self.closed else { return }
            self.onFrameSize?(size)
        }
        decoder.onDecodedFrame = { [weak self] _ in
            guard let self, !self.closed else { return }
            self.decodedFrames &+= 1
        }
        decoder.onFailure = { [weak self] error in self?.fail(error) }
    }

    func metrics(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> DirectStreamMetrics {
        guard !closed else {
            return DirectStreamMetrics(payloadBytes: 0, decodedFrames: 0, rttMilliseconds: nil)
        }
        var rtt: Double?
        if let measured = rttMilliseconds, let updated = rttUpdatedAt,
           measured.isFinite, measured >= 0, now.isFinite,
           now >= updated, now - updated <= Self.rttFreshness {
            rtt = measured
        }
        return DirectStreamMetrics(payloadBytes: payloadBytes, decodedFrames: decodedFrames, rttMilliseconds: rtt)
    }

    func start() {
        guard !closed else { return }
        socket.start()
    }

    func snapshot(_ request: NativePixelSnapshot, completion: @escaping (UIImage?) -> Void) {
        guard !closed else { completion(nil); return }
        decoder.snapshot(request, completion: completion)
    }

    private func handleText(_ text: String) {
        guard !closed, !started else { return }
        guard let negotiated = DirectH264Protocol.negotiatedH264(text) else { return }
        if negotiated {
            started = true
            established = true
            socket.sendText(DirectH264Protocol.startMessage())
            startHeartbeat()
        } else {
            fail(.directUnsupported)
        }
    }

    private func handleBinary(_ data: Data) {
        guard !closed, established else { return }
        guard let packet = DirectH264Protocol.parseBinary(data) else { return }
        switch packet {
        case .pong:
            heartbeat.pong()
            if outstandingHeartbeats == 1, let sentAt = heartbeatSentAt {
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = (now - sentAt) * 1000
                if elapsed.isFinite, elapsed >= 0 {
                    rttMilliseconds = elapsed
                    rttUpdatedAt = now
                }
            }
            outstandingHeartbeats = max(0, outstandingHeartbeats - 1)
            heartbeatSentAt = nil
        case .video(let keyframe, let payload):
            payloadBytes &+= UInt64(payload.count)
            decoder.feed(payload, keyframe: keyframe)
        }
    }

    private func startHeartbeat() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.heartbeatTick() }
        timer.resume()
        heartbeatTimer = timer
    }

    private func heartbeatTick() {
        guard !closed, established else { return }
        if outstandingHeartbeats == 0 {
            heartbeatSentAt = ProcessInfo.processInfo.systemUptime
        }
        outstandingHeartbeats += 1
        socket.sendBinary(DirectH264Protocol.heartbeat)
        heartbeat.sent()
        if heartbeat.timedOut {
            fail(.directConnection)
        }
    }

    private func resetMetrics() {
        heartbeatSentAt = nil
        outstandingHeartbeats = 0
        payloadBytes = 0
        decodedFrames = 0
        rttMilliseconds = nil
        rttUpdatedAt = nil
    }

    private func fail(_ error: NativeSessionError) {
        guard !closed else { return }
        closed = true
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        resetMetrics()
        socket.close()
        decoder.close()
        videoView.removeFromSuperview()
        let callback = onFailure
        onFirstFrame = nil
        onFrameSize = nil
        onFailure = nil
        callback?(error)
    }

    func close() {
        guard !closed else { return }
        closed = true
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        resetMetrics()
        socket.close()
        decoder.close()
        videoView.removeFromSuperview()
        onFirstFrame = nil
        onFrameSize = nil
        onFailure = nil
    }
}
