import XCTest
import UIKit
@testable import GLKVMTouch

private final class FakeTransport: ChinaCloudTransport {
    var responses: [(Data, HTTPURLResponse)] = []
    var error: Error?
    var requests: [URLRequest] = []
    var delay: UInt64 = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        if let error { throw error }
        guard !responses.isEmpty else { throw ChinaCloudError.network }
        return responses.removeFirst()
    }

    func enqueue(_ status: Int, _ json: String) {
        let url = URL(string: "https://api.glkvm.cn/test")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        responses.append((Data(json.utf8), response))
    }
}

private final class FakeStore: CloudSessionStore {
    var saved: CloudSession?
    var failLoad = false
    var failSave = false
    var failClear = false
    var clearCount = 0

    func load() throws -> CloudSession? {
        if failLoad { throw CloudSessionError.keychain(-1) }
        return saved
    }
    func save(_ session: CloudSession) throws {
        if failSave { throw CloudSessionError.keychain(-2) }
        saved = session
    }
    func clear() throws {
        clearCount += 1
        if failClear { throw CloudSessionError.keychain(-3) }
        saved = nil
    }
}

private final class FakeCredentialStore: CredentialStore {
    var cloud: RememberedCredential?
    var devices: [String: String] = [:]
    var clearAllCount = 0

    func loadCloudCredential() throws -> RememberedCredential? { cloud }
    func saveCloudCredential(account: String, password: String) throws {
        cloud = RememberedCredential(account: account, password: password)
    }
    func clearCloudCredential() throws { cloud = nil }
    func loadDevicePassword(key: String) throws -> String? { devices[key] }
    func saveDevicePassword(key: String, password: String) throws { devices[key] = password }
    func clearDevicePassword(key: String) throws { devices[key] = nil }
    func clearAllCredentials() throws { clearAllCount += 1; cloud = nil; devices = [:] }
}

private final class Box<T> {
    var value: T?
    init(_ value: T? = nil) { self.value = value }
}

@MainActor
final class ChinaCloudTests: XCTestCase {
    private let deviceId = "0123456789abcdef0123456789abcdef"
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000.123)
    private let relay = "https://desk.glkvm.cn/remote?token=fixture-token&device=AA%3ABB"

    private func makeClient(_ transport: FakeTransport, token: String = "") -> ChinaCloudClient {
        let now = fixedNow
        return ChinaCloudClient(transport: transport, token: token, deviceId: deviceId, now: { now })
    }

    private func expect<T>(_ expected: ChinaCloudError, _ operation: () async throws -> T,
                           file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as ChinaCloudError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func checkSignature(_ request: URLRequest, file: StaticString = #filePath, line: UInt = #line) {
        let signature = request.value(forHTTPHeaderField: "signature") ?? ""
        XCTAssertEqual(Data(base64Encoded: signature)?.count, 64, file: file, line: line)
    }

    private func find<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == id { return match }
        for child in view.subviews {
            if let found = find(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func wait(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    private func desktop() throws -> Desktop {
        try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? Desktop
        }.first)
    }

    private func json(_ object: [String: Any]) throws -> String {
        String(data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }

    func testEncryptionProduces64ByteCiphertext() throws {
        let data = try ChinaCloudCrypto.encryptData(Data("dummy".utf8))
        XCTAssertEqual(data.count, 64)
        let encoded = try ChinaCloudCrypto.encrypt("secret")
        XCTAssertEqual(Data(base64Encoded: encoded)?.count, 64)
        XCTAssertThrowsError(try ChinaCloudCrypto.encryptData(Data(repeating: 7, count: 64))) { error in
            guard let cloud = error as? ChinaCloudError else {
                XCTFail("Expected ChinaCloudError.crypto")
                return
            }
            XCTAssertEqual(cloud, .crypto)
        }
    }

    func testLoginRequestAndOTPVerification() async throws {
        let transport = FakeTransport()
        let meta = try json(["username": "demo@example.test", "email": "demo@example.test"])
        transport.enqueue(200, try json(["code": -2010, "info": "pending-token", "msg": meta]))
        transport.enqueue(200, try json(["code": 0, "info": ["token": "final-token"]]))
        let client = makeClient(transport)
        let result = try await client.login(name: "  demo@example.test \n", password: "password-123")
        XCTAssertEqual(result, .twoFactor(pendingToken: "pending-token",
                                          username: "demo@example.test", email: "demo@example.test"))
        let login = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(login.url?.absoluteString, "https://api.glkvm.cn/cloud-basic/cloud/v4/auth/login")
        XCTAssertEqual(login.httpMethod, "POST")
        XCTAssertEqual(login.value(forHTTPHeaderField: "token"), "")
        XCTAssertEqual(login.value(forHTTPHeaderField: "version"), "1.8.2")
        XCTAssertEqual(login.value(forHTTPHeaderField: "Content-Type"), "application/json")
        checkSignature(login)
        let body = try jsonBody(login)
        XCTAssertEqual(body["name"] as? String, "demo@example.test")
        let encrypted = try XCTUnwrap(body["password"] as? String)
        XCTAssertNotEqual(encrypted, "password-123")
        XCTAssertEqual(Data(base64Encoded: encrypted)?.count, 64)
        XCTAssertEqual(body["loginType"] as? String, "kvmWeb")
        XCTAssertEqual(body["deviceId"] as? String, deviceId)
        XCTAssertEqual(body["businessType"] as? String, "kvm")
        XCTAssertEqual(body["deviceType"] as? String, "web")
        XCTAssertEqual(body["osType"] as? String, "ios")
        XCTAssertEqual((body["appId"] as? NSNumber)?.intValue, 3)
        let final = try await client.verifyOTP(pendingToken: "pending-token", code: " 123456 ")
        XCTAssertEqual(final, "final-token")
        let check = try XCTUnwrap(transport.requests.dropFirst().first)
        XCTAssertEqual(check.url?.absoluteString, "https://api.glkvm.cn/cloud-basic/cloud/v2/user/check")
        XCTAssertEqual(check.httpMethod, "POST")
        XCTAssertNil(check.value(forHTTPHeaderField: "version"))
        XCTAssertEqual(check.value(forHTTPHeaderField: "token"), "")
        checkSignature(check)
        let otpBody = try jsonBody(check)
        XCTAssertEqual(otpBody["token"] as? String, "pending-token")
        XCTAssertEqual(otpBody["code"] as? String, "123456")
        XCTAssertEqual(otpBody["flag"] as? Bool, false)
        XCTAssertEqual(otpBody["loginDevice"] as? String, "kvmWeb")
        await expect(.invalidRequest) { try await client.verifyOTP(pendingToken: "p", code: "12ab56") }
        XCTAssertEqual(transport.requests.count, 2)
        let stringTransport = FakeTransport()
        stringTransport.enqueue(200, try json(["code": 0, "info": "string-token"]))
        let objectTransport = FakeTransport()
        objectTransport.enqueue(200, try json(["code": 0, "info": ["token": "object-token"]]))
        let stringLogin = try await makeClient(stringTransport).login(name: "demo", password: "pw")
        let objectLogin = try await makeClient(objectTransport).login(name: "demo", password: "pw")
        XCTAssertEqual(stringLogin, .authenticated("string-token"))
        XCTAssertEqual(objectLogin, .authenticated("object-token"))
    }

    func testDevicesResponsesAndInvalidPayloads() async throws {
        let transport = FakeTransport()
        let rows: [[String: Any]] = [
            ["deviceName": "办公室", "displayStatus": "001", "deviceIp": "192.0.2.10",
             "model": "GL-RM10", "mac": "AA:BB:CC:DD:EE:01", "version": "1.8.2"],
            ["name": "备用", "displayStatus": "002", "deviceIp": "192.0.2.11",
             "model": "GL-RM10", "mac": "AA:BB:CC:DD:EE:02", "version": "1.8.2"]
        ]
        transport.enqueue(200, try json(["code": 0, "info": rows]))
        transport.enqueue(200, try json(["code": 0, "info": ["records": [rows[0]]]]))
        transport.enqueue(200, try json(["code": 0, "info": []]))
        let client = makeClient(transport, token: "cloud-token")
        let devices = try await client.devices()
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0], ChinaCloudDevice(name: "办公室", displayStatus: "001",
            deviceIp: "192.0.2.10", model: "GL-RM10", mac: "AA:BB:CC:DD:EE:01", version: "1.8.2"))
        XCTAssertTrue(devices[0].isOnline)
        XCTAssertEqual(devices[1].name, "备用")
        XCTAssertFalse(devices[1].isOnline)
        let request = try XCTUnwrap(transport.requests.first)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.glkvm.cn")
        XCTAssertEqual(url.path, "/sdwan/web-kvm/device")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "cloud-token")
        XCTAssertNil(request.value(forHTTPHeaderField: "version"))
        checkSignature(request)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.map { $0.name }, ["searchText", "sort"])
        XCTAssertEqual(query.map { $0.value ?? "" }, ["", "deviceBindTime:desc"])
        let records = try await client.devices()
        XCTAssertEqual(records.count, 1)
        let empty = try await client.devices()
        XCTAssertTrue(empty.isEmpty)
        let invalid = FakeTransport()
        invalid.enqueue(200, try json(["code": 0, "info": ["unexpected": true]]))
        invalid.enqueue(200, try json(["code": 0, "info": [["foo": "bar"]]]))
        invalid.enqueue(200, "not json")
        let invalidClient = makeClient(invalid)
        for _ in 0..<3 {
            await expect(.invalidResponse) { try await invalidClient.devices() }
        }
        XCTAssertEqual(invalid.requests.count, 3)
    }

    func testExpiryAndErrorClassification() async throws {
        let transport = FakeTransport()
        for code in [10000002, -1002, -1010, -1011] {
            transport.enqueue(200, try json(["code": code, "info": NSNull()]))
        }
        transport.enqueue(401, "{}")
        transport.enqueue(200, try json(["code": 10000007, "msg": "captcha required"]))
        transport.enqueue(200, try json(["code": 10000005]))
        transport.enqueue(500, "server exploded")
        let client = makeClient(transport)
        for _ in 0..<4 {
            await expect(.sessionExpired) { try await client.devices() }
        }
        await expect(.sessionExpired) { try await client.devices() }
        await expect(.captcha) { try await client.devices() }
        await expect(.rejected(10000005)) { try await client.devices() }
        await expect(.server) { try await client.devices() }
        transport.error = URLError(.notConnectedToInternet)
        await expect(.offline) { try await client.devices() }
        transport.error = URLError(.timedOut)
        await expect(.network) { try await client.devices() }
        transport.error = URLError(.cancelled)
        await expect(.cancelled) { try await client.devices() }
    }

    func testAccessRejectsUnsafeRelayAndReturnsExactURL() async throws {
        let transport = FakeTransport()
        let rawRelay = relay
        transport.enqueue(200, try json(["code": 0, "info": ["url": rawRelay]]))
        transport.enqueue(200, try json(["code": 0, "info": ["url": "https://evil.example/relay"]]))
        transport.enqueue(200, try json(["code": 0, "info": ["url": "http://desk.glkvm.cn/relay"]]))
        transport.enqueue(200, try json(["code": 0, "info": ["url": "https://glkvm.cn.evil.test/relay"]]))
        transport.enqueue(200, try json(["code": 0, "info": [String: Any]()]))
        let client = makeClient(transport, token: "session-token")
        let url = try await client.access(mac: "AA:BB:CC:DD:EE:01")
        XCTAssertEqual(url, URL(string: rawRelay))
        XCTAssertEqual(url.absoluteString, rawRelay)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.path, "/sdwan/web-kvm/device/access")
        let query = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.map { $0.name }, ["mac"])
        XCTAssertEqual(query.map { $0.value ?? "" }, ["AA:BB:CC:DD:EE:01"])
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "session-token")
        XCTAssertNil(request.value(forHTTPHeaderField: "version"))
        checkSignature(request)
        for _ in 0..<4 {
            await expect(.invalidRelay) { try await client.access(mac: "AA:BB:CC:DD:EE:01") }
        }
        XCTAssertEqual(transport.requests.count, 5)
        await expect(.invalidRequest) { try await client.access(mac: "  ") }
        XCTAssertEqual(transport.requests.count, 5)
    }

    private func capture(_ name: String, of view: UIView) {
        view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNativeLoginListRelayAndLogout() async throws {
        let root = try desktop()
        root.stop()
        let previousRelay = root.home.relay
        let previousLogout = root.home.onLogoutWeb
        let store = FakeStore()
        let transport = FakeTransport()
        let meta = try json(["username": "demo@example.test", "email": "demo@example.test"])
        transport.enqueue(200, try json(["code": -2010, "info": "pending-ui", "msg": meta]))
        transport.enqueue(200, try json(["code": 0, "info": ["token": "final-ui-token"]]))
        let rows: [[String: Any]] = [
            ["deviceName": "办公室", "displayStatus": "001", "deviceIp": "192.0.2.10",
             "model": "GL-RM10", "mac": "AA:BB:CC:DD:EE:01", "version": "1.8.2"],
            ["deviceName": "机房备用", "displayStatus": "002", "deviceIp": "192.0.2.11",
             "model": "GL-RM10", "mac": "AA:BB:CC:DD:EE:02", "version": "1.8.2"]
        ]
        transport.enqueue(200, try json(["code": 0, "info": rows]))
        transport.enqueue(200, try json(["code": 0, "info": ["url": relay]]))
        defer {
            root.home.relay = previousRelay
            root.home.onLogoutWeb = previousLogout
            root.stop()
            root.home.configure(store: FakeStore(), client: makeClient(FakeTransport()),
                                credentials: FakeCredentialStore())
            root.view.layoutIfNeeded()
        }
        root.home.configure(store: store, client: makeClient(transport), credentials: FakeCredentialStore())
        root.view.layoutIfNeeded()
        let account = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        let password = try XCTUnwrap(find(UITextField.self, id: "cloudPassword", in: root.home))
        XCTAssertTrue(password.isSecureTextEntry)
        account.text = "demo@example.test"
        password.text = "synthetic-password"
        capture("NativeLogin", of: root.view)
        let loginButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        loginButton.sendActions(for: .primaryActionTriggered)
        let sawOTP = await wait { self.find(UITextField.self, id: "cloudOTP", in: root.home) != nil }
        XCTAssertTrue(sawOTP)
        let otpField = try XCTUnwrap(find(UITextField.self, id: "cloudOTP", in: root.home))
        otpField.text = "123456"
        let verifyButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        verifyButton.sendActions(for: .primaryActionTriggered)
        let loaded = await wait { self.find(UIButton.self, id: "device_AA:BB:CC:DD:EE:01", in: root.home) != nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(store.saved, CloudSession(account: "demo@example.test", token: "final-ui-token"))
        let online = try XCTUnwrap(find(UIButton.self, id: "device_AA:BB:CC:DD:EE:01", in: root.home))
        let offline = try XCTUnwrap(find(UIButton.self, id: "device_AA:BB:CC:DD:EE:02", in: root.home))
        XCTAssertTrue(online.isEnabled)
        XCTAssertFalse(offline.isEnabled)
        capture("NativeDevices", of: root.view)
        let opened = Box<URL>()
        root.home.relay = { opened.value = $0 }
        let before = transport.requests.count
        offline.sendActions(for: .touchUpInside)
        XCTAssertEqual(transport.requests.count, before)
        XCTAssertNil(opened.value)
        online.sendActions(for: .touchUpInside)
        let gotRelay = await wait { opened.value != nil }
        XCTAssertTrue(gotRelay)
        XCTAssertEqual(opened.value, URL(string: relay))
        XCTAssertEqual(opened.value?.absoluteString, relay)
        XCTAssertEqual(transport.requests.count, before + 1)
        XCTAssertEqual(transport.requests.last?.url?.path, "/sdwan/web-kvm/device/access")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "token"), "final-ui-token")
        let loggedOut = Box<Bool>(false)
        root.home.onLogoutWeb = { loggedOut.value = true }
        let logoutButton = try XCTUnwrap(find(UIButton.self, id: "cloudLogout", in: root.home))
        logoutButton.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(loggedOut.value == true)
        XCTAssertEqual(store.clearCount, 1)
        XCTAssertNil(store.saved)
        let accountAfter = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        XCTAssertTrue(accountAfter.text?.isEmpty ?? true)
    }

    func testPortalFallbackClearsPasswordAndDisablesWhileBusy() async throws {
        let root = try desktop()
        root.stop()
        let previousPortal = root.home.portal
        let previousLogout = root.home.onLogoutWeb
        let transport = FakeTransport()
        transport.delay = 300_000_000
        transport.enqueue(200, try json(["code": 0, "info": "token"]))
        defer {
            root.home.portal = previousPortal
            root.home.onLogoutWeb = previousLogout
            root.stop()
            root.home.configure(store: FakeStore(), client: makeClient(FakeTransport()),
                                credentials: FakeCredentialStore())
            root.view.layoutIfNeeded()
        }
        root.home.configure(store: FakeStore(), client: makeClient(transport), credentials: FakeCredentialStore())
        root.view.layoutIfNeeded()
        let account = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        let password = try XCTUnwrap(find(UITextField.self, id: "cloudPassword", in: root.home))
        account.text = "demo@example.test"
        password.text = "synthetic-password"
        _ = password.becomeFirstResponder()
        let portal = Box<Bool>(false)
        root.home.portal = { portal.value = true }
        let fallback = try XCTUnwrap(find(UIButton.self, id: "cloudPortal", in: root.home))
        XCTAssertTrue(fallback.isEnabled)
        fallback.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(portal.value == true)
        XCTAssertTrue(password.text?.isEmpty ?? true)
        XCTAssertFalse(password.isFirstResponder)
        password.text = "synthetic-password"
        let loginButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        loginButton.sendActions(for: .primaryActionTriggered)
        let busy = await wait { transport.requests.count == 1 }
        XCTAssertTrue(busy)
        let disabledFallback = find(UIButton.self, id: "cloudPortal", in: root.home)
        XCTAssertTrue(disabledFallback?.isEnabled == false)
    }

    func testCloudRememberedPasswordOptInTwoFactorEyeAndAccountEdit() async throws {
        let root = try desktop()
        root.stop()
        let store = FakeStore()
        let credentials = FakeCredentialStore()
        let transport = FakeTransport()
        let meta = try json(["username": "demo@example.test", "email": "demo@example.test"])
        transport.enqueue(200, try json(["code": -2010, "info": "pending-remember", "msg": meta]))
        transport.enqueue(200, try json(["code": 0, "info": ["token": "final-remember-token"]]))
        transport.enqueue(200, try json(["code": 0, "info": []]))
        defer {
            root.stop()
            root.home.configure(store: FakeStore(), client: makeClient(FakeTransport()),
                                credentials: FakeCredentialStore())
            root.view.layoutIfNeeded()
        }
        root.home.configure(store: store, client: makeClient(transport), credentials: credentials)
        root.view.layoutIfNeeded()
        let account = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        let password = try XCTUnwrap(find(UITextField.self, id: "cloudPassword", in: root.home))
        let remember = try XCTUnwrap(find(UISwitch.self, id: "cloudRemember", in: root.home))
        XCTAssertFalse(remember.isOn)
        XCTAssertTrue(password.isSecureTextEntry)
        account.text = "demo@example.test"
        password.text = "synthetic-password"
        let focused = password.becomeFirstResponder()
        if focused, let start = password.position(from: password.beginningOfDocument, offset: 3) {
            password.selectedTextRange = password.textRange(from: start, to: start)
        }
        let eye = try XCTUnwrap(password.rightView as? UIButton)
        eye.sendActions(for: .touchUpInside)
        XCTAssertFalse(password.isSecureTextEntry)
        XCTAssertEqual(password.text, "synthetic-password")
        if focused, let range = password.selectedTextRange {
            XCTAssertEqual(password.offset(from: password.beginningOfDocument, to: range.start), 3)
        }
        eye.sendActions(for: .touchUpInside)
        XCTAssertTrue(password.isSecureTextEntry)
        XCTAssertEqual(password.text, "synthetic-password")
        remember.isOn = true
        remember.sendActions(for: .valueChanged)
        XCTAssertNil(credentials.cloud)
        let loginButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        loginButton.sendActions(for: .primaryActionTriggered)
        let sawOTP = await wait { self.find(UITextField.self, id: "cloudOTP", in: root.home) != nil }
        XCTAssertTrue(sawOTP)
        XCTAssertNil(credentials.cloud)
        let otpField = try XCTUnwrap(find(UITextField.self, id: "cloudOTP", in: root.home))
        otpField.text = "123456"
        let verifyButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        verifyButton.sendActions(for: .primaryActionTriggered)
        let saved = await wait {
            store.saved?.token == "final-remember-token" && transport.requests.count == 3 &&
            credentials.cloud == RememberedCredential(account: "demo@example.test", password: "synthetic-password") &&
            self.find(UIButton.self, id: "cloudLogout", in: root.home) != nil
        }
        XCTAssertTrue(saved)
        XCTAssertEqual(transport.requests.count, 3)
        let logout = try XCTUnwrap(find(UIButton.self, id: "cloudLogout", in: root.home))
        logout.sendActions(for: .primaryActionTriggered)
        let prefilled = await wait {
            let account = self.find(UITextField.self, id: "cloudAccount", in: root.home)
            let password = self.find(UITextField.self, id: "cloudPassword", in: root.home)
            return account?.text == "demo@example.test" &&
                password?.text == "synthetic-password" && password?.isSecureTextEntry == true
        }
        XCTAssertTrue(prefilled)
        XCTAssertNotNil(credentials.cloud)
        let accountAfter = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        let passwordAfter = try XCTUnwrap(find(UITextField.self, id: "cloudPassword", in: root.home))
        accountAfter.text = "other@example.test"
        accountAfter.sendActions(for: .editingChanged)
        XCTAssertTrue(passwordAfter.text?.isEmpty ?? true)
        let rememberAfter = try XCTUnwrap(find(UISwitch.self, id: "cloudRemember", in: root.home))
        XCTAssertTrue(rememberAfter.isOn)
        rememberAfter.isOn = false
        rememberAfter.sendActions(for: .valueChanged)
        XCTAssertNil(credentials.cloud)
        XCTAssertTrue(passwordAfter.isSecureTextEntry)
    }

    func testCloudRememberedCredentialAccountSeparationAndSettingsClearAll() async throws {
        let root = try desktop()
        root.stop()
        let store = FakeStore()
        let credentials = FakeCredentialStore()
        credentials.cloud = RememberedCredential(account: "first@example.test", password: "first-password")
        credentials.devices["local|https://192.0.2.10:443"] = "synthetic-device-password"
        let transport = FakeTransport()
        transport.enqueue(200, try json(["code": 0, "info": "second-token"]))
        transport.enqueue(200, try json(["code": 0, "info": []]))
        defer {
            root.stop()
            root.home.configure(store: FakeStore(), client: makeClient(FakeTransport()),
                                credentials: FakeCredentialStore())
            root.view.layoutIfNeeded()
        }
        root.home.configure(store: store, client: makeClient(transport), credentials: credentials)
        root.view.layoutIfNeeded()
        let account = try XCTUnwrap(find(UITextField.self, id: "cloudAccount", in: root.home))
        let password = try XCTUnwrap(find(UITextField.self, id: "cloudPassword", in: root.home))
        let remember = try XCTUnwrap(find(UISwitch.self, id: "cloudRemember", in: root.home))
        XCTAssertEqual(account.text, "first@example.test")
        XCTAssertEqual(password.text, "first-password")
        XCTAssertTrue(password.isSecureTextEntry)
        XCTAssertTrue(remember.isOn)
        account.text = "second@example.test"
        account.sendActions(for: .editingChanged)
        XCTAssertTrue(password.text?.isEmpty ?? true)
        password.text = "second-password"
        let loginButton = try XCTUnwrap(find(UIButton.self, id: "cloudPrimary", in: root.home))
        loginButton.sendActions(for: .primaryActionTriggered)
        let saved = await wait {
            store.saved?.account == "second@example.test" &&
            credentials.cloud == RememberedCredential(account: "second@example.test", password: "second-password")
        }
        XCTAssertTrue(saved)
        XCTAssertEqual(credentials.cloud?.account, "second@example.test")
        root.home.cloudHome.forgetSession()
        XCTAssertNil(store.saved)
        XCTAssertNil(credentials.cloud)
        XCTAssertTrue(credentials.devices.isEmpty)
        XCTAssertGreaterThanOrEqual(credentials.clearAllCount, 1)
    }

    func testConsoleRelayTicketRefreshStaleForceOriginChangeAndCancellation() async throws {
        let old = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/remote?token=t1&device=AA"))
        let fresh = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/access/device/?token=t2"))
        let fresh2 = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/access/device/?token=t3"))
        let fresh3 = try XCTUnwrap(URL(string: "https://desk.glkvm.cn/access/device/?token=t4"))
        let changed = try XCTUnwrap(URL(string: "https://other.glkvm.cn/remote?token=t5"))
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let site = Console(practice: false, relay: old,
                           deviceIdentity: DeviceCredentialIdentity.cloud(account: "demo@example.test",
                                                                         deviceID: "AA:BB"),
                           now: { clock })
        var closed = false
        defer { if !closed { site.close() } }
        var calls: [URL] = []
        var cancelCount = 0
        var pending: ((Result<URL, CloudRelayRefreshError>) -> Void)?
        site.relayRefresh = { url, completion in
            calls.append(url)
            pending = completion
        }
        site.relayRefreshCancel = { cancelCount += 1 }
        var outcome: Result<URL, CloudRelayRefreshError>?
        site.refreshRelayAccessIfNeeded { outcome = $0 }
        guard let currentOutcome = outcome, case .success(let initial) = currentOutcome else {
            XCTFail("expected fresh ticket to be reused")
            return
        }
        XCTAssertEqual(initial, old)
        XCTAssertTrue(calls.isEmpty)

        clock.addTimeInterval(21)
        outcome = nil
        site.refreshRelayAccessIfNeeded { outcome = $0 }
        XCTAssertEqual(calls, [old])
        XCTAssertGreaterThanOrEqual(cancelCount, 1)
        pending?(.success(fresh))
        let firstRefresh = await wait {
            if let outcome, case .success(let value) = outcome { return value == fresh }
            return false
        }
        XCTAssertTrue(firstRefresh)
        XCTAssertEqual(site.relay, fresh)

        outcome = nil
        site.refreshRelayAccessIfNeeded { outcome = $0 }
        XCTAssertEqual(calls.count, 1)
        guard let reusedOutcome = outcome, case .success(let reused) = reusedOutcome else {
            XCTFail("expected refreshed ticket reuse")
            return
        }
        XCTAssertEqual(reused, fresh)

        outcome = nil
        site.refreshRelayAccessIfNeeded(force: true) { outcome = $0 }
        XCTAssertEqual(calls.count, 2)
        pending?(.success(fresh2))
        let forced = await wait {
            if let outcome, case .success(let value) = outcome { return value == fresh2 }
            return false
        }
        XCTAssertTrue(forced)
        XCTAssertEqual(site.relay, fresh2)

        outcome = nil
        site.refreshRelayAccessIfNeeded(force: true) { outcome = $0 }
        XCTAssertEqual(calls.count, 3)
        pending?(.success(changed))
        let originRejected = await wait {
            if let outcome, case .failure(let error) = outcome { return error == .originChanged }
            return false
        }
        XCTAssertTrue(originRejected)
        XCTAssertEqual(site.relay, fresh2)

        outcome = nil
        site.refreshRelayAccessIfNeeded(force: true) { outcome = $0 }
        XCTAssertEqual(calls.count, 4)
        let pendingAtClose = pending
        site.close()
        closed = true
        pendingAtClose?(.success(fresh3))
        let cancelled = await wait {
            if let outcome, case .failure(let error) = outcome { return error == .cancelled }
            return false
        }
        XCTAssertTrue(cancelled)
        XCTAssertEqual(site.relay, fresh2)
    }

    func testCloudHomeRelayRefreshSameOriginOriginChangeLogoutAndCancellation() async throws {
        let root = try desktop()
        root.stop()
        let previousRelay = root.home.relay
        let store = FakeStore()
        store.saved = CloudSession(account: "demo@example.test", token: "session-token")
        let transport = FakeTransport()
        let rows: [[String: Any]] = [[
            "deviceName": "办公室", "displayStatus": "001", "deviceIp": "192.0.2.10",
            "model": "GL-RM10", "mac": "AA:BB:CC:DD:EE:01", "version": "1.8.2"
        ]]
        transport.enqueue(200, try json(["code": 0, "info": rows]))
        transport.enqueue(200, try json(["code": 0, "info": ["url": relay]]))
        let opened = Box<URL>()
        root.home.relay = { opened.value = $0 }
        defer {
            root.home.relay = previousRelay
            root.stop()
            root.home.configure(store: FakeStore(), client: makeClient(FakeTransport()),
                                credentials: FakeCredentialStore())
            root.view.layoutIfNeeded()
        }
        root.home.configure(store: store, client: makeClient(transport), credentials: FakeCredentialStore())
        root.view.layoutIfNeeded()
        let loaded = await wait { self.find(UIButton.self, id: "device_AA:BB:CC:DD:EE:01", in: root.home) != nil }
        XCTAssertTrue(loaded)
        let device = try XCTUnwrap(find(UIButton.self, id: "device_AA:BB:CC:DD:EE:01", in: root.home))
        device.sendActions(for: .touchUpInside)
        let didOpen = await wait { opened.value != nil }
        XCTAssertTrue(didOpen)
        let expectedOrigin = try XCTUnwrap(opened.value)
        let freshURL = "https://desk.glkvm.cn/access/device/?token=fresh-ticket"
        transport.enqueue(200, try json(["code": 0, "info": ["url": freshURL]]))
        let refreshed = Box<Result<URL, CloudRelayRefreshError>>()
        root.home.cloudHome.refreshRelayAccess(expectedOrigin: expectedOrigin) { refreshed.value = $0 }
        let refreshDone = await wait {
            if let result = refreshed.value, case .success(let url) = result { return url.absoluteString == freshURL }
            return false
        }
        XCTAssertTrue(refreshDone)
        let accessRequests = transport.requests.filter { $0.url?.path == "/sdwan/web-kvm/device/access" }
        XCTAssertEqual(accessRequests.last?.value(forHTTPHeaderField: "token"), "session-token")
        let query = URLComponents(url: try XCTUnwrap(accessRequests.last?.url), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first(where: { $0.name == "mac" })?.value, "AA:BB:CC:DD:EE:01")

        transport.enqueue(200, try json(["code": 0, "info": ["url": "https://other.glkvm.cn/remote?token=bad"]]))
        let changed = Box<Result<URL, CloudRelayRefreshError>>()
        root.home.cloudHome.refreshRelayAccess(expectedOrigin: expectedOrigin) { changed.value = $0 }
        let changedDone = await wait {
            if let result = changed.value, case .failure(let error) = result { return error == .originChanged }
            return false
        }
        XCTAssertTrue(changedDone)

        transport.delay = 300_000_000
        transport.enqueue(200, try json(["code": 0, "info": ["url": freshURL]]))
        let cancelled = Box<Result<URL, CloudRelayRefreshError>>()
        root.home.cloudHome.refreshRelayAccess(expectedOrigin: expectedOrigin) { cancelled.value = $0 }
        root.home.cloudHome.cancelRelayRefresh()
        let cancelledDone = await wait {
            if let result = cancelled.value, case .failure(let error) = result { return error == .cancelled }
            return false
        }
        XCTAssertTrue(cancelledDone)
        transport.delay = 0

        let logout = try XCTUnwrap(find(UIButton.self, id: "cloudLogout", in: root.home))
        logout.sendActions(for: .primaryActionTriggered)
        let loggedOut = await wait { store.saved == nil && self.find(UIButton.self, id: "cloudPrimary", in: root.home) != nil }
        XCTAssertTrue(loggedOut)
        let before = transport.requests.count
        let afterLogout = Box<Result<URL, CloudRelayRefreshError>>()
        root.home.cloudHome.refreshRelayAccess(expectedOrigin: expectedOrigin) { afterLogout.value = $0 }
        guard let result = afterLogout.value, case .failure(let error) = result else {
            XCTFail("expected logout to clear held device")
            return
        }
        XCTAssertEqual(error, .unavailable)
        XCTAssertEqual(transport.requests.count, before)
    }
}
