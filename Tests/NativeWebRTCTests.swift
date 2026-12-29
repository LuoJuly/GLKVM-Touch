import XCTest
import AVFoundation
import UIKit
@testable import GLKVMTouch

private func makeTestPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
    guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                              attributes as CFDictionary, &buffer) == kCVReturnSuccess else { return nil }
    return buffer
}

private final class EmptyCredentialStore: CredentialStore {
    func loadCloudCredential() throws -> RememberedCredential? { nil }
    func saveCloudCredential(account: String, password: String) throws {}
    func clearCloudCredential() throws {}
    func loadDevicePassword(key: String) throws -> String? { nil }
    func saveDevicePassword(key: String, password: String) throws {}
    func clearDevicePassword(key: String) throws {}
    func clearAllCredentials() throws {}
}

private final class CountingCredentialStore: CredentialStore {
    var deviceLoads = 0
    var loadError: Error?
    func loadCloudCredential() throws -> RememberedCredential? { nil }
    func saveCloudCredential(account: String, password: String) throws {}
    func clearCloudCredential() throws {}
    func loadDevicePassword(key: String) throws -> String? {
        deviceLoads += 1
        if let loadError { throw loadError }
        return nil
    }
    func saveDevicePassword(key: String, password: String) throws {}
    func clearDevicePassword(key: String) throws {}
    func clearAllCredentials() throws {}
}

private final class RecordingFiller: AdminPasswordFilling {
    var password: String?
    func fillAdminPassword(_ password: String, completion: @escaping (String?) -> Void) {
        self.password = password
        completion(nil)
    }
}

final class FakeJanusTransport: JanusTransport {
    private(set) var sent: [String] = []
    private(set) var cancelled = false
    private var completion: ((Result<String, Error>) -> Void)?

    func send(_ text: String, completion: @escaping (Error?) -> Void) {
        sent.append(text)
        completion(nil)
    }

    func receive(_ completion: @escaping (Result<String, Error>) -> Void) {
        self.completion = completion
    }

    func cancel() {
        cancelled = true
        completion = nil
    }

    func emit(_ text: String) {
        let callback = completion
        completion = nil
        callback?(.success(text))
    }

    func json(_ index: Int) throws -> [String: Any] {
        let data = Data(sent[index].utf8)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
final class NativeWebRTCTests: XCTestCase {
    private func loginOutcome(_ result: Result<String, NativeSessionError>) -> String {
        switch result {
        case .success(let token): return "ok:\(token)"
        case .failure(let error): return "err:\(error)"
        }
    }

    private func jsonString(_ object: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return String(data: data, encoding: .utf8)!
    }

    func testNativeEndpointOriginSafetyAndWebSocketURLs() throws {
        let local = try XCTUnwrap(NativeEndpoint.make(local: URL(string: "https://192.168.1.20:8443"),
                                                      relay: nil))
        XCTAssertTrue(local.isLocal)
        XCTAssertEqual(local.host, "192.168.1.20")
        XCTAssertEqual(local.port, 8443)
        XCTAssertEqual(local.httpURL(path: "/api/auth/login")?.absoluteString,
                       "https://192.168.1.20:8443/api/auth/login")
        let localWS = try XCTUnwrap(local.websocketURL(path: "/janus/ws", token: "tok+en"))
        XCTAssertEqual(localWS.scheme, "wss")
        XCTAssertEqual(localWS.host, "192.168.1.20")
        XCTAssertEqual(localWS.port, 8443)
        XCTAssertEqual(localWS.path, "/janus/ws")
        let query = URLComponents(url: localWS, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first(where: { $0.name == "auth_token" })?.value, "tok+en")

        XCTAssertNotNil(NativeEndpoint.make(local: URL(string: "https://glkvm.local"), relay: nil))
        XCTAssertNil(NativeEndpoint.make(local: URL(string: "http://192.168.1.20"), relay: nil))
        XCTAssertNil(NativeEndpoint.make(local: URL(string: "https://example.com"), relay: nil))
        XCTAssertNil(NativeEndpoint.make(local: URL(string: "https://user:pass@192.168.1.20"), relay: nil))
        XCTAssertNil(NativeEndpoint.make(local: URL(string: "https://192.168.1.20/path?x=1"), relay: nil))

        let relayURL = "https://desk.glkvm.cn/remote?token=cloud-secret&device=AA%3ABB"
        let relay = try XCTUnwrap(NativeEndpoint.make(local: nil, relay: URL(string: relayURL)))
        XCTAssertFalse(relay.isLocal)
        XCTAssertEqual(relay.origin.absoluteString, "https://desk.glkvm.cn")
        XCTAssertEqual(relay.httpURL(path: "/api/turn/get_turn")?.absoluteString,
                       "https://desk.glkvm.cn/api/turn/get_turn")
        let relayWS = try XCTUnwrap(relay.websocketURL(path: "/janus/ws", token: "device-token"))
        XCTAssertEqual(relayWS.scheme, "wss")
        XCTAssertEqual(relayWS.host, "desk.glkvm.cn")
        XCTAssertEqual(relayWS.path, "/janus/ws")
        XCTAssertFalse(relayWS.absoluteString.contains("cloud-secret"))
        XCTAssertNil(relay.httpURL(path: "//evil.example/api"))
        XCTAssertNil(NativeEndpoint.make(local: nil, relay: URL(string: "http://desk.glkvm.cn/remote")))
        XCTAssertNil(NativeEndpoint.make(local: nil, relay: URL(string: "https://desk.glkvm.cn.evil.test/remote")))
        XCTAssertNil(NativeEndpoint.make(local: nil, relay: URL(string: "https://desk.glkvm.cn:8443/remote")))
    }

    func testNativeLoginFormAndResponseParsing() {
        let body = NativeFormEncoder.loginBody(user: "admin", password: "p a+ss&=中文", expire: 0)
        XCTAssertEqual(String(data: body, encoding: .utf8),
                       "user=admin&passwd=p%20a%2Bss%26%3D%E4%B8%AD%E6%96%87&expire=0")

        let ok = jsonString(["ok": true, "result": ["token": "device-token", "expire": 0]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: Data(ok.utf8), statusCode: 200)),
                       "ok:device-token")
        let twoStep = jsonString(["ok": true, "result": ["two_step_required": true, "two_step_token": "x"]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: Data(twoStep.utf8), statusCode: 200)),
                       "err:\(NativeSessionError.twoFactorRequired)")
        let bad = jsonString(["ok": false, "error": "bad password"])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: Data(bad.utf8), statusCode: 403)),
                       "err:\(NativeSessionError.loginRejected)")
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: Data("not json".utf8), statusCode: 200)),
                       "err:\(NativeSessionError.invalidResponse)")
        let missing = jsonString(["ok": true, "result": ["expire": 0]])
        XCTAssertEqual(loginOutcome(NativeLoginParser.parse(data: Data(missing.utf8), statusCode: 200)),
                       "err:\(NativeSessionError.invalidResponse)")
    }

    func testNativeTURNResponseParsing() throws {
        let uris = jsonString(["ok": true, "result": [
            "uris": ["turn:relay.example:3478?transport=udp", "stun:relay.example:3478"],
            "username": "user", "password": "secret"
        ]])
        XCTAssertEqual(NativeTurnParser.parse(data: Data(uris.utf8), statusCode: 200),
                       [NativeIceServer(urls: ["turn:relay.example:3478?transport=udp", "stun:relay.example:3478"],
                                        username: "user", credential: "secret")])
        let urls = jsonString(["ok": true, "result": [
            "urls": ["turns:relay.example:5349"], "username": "u2", "credential": "c2"
        ]])
        XCTAssertEqual(NativeTurnParser.parse(data: Data(urls.utf8), statusCode: 200),
                       [NativeIceServer(urls: ["turns:relay.example:5349"], username: "u2", credential: "c2")])
        let ice = jsonString(["ok": true, "result": ["iceServers": [
            ["urls": ["turn:a.example:3478"], "username": "u", "password": "p"],
            ["url": "stun:b.example:3478"],
            ["username": "ignored"]
        ]]])
        XCTAssertEqual(NativeTurnParser.parse(data: Data(ice.utf8), statusCode: 200), [
            NativeIceServer(urls: ["turn:a.example:3478"], username: "u", credential: "p"),
            NativeIceServer(urls: ["stun:b.example:3478"], username: nil, credential: nil)
        ])
        XCTAssertEqual(NativeTurnParser.parse(data: Data(ice.utf8), statusCode: 404), [])
        XCTAssertEqual(NativeTurnParser.parse(data: Data("{}".utf8), statusCode: 200), [])
        let failed = jsonString(["ok": false, "result": ["uris": ["turn:x"]]])
        XCTAssertEqual(NativeTurnParser.parse(data: Data(failed.utf8), statusCode: 200), [])
    }

    func testNativeHIDKeyboardUsageMapping() {
        XCTAssertEqual(HIDKeyboard.code(forUsage: 4), "KeyA")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 29), "KeyZ")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 30), "Digit1")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 39), "Digit0")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 40), "Enter")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 44), "Space")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 58), "F1")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 69), "F12")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 70), "PrintScreen")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 79), "ArrowRight")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 82), "ArrowUp")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 89), "Numpad1")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 98), "Numpad0")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 100), "IntlBackslash")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 101), "ContextMenu")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 224), "ControlLeft")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 227), "MetaLeft")
        XCTAssertEqual(HIDKeyboard.code(forUsage: 228), "ControlRight")
        XCTAssertNil(HIDKeyboard.code(forUsage: 3))
        XCTAssertNil(HIDKeyboard.code(forUsage: 255))
    }

    func testNativeHIDBinaryPacketsAndFallbackJSON() throws {
        XCTAssertEqual(Array(NativeHIDEvent.key(code: "KeyQ", down: true).binary),
                       [0x01, 0x01, 0x4b, 0x65, 0x79, 0x51])
        XCTAssertEqual(Array(NativeHIDEvent.key(code: "KeyQ", down: false).binary),
                       [0x01, 0x00, 0x4b, 0x65, 0x79, 0x51])
        XCTAssertEqual(Array(NativeHIDEvent.button(button: "left", down: true).binary),
                       [0x02, 0x01] + Array("left".utf8))
        XCTAssertEqual(Array(NativeHIDEvent.button(button: "middle", down: false).binary),
                       [0x02, 0x00] + Array("middle".utf8))
        XCTAssertEqual(Array(NativeHIDEvent.button(button: "right", down: true).binary),
                       [0x02, 0x01] + Array("right".utf8))
        XCTAssertEqual(Array(NativeHIDEvent.move(x: -32768, y: 32767).binary),
                       [0x03, 0x80, 0x00, 0x7f, 0xff])
        XCTAssertEqual(Array(NativeHIDEvent.move(x: 0, y: -1).binary),
                       [0x03, 0x00, 0x00, 0xff, 0xff])
        XCTAssertEqual(Array(NativeHIDEvent.wheel(dx: 0, dy: 1).binary), [0x05, 0x01, 0x00, 0x01])
        XCTAssertEqual(Array(NativeHIDEvent.wheel(dx: 0, dy: -2).binary), [0x05, 0x01, 0x00, 0xfe])
        XCTAssertEqual(Array(NativeHIDEvent.wheel(dx: 2, dy: -1).binary), [0x05, 0x01, 0x02, 0xff])

        let moveJSON = NativeHIDEvent.move(x: -123, y: 456).jsonObject
        XCTAssertEqual(moveJSON["event_type"] as? String, "mouse_move")
        let to = (moveJSON["event"] as? [String: Any])?["to"] as? [String: Any]
        XCTAssertEqual(to?["x"] as? Int, -123)
        XCTAssertEqual(to?["y"] as? Int, 456)
        let wheelJSON = NativeHIDEvent.wheel(dx: 0, dy: -1).jsonObject
        XCTAssertEqual(wheelJSON["event_type"] as? String, "mouse_wheel")
        let event = wheelJSON["event"] as? [String: Any]
        XCTAssertEqual(event?["squash"] as? Bool, true)
        let delta = event?["delta"] as? [[String: Any]]
        XCTAssertEqual(delta?.first?["y"] as? Int, -1)
        let wheelXYJSON = NativeHIDEvent.wheel(dx: 2, dy: -1).jsonObject
        let xyDelta = (wheelXYJSON["event"] as? [String: Any])?["delta"] as? [[String: Any]]
        XCTAssertEqual(xyDelta?.first?["x"] as? Int, 2)
        XCTAssertEqual(xyDelta?.first?["y"] as? Int, -1)
        let keyJSON = NativeHIDEvent.key(code: "KeyA", down: true).jsonObject
        XCTAssertEqual(keyJSON["event_type"] as? String, "key")
        XCTAssertEqual((keyJSON["event"] as? [String: Any])?["key"] as? String, "KeyA")
        XCTAssertEqual((keyJSON["event"] as? [String: Any])?["state"] as? Bool, true)
    }

    func testNativeHIDMapperClickKeysWheelAndHide() {
        var mapper = NativeHIDMapper()
        XCTAssertEqual(mapper.handle(Command(op: "preview", x: 0.25, y: 0.75)), [])
        let down = mapper.handle(Command(op: "down", button: 0))
        XCTAssertEqual(down, [.move(x: -16384, y: 16383), .button(button: "left", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "down", button: 0)), [])
        XCTAssertEqual(mapper.handle(Command(op: "up", button: 0)), [.button(button: "left", down: false)])
        XCTAssertEqual(mapper.handle(Command(op: "up", button: 0)), [])
        XCTAssertEqual(mapper.handle(Command(op: "point", x: 0.25, y: 0.75)), [])
        XCTAssertEqual(mapper.handle(Command(op: "point", x: 0.5, y: 0.5)),
                       [.move(x: 0, y: 0)])
        XCTAssertEqual(mapper.handle(Command(op: "down", button: 1)), [.button(button: "middle", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "up", button: 1)), [.button(button: "middle", down: false)])
        XCTAssertEqual(mapper.handle(Command(op: "down", button: 2)), [.button(button: "right", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "up", button: 2)), [.button(button: "right", down: false)])

        XCTAssertEqual(mapper.handle(Command(op: "wheel", y: 120)), [.wheel(dx: 0, dy: 1)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", y: -240)), [.wheel(dx: 0, dy: -2)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", x: 120)), [.wheel(dx: 1, dy: 0)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", x: -240, y: 120)),
                       [.wheel(dx: -2, dy: 1)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", y: 99999)), [.wheel(dx: 0, dy: 127)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", y: -99999)), [.wheel(dx: 0, dy: -128)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", x: 99999)), [.wheel(dx: 127, dy: 0)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", x: -99999)), [.wheel(dx: -128, dy: 0)])
        XCTAssertEqual(mapper.handle(Command(op: "wheel", y: 0)), [])
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMY: .greatestFiniteMagnitude), 127)
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMY: -.greatestFiniteMagnitude), -128)
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMY: .infinity), 0)
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMX: .greatestFiniteMagnitude), 127)
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMX: -.greatestFiniteMagnitude), -128)
        XCTAssertEqual(NativeHIDMapper.wheelStep(forDOMX: -.infinity), 0)

        XCTAssertEqual(mapper.handle(Command(op: "keys", codes: ["ControlLeft", "AltLeft", "Delete"])), [
            .key(code: "ControlLeft", down: true),
            .key(code: "AltLeft", down: true),
            .key(code: "Delete", down: true),
            .key(code: "Delete", down: false),
            .key(code: "AltLeft", down: false),
            .key(code: "ControlLeft", down: false)
        ])
        XCTAssertEqual(mapper.handle(Command(op: "keyDown", button: 30)), [.key(code: "Digit1", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "keyDown", button: 30)), [])
        XCTAssertEqual(mapper.handle(Command(op: "keyUp", button: 30)), [.key(code: "Digit1", down: false)])
        XCTAssertEqual(mapper.handle(Command(op: "keyDown", button: 224)), [.key(code: "ControlLeft", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "keyDown", button: 4)), [.key(code: "KeyA", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "point", x: 0.1, y: 0.1)), [.move(x: -26214, y: -26214)])
        XCTAssertEqual(mapper.handle(Command(op: "down", button: 0)), [.button(button: "left", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "hide")), [
            .button(button: "left", down: false),
            .key(code: "KeyA", down: false),
            .key(code: "ControlLeft", down: false)
        ])
        XCTAssertEqual(mapper.handle(Command(op: "point", x: 0.1, y: 0.1)), [])
        XCTAssertEqual(mapper.handle(Command(op: "down", button: 0)), [.button(button: "left", down: true)])
        XCTAssertEqual(mapper.handle(Command(op: "up", button: 0)), [.button(button: "left", down: false)])
        XCTAssertEqual(HIDCodec.absolute(0), -32768)
        XCTAssertEqual(HIDCodec.absolute(0.25), -16384)
        XCTAssertEqual(HIDCodec.absolute(0.5), 0)
        XCTAssertEqual(HIDCodec.absolute(0.75), 16383)
        XCTAssertEqual(HIDCodec.absolute(1), 32767)
    }

    func testNativePointMappingAcrossZoomPanKeyboardAndRotation() throws {
        let source = CGSize(width: 1920, height: 1080)
        func check(viewSize: CGSize, zoom: CGFloat, pan: CGPoint) throws {
            let raw = try XCTUnwrap(NativeGeometry.aspectFitBounds(source: source, viewSize: viewSize))
            let layout = DesktopPresentation(rawBounds: raw, viewSize: viewSize, zoom: zoom, pan: pan)
            let rawRect = layout.rawRect
            let host = CGPoint(x: rawRect.minX + rawRect.width * 0.25,
                               y: rawRect.minY + rawRect.height * 0.75)
            let container = layout.containerPoint(forHost: host)
            let normalized = CGPoint(x: container.x / viewSize.width, y: container.y / viewSize.height)
            let mapped = try XCTUnwrap(NativeGeometry.remotePoint(
                forContainerNormalized: normalized, layout: layout, containerSize: viewSize))
            XCTAssertEqual(mapped.x, 0.25, accuracy: 0.002)
            XCTAssertEqual(mapped.y, 0.75, accuracy: 0.002)
            let center = try XCTUnwrap(NativeGeometry.remotePoint(
                forContainerNormalized: CGPoint(x: 0.5, y: 0.5), layout: layout, containerSize: viewSize))
            let expectedCenter = CGPoint(
                x: 0.5 - layout.effectivePan.x / layout.displayedSize.width,
                y: 0.5 - layout.effectivePan.y / layout.displayedSize.height)
            XCTAssertEqual(center.x, expectedCenter.x, accuracy: 0.002)
            XCTAssertEqual(center.y, expectedCenter.y, accuracy: 0.002)
            let displayCenter = CGPoint(x: layout.displayCenter.x / viewSize.width,
                                        y: layout.displayCenter.y / viewSize.height)
            let mappedDisplayCenter = try XCTUnwrap(NativeGeometry.remotePoint(
                forContainerNormalized: displayCenter, layout: layout, containerSize: viewSize))
            XCTAssertEqual(mappedDisplayCenter.x, 0.5, accuracy: 0.002)
            XCTAssertEqual(mappedDisplayCenter.y, 0.5, accuracy: 0.002)
        }
        try check(viewSize: CGSize(width: 390, height: 680), zoom: 1, pan: .zero)
        try check(viewSize: CGSize(width: 390, height: 680), zoom: 3.5, pan: CGPoint(x: 80, y: -35))
        try check(viewSize: CGSize(width: 393, height: 503), zoom: 3, pan: CGPoint(x: 160, y: 0))
        try check(viewSize: CGSize(width: 852, height: 393), zoom: 2.5, pan: CGPoint(x: -100, y: 40))
        let raw = try XCTUnwrap(NativeGeometry.aspectFitBounds(source: source, viewSize: CGSize(width: 390, height: 680)))
        let layout = DesktopPresentation(rawBounds: raw, viewSize: CGSize(width: 390, height: 680))
        let margin = try XCTUnwrap(NativeGeometry.remotePoint(
            forContainerNormalized: CGPoint(x: 0.5, y: 0.01), layout: layout,
            containerSize: CGSize(width: 390, height: 680)))
        XCTAssertEqual(margin.x, 0.5, accuracy: 0.002)
        XCTAssertEqual(margin.y, 0, accuracy: 0.001)
    }

    func testJanusSignalingFlowAckErrorsICEAndKeepalive() async throws {
        let transport = FakeJanusTransport()
        let signaling = JanusSignaling(transport: transport, keepalive: 0.05, connectTimeout: 1)
        var startError: NativeSessionError?
        var completed = false
        signaling.start { error in
            completed = true
            startError = error
        }
        XCTAssertEqual(transport.sent.count, 1)
        let create = try transport.json(0)
        XCTAssertEqual(create["janus"] as? String, "create")
        let createTx = try XCTUnwrap(create["transaction"] as? String)
        transport.emit(jsonString(["janus": "ack", "transaction": createTx]))
        transport.emit(jsonString(["janus": "success", "transaction": "wrong",
                                   "data": ["id": 999]]))
        transport.emit(jsonString(["janus": "success", "data": ["id": 998]]))
        XCTAssertEqual(transport.sent.count, 1)
        transport.emit(jsonString(["janus": "success", "transaction": createTx, "data": ["id": 123]]))
        XCTAssertEqual(transport.sent.count, 2)
        let attach = try transport.json(1)
        XCTAssertEqual(attach["janus"] as? String, "attach")
        XCTAssertEqual(attach["plugin"] as? String, "janus.plugin.ustreamer")
        XCTAssertEqual((attach["session_id"] as? NSNumber)?.intValue, 123)
        let attachTx = try XCTUnwrap(attach["transaction"] as? String)
        transport.emit(jsonString(["janus": "ack", "transaction": attachTx]))
        transport.emit(jsonString(["janus": "success", "data": ["id": 777]]))
        XCTAssertFalse(completed)
        transport.emit(jsonString(["janus": "success", "transaction": attachTx, "data": ["id": 456]]))
        XCTAssertTrue(completed)
        XCTAssertNil(startError)
        XCTAssertTrue(signaling.isReady)

        signaling.sendFeatures()
        signaling.sendWatch()
        signaling.sendAnswer(sdp: "answer-sdp")
        signaling.sendTrickle(JanusRemoteCandidate(candidate: "candidate:1", sdpMid: "0", sdpMLineIndex: 0))
        signaling.sendTrickleComplete()
        let base = transport.sent.count - 5
        let features = try transport.json(base)
        XCTAssertEqual(((features["body"] as? [String: Any])?["request"] as? String), "features")
        let watch = try transport.json(base + 1)
        let body = try XCTUnwrap(watch["body"] as? [String: Any])
        XCTAssertEqual(body["request"] as? String, "watch")
        let params = try XCTUnwrap(body["params"] as? [String: Any])
        XCTAssertEqual(params["orientation"] as? Int, 0)
        XCTAssertEqual(params["audio"] as? Bool, false)
        XCTAssertEqual(params["video"] as? Bool, true)
        XCTAssertEqual(params["mic"] as? Bool, false)
        XCTAssertEqual(params["camera"] as? Bool, false)
        XCTAssertEqual(params["video_format"] as? Int, 0)
        let answer = try transport.json(base + 2)
        XCTAssertEqual(answer["janus"] as? String, "message")
        XCTAssertEqual((answer["body"] as? [String: Any])?["request"] as? String, "start")
        let jsep = try XCTUnwrap(answer["jsep"] as? [String: Any])
        XCTAssertEqual(jsep["type"] as? String, "answer")
        XCTAssertEqual(jsep["sdp"] as? String, "answer-sdp")
        XCTAssertEqual((answer["handle_id"] as? NSNumber)?.intValue, 456)
        let trickle = try transport.json(base + 3)
        XCTAssertEqual(trickle["janus"] as? String, "trickle")
        XCTAssertEqual((trickle["candidate"] as? [String: Any])?["candidate"] as? String, "candidate:1")
        let complete = try transport.json(base + 4)
        XCTAssertEqual((complete["candidate"] as? [String: Any])?["completed"] as? Bool, true)

        var events: [JanusEvent] = []
        signaling.onEvent = { events.append($0) }
        transport.emit(jsonString(["janus": "ack"]))
        transport.emit(jsonString(["janus": "keepalive"]))
        XCTAssertTrue(events.isEmpty)
        transport.emit(jsonString(["janus": "event",
                                   "jsep": ["type": "offer", "sdp": "offer-sdp"]]))
        XCTAssertEqual(events.last, .offer(sdp: "offer-sdp"))
        let offerCount = events.count
        transport.emit(jsonString(["janus": "event",
                                   "jsep": ["type": "answer", "sdp": "not-an-offer"]]))
        transport.emit(jsonString(["janus": "event",
                                   "jsep": ["type": "offer", "sdp": ""]]))
        XCTAssertEqual(events.count, offerCount)
        transport.emit(jsonString(["janus": "trickle",
                                   "candidate": ["candidate": "bad-index", "sdpMid": "0",
                                                 "sdpMLineIndex": 70000]]))
        XCTAssertEqual(events.count, offerCount)
        transport.emit(jsonString(["janus": "trickle",
                                   "candidate": ["candidate": "remote-1", "sdpMid": "0", "sdpMLineIndex": 0]]))
        XCTAssertEqual(events.last, .remoteCandidate(JanusRemoteCandidate(candidate: "remote-1",
                                                                          sdpMid: "0", sdpMLineIndex: 0)))
        transport.emit(jsonString(["janus": "event",
                                   "plugindata": ["data": ["result": ["status": "started"]]]]))
        XCTAssertEqual(events.last, .started)
        transport.emit(jsonString(["janus": "error", "error": ["code": 490, "reason": "bad"]]))
        XCTAssertEqual(events.last, .error(code: 490, reason: "bad"))
        transport.emit(jsonString(["janus": "hangup"]))
        XCTAssertEqual(events.last, .hangup)

        try await Task.sleep(nanoseconds: 150_000_000)
        let keepaliveCount = transport.sent.filter { text in
            guard let raw = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
                  let object = raw as? [String: Any] else { return false }
            return object["janus"] as? String == "keepalive"
        }.count
        XCTAssertGreaterThan(keepaliveCount, 0)
        signaling.sendStop()
        XCTAssertEqual(try transport.json(transport.sent.count - 2)["janus"] as? String, "message")
        XCTAssertEqual(try transport.json(transport.sent.count - 1)["janus"] as? String, "hangup")
        signaling.close()
        XCTAssertTrue(transport.cancelled)
        XCTAssertFalse(signaling.isReady)
    }

    func testJanusSignalingStartupErrorAndTimeout() async throws {
        let rejected = FakeJanusTransport()
        let first = JanusSignaling(transport: rejected, keepalive: 0, connectTimeout: 1)
        var firstError: NativeSessionError?
        first.start { firstError = $0 }
        let create = try rejected.json(0)
        let tx = try XCTUnwrap(create["transaction"] as? String)
        rejected.emit(jsonString(["janus": "error", "transaction": tx,
                                  "error": ["code": 490, "reason": "bad"]]))
        XCTAssertEqual(firstError, .signalingUnavailable)
        XCTAssertTrue(rejected.cancelled)

        let silent = FakeJanusTransport()
        let timed = JanusSignaling(transport: silent, keepalive: 0, connectTimeout: 0.05)
        var timedError: NativeSessionError?
        timed.start { timedError = $0 }
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(timedError, .connectionTimeout)
        XCTAssertTrue(silent.cancelled)
    }

    private func find<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if view.accessibilityIdentifier == id, let match = view as? T { return match }
        for child in view.subviews {
            if let match = find(type, id: id, in: child) { return match }
        }
        return nil
    }

    func testNativeLoginSheetTextsConfirmationAndTransportSelector() throws {
        let url = try XCTUnwrap(URL(string: "https://192.168.1.50"))
        let identity = try XCTUnwrap(DeviceCredentialIdentity.local(url: url))
        let filler = RecordingFiller()
        let suite = "GLKVMTouch-SelectorTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(NativeTransportPreference.directH264.rawValue,
                     forKey: NativeTransportPreference.defaultsKey)
        let sheet = AdminPasswordSheet(identity: identity, store: EmptyCredentialStore(),
                                       filler: filler, purpose: .nativeWebRTC, defaults: defaults)
        sheet.loadViewIfNeeded()
        let fill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: sheet.view))
        XCTAssertEqual(fill.configuration?.title, "连接并登录")
        XCTAssertNil(find(UIButton.self, id: "adminFallback", in: sheet.view))
        let picker = try XCTUnwrap(find(UISegmentedControl.self, id: "adminTransport", in: sheet.view))
        XCTAssertEqual(picker.numberOfSegments, 4)
        XCTAssertEqual(picker.titleForSegment(at: 0), "自动")
        XCTAssertEqual(picker.titleForSegment(at: 1), "H.264")
        XCTAssertEqual(picker.titleForSegment(at: 2), "WebRTC")
        XCTAssertEqual(picker.titleForSegment(at: 3), "WebKit")
        XCTAssertEqual(picker.selectedSegmentIndex, 1)
        picker.selectedSegmentIndex = 2
        picker.sendActions(for: .valueChanged)
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .webRTC)
        let reopened = AdminPasswordSheet(identity: identity, store: EmptyCredentialStore(),
                                          filler: filler, purpose: .nativeWebRTC, defaults: defaults)
        reopened.loadViewIfNeeded()
        let reopenedPicker = try XCTUnwrap(find(UISegmentedControl.self, id: "adminTransport", in: reopened.view))
        XCTAssertEqual(reopenedPicker.selectedSegmentIndex, 2)
        let field = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: sheet.view))
        XCTAssertNil(filler.password)
        field.text = "device-pass"
        fill.sendActions(for: .touchUpInside)
        XCTAssertEqual(filler.password, "device-pass")
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .webRTC)

        reopenedPicker.selectedSegmentIndex = 3
        reopenedPicker.sendActions(for: .valueChanged)
        XCTAssertTrue(defaults.bool(forKey: AdminPasswordSheet.webKitDefaultsKey))
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .webRTC)
        XCTAssertTrue(reopenedPicker.isEnabled)
        let reopenedFill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: reopened.view))
        XCTAssertEqual(reopenedFill.configuration?.title, "打开网页版")
        let reopenedField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: reopened.view))
        let reopenedRemember = try XCTUnwrap(find(UISwitch.self, id: "adminRemember", in: reopened.view))
        let reopenedForget = try XCTUnwrap(find(UIButton.self, id: "adminForget", in: reopened.view))
        XCTAssertFalse(reopenedField.isEnabled)
        XCTAssertFalse(reopenedRemember.isEnabled)
        XCTAssertFalse(reopenedForget.isEnabled)
        XCTAssertTrue(reopenedField.isSecureTextEntry)
        let webKitAgain = AdminPasswordSheet(identity: identity, store: EmptyCredentialStore(),
                                             filler: filler, purpose: .nativeWebRTC, defaults: defaults)
        webKitAgain.loadViewIfNeeded()
        let againPicker = try XCTUnwrap(find(UISegmentedControl.self, id: "adminTransport", in: webKitAgain.view))
        XCTAssertEqual(againPicker.selectedSegmentIndex, 3)
        againPicker.selectedSegmentIndex = 0
        againPicker.sendActions(for: .valueChanged)
        XCTAssertFalse(defaults.bool(forKey: AdminPasswordSheet.webKitDefaultsKey))
        XCTAssertEqual(NativeTransportPreference.load(from: defaults), .automatic)
        let againField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: webKitAgain.view))
        let againFill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: webKitAgain.view))
        XCTAssertTrue(againField.isEnabled)
        XCTAssertTrue(againField.isSecureTextEntry)
        XCTAssertEqual(againFill.configuration?.title, "连接并登录")
    }

    func testRememberedWebKitSheetDefersKeychainLoadUntilNativeSelected() throws {
        let url = try XCTUnwrap(URL(string: "https://192.168.1.51"))
        let identity = try XCTUnwrap(DeviceCredentialIdentity.local(url: url))
        let suite = "GLKVMTouch-WebKitLazyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: AdminPasswordSheet.webKitDefaultsKey)
        let store = CountingCredentialStore()
        let sheet = AdminPasswordSheet(identity: identity, store: store,
                                       filler: RecordingFiller(), purpose: .nativeWebRTC, defaults: defaults)
        sheet.loadViewIfNeeded()
        XCTAssertEqual(store.deviceLoads, 0)
        let picker = try XCTUnwrap(find(UISegmentedControl.self, id: "adminTransport", in: sheet.view))
        XCTAssertEqual(picker.selectedSegmentIndex, 3)
        let field = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: sheet.view))
        XCTAssertFalse(field.isEnabled)
        picker.selectedSegmentIndex = 0
        picker.sendActions(for: .valueChanged)
        XCTAssertEqual(store.deviceLoads, 1)
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(field.isSecureTextEntry)
        field.text = "typed-secret"
        picker.selectedSegmentIndex = 3
        picker.sendActions(for: .valueChanged)
        picker.selectedSegmentIndex = 0
        picker.sendActions(for: .valueChanged)
        XCTAssertEqual(store.deviceLoads, 1)
        XCTAssertEqual(field.text, "typed-secret")
        XCTAssertTrue(field.isSecureTextEntry)

        defaults.set(false, forKey: AdminPasswordSheet.webKitDefaultsKey)
        let failing = CountingCredentialStore()
        failing.loadError = NSError(domain: "test", code: 1)
        let failingSheet = AdminPasswordSheet(identity: identity, store: failing,
                                              filler: RecordingFiller(), purpose: .nativeWebRTC, defaults: defaults)
        failingSheet.loadViewIfNeeded()
        XCTAssertEqual(failing.deviceLoads, 1)
        let message = find(UILabel.self, id: "adminMessage", in: failingSheet.view)
        XCTAssertEqual(message?.isHidden, false)
        XCTAssertTrue(message?.text?.contains("钥匙串") == true)
    }

    func testNativeInputLossPolicyGraceRecoveryAndTeardown() {
        XCTAssertEqual(NativeInputLossPolicy.graceSeconds, 4)
        XCTAssertTrue(NativeInputLossPolicy.shouldSchedule(closed: false, ready: true, inputAvailable: false))
        XCTAssertTrue(NativeInputLossPolicy.shouldFail(closed: false, ready: true, inputAvailable: false))
        XCTAssertFalse(NativeInputLossPolicy.shouldSchedule(closed: false, ready: true, inputAvailable: true))
        XCTAssertFalse(NativeInputLossPolicy.shouldFail(closed: false, ready: true, inputAvailable: true))
        XCTAssertFalse(NativeInputLossPolicy.shouldSchedule(closed: true, ready: true, inputAvailable: false))
        XCTAssertFalse(NativeInputLossPolicy.shouldFail(closed: true, ready: true, inputAvailable: false))
        XCTAssertFalse(NativeInputLossPolicy.shouldSchedule(closed: false, ready: false, inputAvailable: false))
        XCTAssertFalse(NativeInputLossPolicy.shouldFail(closed: false, ready: false, inputAvailable: false))
    }

    private func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        return condition()
    }

    @MainActor
    func testNativeWebRTCFrameConverterNV12RespectsStridesAndBounds() throws {
        let width = 4, height = 4, chroma = 2
        let strideY = 6, strideU = 4, strideV = 5
        var y = [UInt8](repeating: 0xEE, count: strideY * height)
        var u = [UInt8](repeating: 0xEE, count: strideU * chroma)
        var v = [UInt8](repeating: 0xEE, count: strideV * chroma)
        for row in 0..<height {
            for col in 0..<width { y[row * strideY + col] = UInt8(20 + row * 10 + col) }
        }
        for row in 0..<chroma {
            for col in 0..<chroma {
                u[row * strideU + col] = UInt8(80 + row * 10 + col)
                v[row * strideV + col] = UInt8(140 + row * 10 + col)
            }
        }
        let output = y.withUnsafeBufferPointer { yPtr in
            u.withUnsafeBufferPointer { uPtr in
                v.withUnsafeBufferPointer { vPtr in
                    NativeWebRTCFrameConverter.makeNV12(
                        width: width, height: height,
                        dataY: yPtr.baseAddress!, strideY: strideY,
                        dataU: uPtr.baseAddress!, strideU: strideU,
                        dataV: vPtr.baseAddress!, strideV: strideV)
                }
            }
        }
        let buffer = try XCTUnwrap(output)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), width)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), height)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer),
                       kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let baseY = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
        let baseUV = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
        let dstStrideY = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let dstStrideUV = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for row in 0..<height {
            let pointer = baseY.advanced(by: row * dstStrideY).assumingMemoryBound(to: UInt8.self)
            for col in 0..<width {
                XCTAssertEqual(pointer[col], UInt8(20 + row * 10 + col))
            }
        }
        for row in 0..<chroma {
            let pointer = baseUV.advanced(by: row * dstStrideUV).assumingMemoryBound(to: UInt8.self)
            for col in 0..<chroma {
                XCTAssertEqual(pointer[col * 2], UInt8(80 + row * 10 + col))
                XCTAssertEqual(pointer[col * 2 + 1], UInt8(140 + row * 10 + col))
            }
        }
        XCTAssertNil(y.withUnsafeBufferPointer { yPtr in
            u.withUnsafeBufferPointer { uPtr in
                v.withUnsafeBufferPointer { vPtr in
                    NativeWebRTCFrameConverter.makeNV12(
                        width: width, height: height,
                        dataY: yPtr.baseAddress!, strideY: width - 1,
                        dataU: uPtr.baseAddress!, strideU: strideU,
                        dataV: vPtr.baseAddress!, strideV: strideV)
                }
            }
        })
    }

    @MainActor
    func testNativeWebRTCVideoRendererReadinessOnlyAfterEnqueuedFrame() async throws {
        let renderer = NativeWebRTCVideoRenderer(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        var firstSizes: [CGSize] = []
        var changedSizes: [CGSize] = []
        var displayFailures = 0
        renderer.onFirstFrame = { firstSizes.append($0) }
        renderer.onFrameSize = { changedSizes.append($0) }
        renderer.onDisplayFailure = { displayFailures += 1 }
        var allowEnqueue = false
        renderer.enqueueHandler = { _, _ in allowEnqueue }

        renderer.setSize(CGSize(width: 640, height: 360))
        renderer.renderFrame(nil)
        let small = try XCTUnwrap(makeTestPixelBuffer(width: 16, height: 16))
        renderer.renderTestPixelBuffer(small)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertTrue(firstSizes.isEmpty)
        XCTAssertTrue(changedSizes.isEmpty)

        allowEnqueue = true
        renderer.renderTestPixelBuffer(small)
        let firstSeen = await waitUntil { firstSizes == [CGSize(width: 16, height: 16)] }
        XCTAssertTrue(firstSeen)
        renderer.renderTestPixelBuffer(small)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(firstSizes.count, 1)
        XCTAssertTrue(changedSizes.isEmpty)

        let large = try XCTUnwrap(makeTestPixelBuffer(width: 32, height: 18))
        renderer.renderTestPixelBuffer(large)
        let changedSeen = await waitUntil { changedSizes == [CGSize(width: 32, height: 18)] }
        XCTAssertTrue(changedSeen)
        XCTAssertEqual(firstSizes.count, 1)

        renderer.clear()
        renderer.renderTestPixelBuffer(small)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(firstSizes.count, 1)
        XCTAssertEqual(changedSizes.count, 1)
        XCTAssertEqual(displayFailures, 0)
    }

    @MainActor
    func testNativeSessionPauseAndResumeAreIdempotentWithoutReadySession() async throws {
        let url = try XCTUnwrap(URL(string: "https://192.168.1.50"))
        let endpoint = try XCTUnwrap(NativeEndpoint.make(local: url, relay: nil))
        let session = NativeWebRTCSession(endpoint: endpoint)
        XCTAssertFalse(session.isBackgroundPaused)
        XCTAssertFalse(session.isResumeArmed)
        XCTAssertFalse(session.pauseForBackground())
        XCTAssertFalse(session.isBackgroundPaused)
        XCTAssertFalse(session.resumeAfterBackground())
        session.pauseForBackground()
        session.resumeAfterBackground()
        session.close()
        session.close()
        XCTAssertFalse(session.isBackgroundPaused)
        let site = Console(practice: false, local: url, deviceIdentity: DeviceCredentialIdentity.local(url: url))
        site.open()
        site.prepareBackgroundPause()
        XCTAssertFalse(site.resumeAfterBackgroundIfNeeded())
        site.close()
    }

    @MainActor
    func testNativeConsoleDefersWebKitUntilFallback() throws {
        let url = try XCTUnwrap(URL(string: "https://192.168.1.50"))
        let identity = try XCTUnwrap(DeviceCredentialIdentity.local(url: url))
        let site = Console(practice: false, local: url, deviceIdentity: identity)
        XCTAssertTrue(site.canUseNative)
        site.open()
        XCTAssertTrue(site.isNativeTransport)
        XCTAssertNil(site.page)
        XCTAssertFalse(site.ready)
        XCTAssertTrue(site.loading)
        XCTAssertEqual(site.transportLabel, "原生视频")
        XCTAssertEqual(site.desktopPresentation, nil)
        site.close()
    }
}
