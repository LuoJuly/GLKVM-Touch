import Foundation
import CoreGraphics
import UIKit

enum NativeSessionError: Error, Equatable {
    case invalidOrigin
    case loginRejected
    case loginRateLimited
    case relayUnavailable
    case twoFactorRequired
    case loginUnavailable
    case signalingUnavailable
    case connectionTimeout
    case firstFrameTimeout
    case connectionFailed
    case signalLost
    case directUnsupported
    case directDecoderUnavailable
    case directConnection
    case invalidResponse
    case cancelled
    case videoDisplayUnavailable

    var userMessage: String {
        switch self {
        case .invalidOrigin:
            return "当前设备地址不是受信任的 HTTPS 来源，无法建立原生连接。"
        case .loginRejected:
            return "设备管理员登录被拒绝，请检查密码后重试。"
        case .loginRateLimited:
            return "设备登录尝试过于频繁，请稍后重试或切换到网页版。"
        case .relayUnavailable:
            return "设备中继入口或网关暂时不可用，请返回设备列表重新打开设备，或切换到网页版。"
        case .twoFactorRequired:
            return "该设备启用了额外验证，原生登录暂不支持，请切换到网页版。"
        case .loginUnavailable:
            return "无法连接设备登录接口，请检查网络或切换到网页版。"
        case .signalingUnavailable:
            return "无法建立原生媒体信令连接，请重试或切换到网页版。"
        case .connectionTimeout:
            return "原生 WebRTC 连接超时，请重试或切换到网页版。"
        case .firstFrameTimeout:
            return "已连接设备但等待首帧画面超时，请重试或切换到网页版。"
        case .connectionFailed:
            return "原生 WebRTC 媒体连接失败，请重试或切换到网页版。"
        case .signalLost:
            return "原生连接已中断，请重试或切换到网页版。"
        case .directUnsupported:
            return "设备未提供受支持的 Direct H.264 视频格式，请重试或切换到网页版。"
        case .directDecoderUnavailable:
            return "Direct H.264 解码器初始化或解码失败，请重试或切换到网页版。"
        case .directConnection:
            return "Direct H.264 视频连接失败或超时，请重试或切换到网页版。"
        case .invalidResponse:
            return "设备返回了无法识别的响应，请返回设备列表重新打开设备，或切换到网页版。"
        case .cancelled:
            return "原生连接已取消。"
        case .videoDisplayUnavailable:
            return "原生视频显示层初始化或显示失败，请重试或切换到网页版。"
        }
    }

    var diagnostic: NativeSessionFailure {
        switch self {
        case .invalidOrigin: return .origin
        case .loginRejected: return .loginRejected
        case .loginRateLimited: return .rateLimited
        case .relayUnavailable: return .relay
        case .twoFactorRequired: return .twoFactor
        case .loginUnavailable: return .loginNetwork
        case .signalingUnavailable: return .signaling
        case .connectionTimeout, .firstFrameTimeout: return .timeout
        case .connectionFailed: return .peer
        case .signalLost: return .signalLost
        case .directUnsupported: return .directUnsupported
        case .directDecoderUnavailable: return .directDecoder
        case .directConnection: return .directConnection
        case .invalidResponse: return .invalidResponse
        case .cancelled: return .cancelled
        case .videoDisplayUnavailable: return .videoDisplay
        }
    }
}

struct NativeEndpoint: Equatable {
    let origin: URL
    let host: String
    let port: Int
    let isLocal: Bool
    let relayEntry: URL?
    let routePrefix: String

    static func make(local: URL?, relay: URL?) -> NativeEndpoint? {
        if let local {
            guard local.scheme?.lowercased() == "https", local.user == nil, local.password == nil,
                  local.query == nil, local.fragment == nil,
                  local.path.isEmpty || local.path == "/",
                  let rawHost = local.host, !rawHost.isEmpty else { return nil }
            let host = rawHost.lowercased()
            let port = local.port ?? 443
            guard (1...65535).contains(port) else { return nil }
            let suffix = port == 443 ? "" : ":\(port)"
            guard Cloud.localURL("https://\(host)\(suffix)") != nil,
                  let origin = URL(string: "https://\(host)\(suffix)") else { return nil }
            return NativeEndpoint(origin: origin, host: host, port: port, isLocal: true, relayEntry: nil,
                                  routePrefix: "/")
        }
        guard let relay, Cloud.allowed(relay), let rawHost = relay.host, !rawHost.isEmpty else { return nil }
        let host = rawHost.lowercased()
        let port = relay.port ?? 443
        guard let origin = URL(string: "https://\(host)"),
              var components = URLComponents(url: relay, resolvingAgainstBaseURL: false) else { return nil }
        components.fragment = nil
        guard let entry = components.url else { return nil }
        return NativeEndpoint(origin: origin, host: host, port: port, isLocal: false, relayEntry: entry,
                              routePrefix: "/")
    }

    static func sanitizeRoutePrefix(_ raw: String) -> String? {
        guard raw.hasPrefix("/"), raw.hasSuffix("/"), !raw.contains("\\"),
              !raw.contains("?"), !raw.contains("#") else { return nil }
        if raw == "/" { return "/" }
        let inner = raw.dropFirst().dropLast()
        guard !inner.isEmpty else { return nil }
        let parts = inner.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:@!$&'()*+,;=")
        var decoded: [String] = []
        for part in parts {
            guard let value = decodePathComponent(part), !value.isEmpty,
                  value != ".", value != "..", !value.contains("/"), !value.contains("\\"),
                  value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
            decoded.append(value)
        }
        if decoded.first?.lowercased() == "connect" { return nil }
        return "/" + decoded.joined(separator: "/") + "/"
    }

    static func directoryPrefix(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let raw = components.percentEncodedPath
        guard raw.hasPrefix("/"), !raw.contains("\\") else { return nil }
        let directory: String
        if raw.hasSuffix("/") {
            directory = raw
        } else if raw.lowercased().hasSuffix("/index.html") {
            directory = String(raw.dropLast("index.html".count))
        } else {
            return nil
        }
        guard let normalized = sanitizeRoutePrefix(directory), normalized != "/" else { return nil }
        return normalized
    }

    private static func decodePathComponent(_ component: Substring) -> String? {
        let bytes = Array(component.utf8)
        var output: [UInt8] = []
        var index = 0
        func hex(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 65...70: return byte - 55
            case 97...102: return byte - 87
            default: return nil
            }
        }
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x25 {
                guard index + 2 < bytes.count,
                      let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2]) else { return nil }
                output.append((high << 4) | low)
                index += 3
            } else {
                guard byte > 0x20, byte != 0x7f, byte != 0x2f, byte != 0x5c else { return nil }
                output.append(byte)
                index += 1
            }
        }
        guard let value = String(bytes: output, encoding: .utf8) else { return nil }
        return value
    }

    func withRoutePrefix(_ prefix: String) -> NativeEndpoint? {
        guard let normalized = Self.sanitizeRoutePrefix(prefix) else { return nil }
        return NativeEndpoint(origin: origin, host: host, port: port, isLocal: isLocal,
                              relayEntry: relayEntry, routePrefix: normalized)
    }

    func routePath(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.hasPrefix("//"),
              !path.contains("?"), !path.contains("#"), !path.contains("\\") else { return nil }
        if routePrefix == "/" { return path }
        return routePrefix + String(path.dropFirst())
    }

    var refererString: String {
        origin.absoluteString + (routePrefix == "/" ? "/" : routePrefix)
    }

    func httpURL(path: String, query: [URLQueryItem] = []) -> URL? {
        guard let routed = routePath(path) else { return nil }
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        components?.path = routed
        components?.queryItems = query.isEmpty ? nil : query
        guard let url = components?.url, url.scheme?.lowercased() == "https",
              url.host?.lowercased() == host, (url.port ?? 443) == port,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    func websocketURL(path: String, token: String, query: [URLQueryItem] = []) -> URL? {
        guard let routed = routePath(path), !token.isEmpty else { return nil }
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        components?.scheme = "wss"
        if port == 443 { components?.port = nil } else { components?.port = port }
        components?.path = routed
        components?.queryItems = query + [URLQueryItem(name: "auth_token", value: token)]
        guard let url = components?.url, url.scheme?.lowercased() == "wss",
              url.host?.lowercased() == host, (url.port ?? 443) == port,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

enum NativeTransportPreference: String {
    case automatic, directH264, webRTC
    static let defaultsKey = "nativeVideoTransportSelection"

    var label: String {
        switch self {
        case .automatic: return "自动"
        case .directH264: return "Direct H.264"
        case .webRTC: return "WebRTC"
        }
    }

    var segmentIndex: Int {
        switch self {
        case .automatic: return 0
        case .directH264: return 1
        case .webRTC: return 2
        }
    }

    init?(segmentIndex: Int) {
        switch segmentIndex {
        case 0: self = .automatic
        case 1: self = .directH264
        case 2: self = .webRTC
        default: return nil
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> NativeTransportPreference {
        guard let raw = defaults.string(forKey: defaultsKey),
              let value = NativeTransportPreference(rawValue: raw) else { return .automatic }
        return value
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

enum NativeActiveTransport: String {
    case directH264, webRTC

    var label: String {
        switch self {
        case .directH264: return "Direct H.264"
        case .webRTC: return "WebRTC"
        }
    }

    var consoleLabel: String {
        switch self {
        case .directH264: return "原生 Direct H.264"
        case .webRTC: return "原生 WebRTC"
        }
    }

    var consoleTransport: ConsoleTransport {
        switch self {
        case .directH264: return .directH264
        case .webRTC: return .nativeWebRTC
        }
    }
}

enum NativeTransportPolicy {
    static func initial(preference: NativeTransportPreference) -> NativeActiveTransport {
        preference == .webRTC ? .webRTC : .directH264
    }

    static func fallback(from active: NativeActiveTransport,
                         preference: NativeTransportPreference,
                         alreadyUsed: Bool,
                         ready: Bool,
                         error: NativeSessionError) -> NativeActiveTransport? {
        guard active == .directH264, preference == .automatic, !alreadyUsed, !ready else { return nil }
        switch error {
        case .directUnsupported, .directDecoderUnavailable, .directConnection,
             .firstFrameTimeout, .signalingUnavailable:
            return .webRTC
        default:
            return nil
        }
    }
}

enum NativeFormEncoder {
    private static let unreserved: Set<UInt8> = {
        var set = Set<UInt8>()
        for byte in UInt8(65)...UInt8(90) { set.insert(byte) }
        for byte in UInt8(97)...UInt8(122) { set.insert(byte) }
        for byte in UInt8(48)...UInt8(57) { set.insert(byte) }
        for byte in Array("-._~".utf8) { set.insert(byte) }
        return set
    }()

    static func encode(_ value: String) -> String {
        var out = ""
        for byte in value.utf8 {
            if unreserved.contains(byte) {
                out += String(bytes: [byte], encoding: .ascii) ?? ""
            } else if byte == 0x20 {
                out.append("%20")
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    static func loginBody(user: String, password: String, expire: Int = 0) -> Data {
        Data("user=\(encode(user))&passwd=\(encode(password))&expire=\(expire)".utf8)
    }
}

struct NativeLoginClassification {
    let result: Result<String, NativeSessionError>
    let category: NativeDeviceAuthCategory
}

enum NativeLoginParser {
    static func isValidToken(_ token: String) -> Bool {
        guard !token.isEmpty, token.utf8.count <= 4096 else { return false }
        return token.unicodeScalars.allSatisfy {
            $0.value >= 0x21 && $0.value <= 0x7e && $0.value != 0x3b && $0.value != 0x2c
        }
    }

    static func parse(data: Data, statusCode: Int, setCookieHeaders: [String] = [],
                      requestURL: URL? = nil, now: Date = Date()) -> Result<String, NativeSessionError> {
        classify(data: data, statusCode: statusCode, setCookieHeaders: setCookieHeaders,
                 requestURL: requestURL, now: now).result
    }

    static func classify(data: Data, statusCode: Int, setCookieHeaders: [String] = [],
                         requestURL: URL? = nil, now: Date = Date()) -> NativeLoginClassification {
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lower = text.lowercased()
        let looksHTML = text.hasPrefix("<") || lower.hasPrefix("<!doctype")

        if statusCode == 429 {
            return NativeLoginClassification(result: .failure(.loginRateLimited), category: .rateLimited)
        }
        if statusCode == 401 || statusCode == 403 {
            return NativeLoginClassification(result: .failure(.loginRejected), category: .credentialsRejected)
        }
        if (300..<400).contains(statusCode) {
            return NativeLoginClassification(result: .failure(.relayUnavailable), category: .redirect)
        }
        if statusCode >= 500 {
            return NativeLoginClassification(result: .failure(.relayUnavailable), category: .serverError)
        }
        if !(200..<300).contains(statusCode) {
            if looksHTML {
                return NativeLoginClassification(result: .failure(.relayUnavailable), category: .htmlRelay)
            }
            return NativeLoginClassification(result: .failure(.loginRejected), category: .credentialsRejected)
        }
        if looksHTML {
            return NativeLoginClassification(result: .failure(.relayUnavailable), category: .htmlRelay)
        }
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else {
            return NativeLoginClassification(result: .failure(.invalidResponse), category: .invalidJSON)
        }
        let result = object["result"] as? [String: Any]
        if result?["two_step_required"] as? Bool == true || object["two_step_required"] as? Bool == true {
            return NativeLoginClassification(result: .failure(.twoFactorRequired), category: .twoFactor)
        }
        guard object["ok"] as? Bool == true else {
            return NativeLoginClassification(result: .failure(.loginRejected), category: .credentialsRejected)
        }
        if let token = result?["token"] as? String {
            guard isValidToken(token) else {
                return NativeLoginClassification(result: .failure(.invalidResponse), category: .invalidToken)
            }
            return NativeLoginClassification(result: .success(token), category: .success)
        }
        if let cookieToken = NativeSetCookieParser.authToken(from: setCookieHeaders,
                                                             requestURL: requestURL, now: now) {
            guard isValidToken(cookieToken) else {
                return NativeLoginClassification(result: .failure(.invalidResponse), category: .invalidToken)
            }
            return NativeLoginClassification(result: .success(cookieToken), category: .success)
        }
        return NativeLoginClassification(result: .failure(.invalidResponse), category: .missingToken)
    }
}

struct NativeIceServer: Equatable {
    let urls: [String]
    let username: String?
    let credential: String?
}

enum NativeTurnParser {
    static func parse(data: Data, statusCode: Int) -> [NativeIceServer] {
        guard (200...299).contains(statusCode),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any],
              object["ok"] as? Bool != false else { return [] }
        let result = object["result"] as? [String: Any] ?? object
        func strings(_ value: Any?) -> [String] {
            if let list = value as? [Any] {
                return list.compactMap { $0 as? String }.filter { !$0.isEmpty }
            }
            if let single = value as? String, !single.isEmpty { return [single] }
            return []
        }
        func string(_ value: Any?) -> String? {
            guard let text = value as? String, !text.isEmpty else { return nil }
            return text
        }
        let topURLs = result["uris"] != nil ? strings(result["uris"]) : strings(result["urls"])
        if !topURLs.isEmpty {
            return [NativeIceServer(urls: topURLs, username: string(result["username"]),
                                    credential: string(result["credential"]) ?? string(result["password"]))]
        }
        if let list = result["iceServers"] as? [Any] {
            var servers: [NativeIceServer] = []
            for entry in list {
                guard let dict = entry as? [String: Any] else { continue }
                var urls = strings(dict["urls"])
                if urls.isEmpty { urls = strings(dict["url"]) }
                guard !urls.isEmpty else { continue }
                servers.append(NativeIceServer(urls: urls, username: string(dict["username"]),
                                               credential: string(dict["credential"]) ?? string(dict["password"])))
            }
            return servers
        }
        return []
    }
}

enum HIDKeyboard {
    static func code(forUsage usage: Int) -> String? {
        if (4...29).contains(usage) {
            let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            return "Key\(letters[usage - 4])"
        }
        if (30...39).contains(usage) { return "Digit\((usage - 29) % 10)" }
        if (58...69).contains(usage) { return "F\(usage - 57)" }
        if (89...97).contains(usage) { return "Numpad\(usage - 88)" }
        if (224...231).contains(usage) {
            let values = ["ControlLeft", "ShiftLeft", "AltLeft", "MetaLeft",
                          "ControlRight", "ShiftRight", "AltRight", "MetaRight"]
            return values[usage - 224]
        }
        if (98...101).contains(usage) {
            let values = ["Numpad0", "NumpadDecimal", "IntlBackslash", "ContextMenu"]
            return values[usage - 98]
        }
        if (70...88).contains(usage) {
            let values = ["PrintScreen", "ScrollLock", "Pause", "Insert", "Home", "PageUp",
                          "Delete", "End", "PageDown", "ArrowRight", "ArrowLeft", "ArrowDown",
                          "ArrowUp", "NumLock", "NumpadDivide", "NumpadMultiply", "NumpadSubtract",
                          "NumpadAdd", "NumpadEnter"]
            return values[usage - 70]
        }
        if (40...57).contains(usage) {
            let values = ["Enter", "Escape", "Backspace", "Tab", "Space", "Minus", "Equal",
                          "BracketLeft", "BracketRight", "Backslash", "IntlHash", "Semicolon",
                          "Quote", "Backquote", "Comma", "Period", "Slash", "CapsLock"]
            return values[usage - 40]
        }
        return nil
    }
}

enum HIDCodec {
    static let absMin = -32768
    static let absMax = 32767

    static func absolute(_ fraction: CGFloat) -> Int16 {
        let clamped = min(1, max(0, fraction.isFinite ? fraction : 0))
        let unsigned = (clamped * CGFloat(absMax - absMin)).rounded()
        let value = Int(unsigned) + absMin
        return Int16(min(absMax, max(absMin, value)))
    }

    static func keyFrame(_ code: String, down: Bool) -> Data {
        guard code.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7e }) else { return Data() }
        var data = Data([0x01, down ? 1 : 0])
        data.append(Data(code.utf8))
        return data
    }

    static func buttonFrame(_ button: String, down: Bool) -> Data {
        guard button.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7e }) else { return Data() }
        var data = Data([0x02, down ? 1 : 0])
        data.append(Data(button.utf8))
        return data
    }

    static func moveFrame(x: Int16, y: Int16) -> Data {
        let ux = UInt16(bitPattern: x)
        let uy = UInt16(bitPattern: y)
        return Data([0x03, UInt8(ux >> 8), UInt8(ux & 0xff), UInt8(uy >> 8), UInt8(uy & 0xff)])
    }

    static func wheelFrame(dx: Int8, dy: Int8, squash: Bool = true) -> Data {
        Data([0x05, squash ? 1 : 0, UInt8(bitPattern: dx), UInt8(bitPattern: dy)])
    }
}

enum NativeHIDEvent: Equatable {
    case key(code: String, down: Bool)
    case button(button: String, down: Bool)
    case move(x: Int16, y: Int16)
    case relative(dx: Int8, dy: Int8)
    case wheel(dx: Int8, dy: Int8)

    var binary: Data {
        switch self {
        case let .key(code, down): return HIDCodec.keyFrame(code, down: down)
        case let .button(button, down): return HIDCodec.buttonFrame(button, down: down)
        case let .move(x, y): return HIDCodec.moveFrame(x: x, y: y)
        case let .relative(dx, dy):
            return Data([0x04, 0x01, UInt8(bitPattern: dx), UInt8(bitPattern: dy)])
        case let .wheel(dx, dy): return HIDCodec.wheelFrame(dx: dx, dy: dy)
        }
    }

    var jsonObject: [String: Any] {
        switch self {
        case let .key(code, down):
            return ["event_type": "key", "event": ["key": code, "state": down]]
        case let .button(button, down):
            return ["event_type": "mouse_button", "event": ["button": button, "state": down]]
        case let .move(x, y):
            return ["event_type": "mouse_move", "event": ["to": ["x": Int(x), "y": Int(y)]]]
        case let .relative(dx, dy):
            return ["event_type": "mouse_relative",
                    "event": ["delta": [["x": Int(dx), "y": Int(dy)]], "squash": true]]
        case let .wheel(dx, dy):
            return ["event_type": "mouse_wheel",
                    "event": ["delta": [["x": Int(dx), "y": Int(dy)]], "squash": true]]
        }
    }

    var jsonString: String? {
        guard let data = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct NativeHIDMapper {
    private(set) var heldKeys: [String] = []
    private(set) var heldButtons: [String] = []
    private var pendingPoint: CGPoint?
    private(set) var relative = false
    private var remainder = CGPoint.zero
    mutating func setRelative(_ enabled: Bool) {
        relative = enabled
        pendingPoint = nil
        sentAbsolute = nil
        remainder = .zero
    }

    private mutating func deltas(_ x: CGFloat, _ y: CGFloat) -> [NativeHIDEvent] {
        guard x.isFinite, y.isFinite else { return [] }
        let dx = max(-2048, min(2048, x + remainder.x))
        let dy = max(-2048, min(2048, y + remainder.y))
        var a = Int(dx), b = Int(dy)
        remainder = CGPoint(x: dx - CGFloat(a), y: dy - CGFloat(b))
        var result = [NativeHIDEvent]()
        while a != 0 || b != 0 {
            let count = (max(abs(a), abs(b)) + 126) / 127
            let u = a / count, v = b / count
            result.append(.relative(dx: Int8(u), dy: Int8(v)))
            a -= u
            b -= v
        }
        return result
    }
    private var sentAbsolute: (x: Int16, y: Int16)?

    static func wheelStep(forDOM value: CGFloat) -> Int8 {
        guard value.isFinite else { return 0 }
        let scaled = (value / 120).rounded()
        let clamped = max(CGFloat(-128), min(CGFloat(127), scaled))
        return Int8(Int(clamped))
    }

    static func wheelStep(forDOMX value: CGFloat) -> Int8 { wheelStep(forDOM: value) }
    static func wheelStep(forDOMY value: CGFloat) -> Int8 { wheelStep(forDOM: value) }

    private static func buttonName(_ index: Int) -> String? {
        switch index {
        case 0: return "left"
        case 1: return "middle"
        case 2: return "right"
        default: return nil
        }
    }

    mutating func handle(_ command: Command) -> [NativeHIDEvent] {
        switch command.op {
        case "relative":
            return relative ? deltas(command.x, command.y) : []
        case "point", "preview":
            guard command.x.isFinite, command.y.isFinite else { return [] }
            let point = CGPoint(x: min(1, max(0, command.x)), y: min(1, max(0, command.y)))
            if relative {
                defer { pendingPoint = point }
                guard command.op == "point", let old = pendingPoint else { return [] }
                return deltas((point.x - old.x) * 1280, (point.y - old.y) * 720)
            }
            pendingPoint = point
            guard command.op == "point" else { return [] }
            return moveIfNeeded(to: point)
        case "down":
            guard let name = Self.buttonName(command.button) else { return [] }
            var events: [NativeHIDEvent] = []
            if !relative, let point = pendingPoint { events.append(contentsOf: moveIfNeeded(to: point)) }
            guard !heldButtons.contains(name) else { return events }
            heldButtons.append(name)
            events.append(.button(button: name, down: true))
            return events
        case "up":
            guard let name = Self.buttonName(command.button),
                  let index = heldButtons.firstIndex(of: name) else { return [] }
            heldButtons.remove(at: index)
            return [.button(button: name, down: false)]
        case "wheel":
            let stepX = Self.wheelStep(forDOMX: command.x)
            let stepY = Self.wheelStep(forDOMY: command.y)
            guard stepX != 0 || stepY != 0 else { return [] }
            return [.wheel(dx: stepX, dy: stepY)]
        case "keys":
            let codes = command.codes.filter { !$0.isEmpty }.prefix(6).map { $0 }
            guard !codes.isEmpty else { return [] }
            var events: [NativeHIDEvent] = codes.map { .key(code: $0, down: true) }
            events.append(contentsOf: codes.reversed().map { .key(code: $0, down: false) })
            return events
        case "keyDown":
            guard let code = HIDKeyboard.code(forUsage: command.button),
                  !heldKeys.contains(code) else { return [] }
            heldKeys.append(code)
            return [.key(code: code, down: true)]
        case "keyUp":
            guard let code = HIDKeyboard.code(forUsage: command.button),
                  let index = heldKeys.firstIndex(of: code) else { return [] }
            heldKeys.remove(at: index)
            return [.key(code: code, down: false)]
        case "hide":
            return releaseHeld()
        default:
            return []
        }
    }

    mutating func releaseHeld() -> [NativeHIDEvent] {
        var events: [NativeHIDEvent] = []
        for name in heldButtons.reversed() {
            events.append(.button(button: name, down: false))
        }
        heldButtons.removeAll()
        for code in heldKeys.reversed() {
            events.append(.key(code: code, down: false))
        }
        heldKeys.removeAll()
        return events
    }

    private mutating func moveIfNeeded(to point: CGPoint) -> [NativeHIDEvent] {
        let x = HIDCodec.absolute(point.x)
        let y = HIDCodec.absolute(point.y)
        if let sentAbsolute, sentAbsolute.x == x, sentAbsolute.y == y { return [] }
        sentAbsolute = (x, y)
        return [.move(x: x, y: y)]
    }
}

enum NativeStartupResumePolicy {
    static func sessionResumable(nativeReady: Bool, pending: Bool, armed: Bool,
                                 authenticated: Bool) -> Bool {
        nativeReady || pending || (armed && authenticated)
    }

    static func canResume(closed: Bool, nativeTransport: Bool, pending: Bool, resuming: Bool,
                          paused: Bool, armed: Bool, authenticated: Bool) -> Bool {
        !closed && nativeTransport && pending && !resuming && paused && armed && authenticated
    }

    static func canPause(closed: Bool, authenticated: Bool) -> Bool {
        !closed && authenticated
    }
}

enum NativeInputLossPolicy {
    static let graceSeconds: TimeInterval = 4

    static func shouldSchedule(closed: Bool, ready: Bool, inputAvailable: Bool) -> Bool {
        !closed && ready && !inputAvailable
    }

    static func shouldFail(closed: Bool, ready: Bool, inputAvailable: Bool) -> Bool {
        !closed && ready && !inputAvailable
    }
}

enum NativeGeometry {
    static func aspectFitBounds(source: CGSize, viewSize: CGSize) -> CGRect? {
        guard source.width.isFinite, source.height.isFinite,
              viewSize.width.isFinite, viewSize.height.isFinite,
              source.width > 0, source.height > 0,
              viewSize.width > 0, viewSize.height > 0 else { return nil }
        let scale = min(viewSize.width / source.width, viewSize.height / source.height)
        let width = source.width * scale
        let height = source.height * scale
        return CGRect(x: (viewSize.width - width) / 2 / viewSize.width,
                      y: (viewSize.height - height) / 2 / viewSize.height,
                      width: width / viewSize.width, height: height / viewSize.height)
    }

    static func remotePoint(forContainerNormalized command: CGPoint, layout: DesktopPresentation,
                            containerSize: CGSize) -> CGPoint? {
        guard containerSize.width > 0, containerSize.height > 0,
              command.x.isFinite, command.y.isFinite else { return nil }
        let containerPoint = CGPoint(x: command.x * containerSize.width,
                                     y: command.y * containerSize.height)
        let host = layout.inverseHost(containerPoint)
        let raw = layout.rawRect
        guard raw.width > 0, raw.height > 0 else { return nil }
        let x = (host.x - raw.minX) / raw.width
        let y = (host.y - raw.minY) / raw.height
        guard x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
}
