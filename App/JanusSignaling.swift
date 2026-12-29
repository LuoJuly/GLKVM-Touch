import Foundation
import Dispatch

enum JanusEvent: Equatable {
    case offer(sdp: String)
    case started
    case stopped
    case remoteCandidate(JanusRemoteCandidate)
    case error(code: Int?, reason: String)
    case hangup
}

struct JanusRemoteCandidate: Equatable {
    let candidate: String
    let sdpMid: String?
    let sdpMLineIndex: Int?
}

protocol JanusTransport: AnyObject {
    func send(_ text: String, completion: @escaping (Error?) -> Void)
    func receive(_ completion: @escaping (Result<String, Error>) -> Void)
    func cancel()
}

final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum NativeHTTP {
    static func makeSession(timeout: TimeInterval = 15) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout, 25)
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
    }

    static func cookieHeader(routingCookie: String?, token: String?) -> String? {
        var parts: [String] = []
        if let routingCookie, !routingCookie.isEmpty { parts.append(routingCookie) }
        if let token, !token.isEmpty { parts.append("auth_token=\(token)") }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    static func request(url: URL, method: String, token: String? = nil, body: Data? = nil,
                        contentType: String? = nil, accept: String = "application/json",
                        timeout: TimeInterval = 15, routingCookie: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let cookie = cookieHeader(routingCookie: routingCookie, token: token) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let token, !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "token")
        }
        request.httpBody = body
        return request
    }
}

final class URLSessionWebSocketTransport: JanusTransport {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private var cancelled = false

    init(url: URL, token: String, routingCookie: String? = nil, subprotocol: String? = nil) {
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
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "token")
        }
        if let subprotocol { request.setValue(subprotocol, forHTTPHeaderField: "Sec-WebSocket-Protocol") }
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
    }

    func send(_ text: String, completion: @escaping (Error?) -> Void) {
        guard !cancelled else { completion(nil); return }
        task.send(.string(text)) { error in completion(error) }
    }

    func receive(_ completion: @escaping (Result<String, Error>) -> Void) {
        guard !cancelled else { return }
        task.receive { [weak self] result in
            guard let self, !self.cancelled else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): completion(.success(text))
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) { completion(.success(text)) }
                    else { completion(.failure(NativeSessionError.invalidResponse)) }
                @unknown default:
                    completion(.failure(NativeSessionError.invalidResponse))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

final class JanusSignaling {
    var onEvent: ((JanusEvent) -> Void)?
    private let transport: JanusTransport
    private let keepalive: TimeInterval
    private let connectTimeout: TimeInterval
    private var started = false
    private var closed = false
    private var ready = false
    private var sessionId: Int?
    private var handleId: Int?
    private var transactionCounter = 0
    private var createTx: String?
    private var attachTx: String?
    private var startCompletion: ((NativeSessionError?) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var keepaliveTimer: DispatchSourceTimer?
    let opaqueId: String

    init(transport: JanusTransport, keepalive: TimeInterval = 25, connectTimeout: TimeInterval = 10,
         opaqueId: String = "glkvm-ios") {
        self.transport = transport
        self.keepalive = keepalive
        self.connectTimeout = connectTimeout
        self.opaqueId = opaqueId
    }

    static func live(endpoint: NativeEndpoint, token: String, routingCookie: String? = nil) -> JanusSignaling? {
        guard let url = endpoint.websocketURL(path: "/janus/ws", token: token) else { return nil }
        return JanusSignaling(transport: URLSessionWebSocketTransport(url: url, token: token,
                                                                      routingCookie: routingCookie,
                                                                     subprotocol: "janus-protocol"))
    }

    var isReady: Bool { ready && !closed }

    func start(completion: @escaping (NativeSessionError?) -> Void) {
        guard !started else { completion(nil); return }
        started = true
        startCompletion = completion
        createTx = nextTransaction()
        sendRaw(["janus": "create", "transaction": createTx!])
        armTimeout(.connectionTimeout)
        listen()
    }

    func sendFeatures() {
        sendMessage(["request": "features"])
    }

    func sendWatch(audio: Bool = false, mic: Bool = false, camera: Bool = false) {
        sendMessage([
            "request": "watch",
            "params": [
                "orientation": 0,
                "audio": audio,
                "video": true,
                "mic": audio && mic,
                "camera": camera,
                "video_format": 0
            ]
        ])
    }

    func sendAnswer(sdp: String) {
        var payload: [String: Any] = [
            "janus": "message",
            "body": ["request": "start"],
            "jsep": ["type": "answer", "sdp": sdp],
            "transaction": nextTransaction()
        ]
        if let sessionId { payload["session_id"] = sessionId }
        if let handleId { payload["handle_id"] = handleId }
        sendRaw(payload)
    }

    func sendTrickle(_ candidate: JanusRemoteCandidate) {
        var body: [String: Any] = ["candidate": candidate.candidate]
        if let sdpMid = candidate.sdpMid { body["sdpMid"] = sdpMid }
        if let sdpMLineIndex = candidate.sdpMLineIndex { body["sdpMLineIndex"] = sdpMLineIndex }
        var payload: [String: Any] = [
            "janus": "trickle",
            "candidate": body,
            "transaction": nextTransaction()
        ]
        if let sessionId { payload["session_id"] = sessionId }
        if let handleId { payload["handle_id"] = handleId }
        sendRaw(payload)
    }

    func sendTrickleComplete() {
        var payload: [String: Any] = [
            "janus": "trickle",
            "candidate": ["completed": true],
            "transaction": nextTransaction()
        ]
        if let sessionId { payload["session_id"] = sessionId }
        if let handleId { payload["handle_id"] = handleId }
        sendRaw(payload)
    }

    func sendStop() {
        sendMessage(["request": "stop"])
        guard let handleId else { return }
        var payload: [String: Any] = [
            "janus": "hangup",
            "handle_id": handleId,
            "transaction": nextTransaction()
        ]
        if let sessionId { payload["session_id"] = sessionId }
        sendRaw(payload)
    }

    func close() {
        guard !closed else { return }
        closed = true
        ready = false
        timeoutWork?.cancel()
        timeoutWork = nil
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        let completion = startCompletion
        startCompletion = nil
        completion?(.cancelled)
        transport.cancel()
    }

    private func nextTransaction() -> String {
        let value = "tx\(transactionCounter)"
        transactionCounter += 1
        return value
    }

    private func sendMessage(_ body: [String: Any]) {
        var payload: [String: Any] = [
            "janus": "message",
            "body": body,
            "transaction": nextTransaction()
        ]
        if let sessionId { payload["session_id"] = sessionId }
        if let handleId { payload["handle_id"] = handleId }
        sendRaw(payload)
    }

    private func sendRaw(_ payload: [String: Any]) {
        guard !closed, JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        transport.send(text) { [weak self] error in
            guard let self, error != nil, !self.closed else { return }
            self.runOnMain {
                guard !self.closed else { return }
                self.handleTransportFailure()
            }
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func listen() {
        guard !closed else { return }
        transport.receive { [weak self] result in
            guard let self else { return }
            self.runOnMain {
                guard !self.closed else { return }
                switch result {
                case .success(let text):
                    self.handleFrame(text)
                    self.listen()
                case .failure:
                    self.handleTransportFailure()
                }
            }
        }
    }

    private func handleTransportFailure() {
        guard !closed else { return }
        if !ready {
            failStartup(.signalingUnavailable)
        } else {
            onEvent?(.hangup)
        }
    }

    private func handleFrame(_ text: String) {
        guard !closed, let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let json = raw as? [String: Any] else { return }
        let tx = (json["transaction"] as? String) ?? (json["transaction"] as? NSNumber)?.stringValue
        switch json["janus"] as? String {
        case "ack":
            return
        case "success":
            handleSuccess(json, transaction: tx)
        case "event":
            handleEvent(json)
        case "trickle":
            if let candidate = json["candidate"] as? [String: Any],
               let parsed = parseRemoteCandidate(candidate) {
                onEvent?(.remoteCandidate(parsed))
            }
        case "hangup", "detached":
            if !ready {
                failStartup(.signalLost)
            } else {
                onEvent?(.hangup)
            }
        case "error":
            let error = json["error"] as? [String: Any]
            let code = (error?["code"] as? NSNumber)?.intValue
            let reason = error?["reason"] as? String ?? "signaling"
            onEvent?(.error(code: code, reason: reason))
            if !ready { failStartup(.signalingUnavailable) }
        case "webrtcup", "keepalive", "slowlink":
            return
        default:
            return
        }
    }

    private func parseRemoteCandidate(_ raw: [String: Any]) -> JanusRemoteCandidate? {
        guard let value = raw["candidate"] as? String, !value.isEmpty else { return nil }
        var index: Int?
        if let rawIndex = raw["sdpMLineIndex"] {
            guard let number = rawIndex as? NSNumber else { return nil }
            let value = number.doubleValue
            guard value.isFinite, value >= 0, value <= 65535, value.rounded() == value else { return nil }
            index = Int(value)
        }
        return JanusRemoteCandidate(candidate: value, sdpMid: raw["sdpMid"] as? String,
                                    sdpMLineIndex: index)
    }

    private func handleSuccess(_ json: [String: Any], transaction: String?) {
        guard let data = json["data"] as? [String: Any],
              let rawId = data["id"] as? NSNumber else { return }
        let idValue = rawId.doubleValue
        guard idValue.isFinite, idValue >= 0, idValue <= 9_007_199_254_740_991,
              idValue.rounded() == idValue else { return }
        let id = Int(idValue)
        if !ready, sessionId == nil {
            guard let transaction, let createTx, transaction == createTx else { return }
            sessionId = id
            self.createTx = nil
            attachTx = nextTransaction()
            sendRaw([
                "janus": "attach",
                "session_id": id,
                "plugin": "janus.plugin.ustreamer",
                "opaque_id": opaqueId,
                "transaction": attachTx!
            ])
            return
        }
        if !ready, sessionId != nil, handleId == nil {
            guard let transaction, let attachTx, transaction == attachTx else { return }
            handleId = id
            self.attachTx = nil
            ready = true
            timeoutWork?.cancel()
            timeoutWork = nil
            let completion = startCompletion
            startCompletion = nil
            completion?(nil)
            scheduleKeepalive()
        }
    }

    private func handleEvent(_ json: [String: Any]) {
        if json["jsep"] != nil {
            guard let jsep = json["jsep"] as? [String: Any],
                  let type = jsep["type"] as? String, type == "offer",
                  let sdp = jsep["sdp"] as? String, !sdp.isEmpty else { return }
            onEvent?(.offer(sdp: sdp))
            return
        }
        guard let plugin = json["plugindata"] as? [String: Any],
              let data = plugin["data"] as? [String: Any] else { return }
        if data["error_code"] != nil || data["error"] != nil {
            let code = (data["error_code"] as? NSNumber)?.intValue
            let reason = data["error"] as? String ?? "plugin"
            onEvent?(.error(code: code, reason: reason))
            if !ready { failStartup(.signalingUnavailable) }
            return
        }
        if let result = data["result"] as? [String: Any],
           let status = result["status"] as? String {
            if status == "started" { onEvent?(.started) }
            else if status == "stopped" { onEvent?(.stopped) }
        }
    }

    private func armTimeout(_ error: NativeSessionError) {
        timeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, !self.ready else { return }
            self.failStartup(error)
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + connectTimeout, execute: work)
    }

    private func scheduleKeepalive() {
        keepaliveTimer?.cancel()
        guard keepalive > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + keepalive, repeating: keepalive)
        timer.setEventHandler { [weak self] in
            guard let self, !self.closed, let sessionId = self.sessionId else { return }
            self.sendRaw(["janus": "keepalive", "session_id": sessionId,
                          "transaction": self.nextTransaction()])
        }
        timer.resume()
        keepaliveTimer = timer
    }

    private func failStartup(_ error: NativeSessionError) {
        guard !closed else { return }
        closed = true
        ready = false
        timeoutWork?.cancel()
        timeoutWork = nil
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        let completion = startCompletion
        startCompletion = nil
        transport.cancel()
        completion?(error)
    }
}
