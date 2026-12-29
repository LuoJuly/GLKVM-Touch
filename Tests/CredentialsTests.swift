import XCTest
import Foundation
import WebKit
@testable import GLKVMTouch

private final class MockCredentialStore: CredentialStore {
    var cloud: RememberedCredential?
    var devices: [String: String] = [:]
    var failDeviceSave = false
    var failDeviceClear = false
    var failCloudLoad = false
    var failClearAll = false

    func loadCloudCredential() throws -> RememberedCredential? {
        if failCloudLoad { throw CredentialStoreError.keychain(-1) }
        return cloud
    }
    func saveCloudCredential(account: String, password: String) throws {
        cloud = RememberedCredential(account: account, password: password)
    }
    func clearCloudCredential() throws { cloud = nil }
    func loadDevicePassword(key: String) throws -> String? { devices[key] }
    func saveDevicePassword(key: String, password: String) throws {
        if failDeviceSave { throw CredentialStoreError.keychain(-2) }
        devices[key] = password
    }
    func clearDevicePassword(key: String) throws {
        if failDeviceClear { throw CredentialStoreError.keychain(-3) }
        devices[key] = nil
    }
    func clearAllCredentials() throws {
        if failClearAll { throw CredentialStoreError.keychain(-4) }
        cloud = nil
        devices = [:]
    }
}

private final class MockAdminFiller: AdminPasswordFilling {
    var filled: String?
    var result: String?
    func fillAdminPassword(_ password: String, completion: @escaping (String?) -> Void) {
        filled = password
        completion(result)
    }
}

@MainActor
final class CredentialsTests: XCTestCase {
    private func find<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == id { return match }
        for child in view.subviews {
            if let found = find(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func wait(_ timeout: TimeInterval = 3, _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    private func runDomFill(web: WKWebView, password: String) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            web.callAsyncJavaScript(AdminPasswordFill.domScript, arguments: ["password": password],
                in: nil, in: .defaultClient) { result in
                let error: String?
                switch result {
                case .success(let value):
                    let body = value as? [String: Any]
                    if body?["ok"] as? Bool == true {
                        error = nil
                    } else {
                        error = AdminPasswordFill.message(reason: body?["reason"] as? String)
                    }
                case .failure:
                    error = AdminPasswordFill.message(reason: "failed")
                }
                continuation.resume(returning: error)
            }
        }
    }

    private func waitWebReady(_ web: WKWebView) async -> Bool {
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if !web.isLoading {
                do {
                    let result = try await web.evaluateJavaScript("""
                    (() => {
                        const field = document.getElementById('pw');
                        if (!field || document.readyState !== 'complete' || document.hidden ||
                            document.visibilityState !== 'visible' ||
                            innerWidth <= 1 || innerHeight <= 1) return false;
                        const r = field.getBoundingClientRect();
                        return r.width >= 8 && r.height >= 8;
                    })()
                    """)
                    if let ready = result as? Bool, ready { return true }
                } catch {}
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    func testDeviceIdentitySeparationAndOrigins() throws {
        let a = DeviceCredentialIdentity.cloud(account: " Demo@Example.test ", deviceID: "aa:bb")
        let aAgain = DeviceCredentialIdentity.cloud(account: "demo@example.test", deviceID: "AA:BB")
        let otherAccount = DeviceCredentialIdentity.cloud(account: "other@example.test", deviceID: "AA:BB")
        let otherDevice = DeviceCredentialIdentity.cloud(account: "demo@example.test", deviceID: "CC:DD")
        XCTAssertEqual(a.storageKey, aAgain.storageKey)
        XCTAssertNotEqual(a.storageKey, otherAccount.storageKey)
        XCTAssertNotEqual(a.storageKey, otherDevice.storageKey)
        let local = try XCTUnwrap(DeviceCredentialIdentity.local(url: URL(string: "https://192.0.2.10/console")!))
        let localDefaultPort = try XCTUnwrap(DeviceCredentialIdentity.local(url: URL(string: "https://192.0.2.10:443/other")!))
        let localPort = try XCTUnwrap(DeviceCredentialIdentity.local(url: URL(string: "https://192.0.2.10:8443/console")!))
        XCTAssertEqual(local.storageKey, localDefaultPort.storageKey)
        XCTAssertNotEqual(local.storageKey, localPort.storageKey)
        XCTAssertNotEqual(local.storageKey, a.storageKey)
        XCTAssertNil(DeviceCredentialIdentity.local(url: URL(string: "http://192.0.2.10/")!))
    }

    func testAdminPasswordSheetStoresPerIdentityRemasksAndFillsOnlyOnTap() async throws {
        let store = MockCredentialStore()
        let first = DeviceCredentialIdentity.cloud(account: "demo@example.test", deviceID: "AA:BB")
        let second = DeviceCredentialIdentity.cloud(account: "other@example.test", deviceID: "AA:BB")
        store.devices[first.storageKey] = "synthetic-admin-first"
        let filler = MockAdminFiller()
        let sheet = AdminPasswordSheet(identity: first, store: store, filler: filler)
        sheet.loadViewIfNeeded()
        let field = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: sheet.view))
        let remember = try XCTUnwrap(find(UISwitch.self, id: "adminRemember", in: sheet.view))
        let forget = try XCTUnwrap(find(UIButton.self, id: "adminForget", in: sheet.view))
        let fill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: sheet.view))
        XCTAssertEqual(field.text, "synthetic-admin-first")
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertTrue(remember.isOn)
        XCTAssertTrue(forget.isEnabled)
        XCTAssertNil(filler.filled)
        let eye = try XCTUnwrap(field.rightView as? UIButton)
        eye.sendActions(for: .touchUpInside)
        XCTAssertFalse(field.isSecureTextEntry)
        XCTAssertEqual(field.text, "synthetic-admin-first")
        eye.sendActions(for: .touchUpInside)
        XCTAssertTrue(field.isSecureTextEntry)
        field.text = "synthetic-admin-updated"
        fill.sendActions(for: .touchUpInside)
        let updated = await wait {
            store.devices[first.storageKey] == "synthetic-admin-updated" &&
            filler.filled == "synthetic-admin-updated"
        }
        XCTAssertTrue(updated)
        XCTAssertEqual(field.text, "synthetic-admin-updated")

        let otherSheet = AdminPasswordSheet(identity: second, store: store, filler: MockAdminFiller())
        otherSheet.loadViewIfNeeded()
        let otherField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: otherSheet.view))
        let otherRemember = try XCTUnwrap(find(UISwitch.self, id: "adminRemember", in: otherSheet.view))
        let otherForget = try XCTUnwrap(find(UIButton.self, id: "adminForget", in: otherSheet.view))
        XCTAssertTrue(otherField.text?.isEmpty ?? true)
        XCTAssertFalse(otherRemember.isOn)
        XCTAssertFalse(otherForget.isEnabled)

        store.devices[second.storageKey] = "synthetic-admin-second"
        let thirdSheet = AdminPasswordSheet(identity: second, store: store, filler: MockAdminFiller())
        thirdSheet.loadViewIfNeeded()
        let thirdField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: thirdSheet.view))
        let thirdRemember = try XCTUnwrap(find(UISwitch.self, id: "adminRemember", in: thirdSheet.view))
        let thirdForget = try XCTUnwrap(find(UIButton.self, id: "adminForget", in: thirdSheet.view))
        XCTAssertEqual(thirdField.text, "synthetic-admin-second")
        thirdRemember.isOn = false
        thirdRemember.sendActions(for: .valueChanged)
        XCTAssertNil(store.devices[second.storageKey])
        XCTAssertFalse(thirdForget.isEnabled)
        XCTAssertFalse(thirdRemember.isOn)

        store.devices[second.storageKey] = "synthetic-admin-second"
        let fourthSheet = AdminPasswordSheet(identity: second, store: store, filler: MockAdminFiller())
        fourthSheet.loadViewIfNeeded()
        let fourthField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: fourthSheet.view))
        let fourthForget = try XCTUnwrap(find(UIButton.self, id: "adminForget", in: fourthSheet.view))
        fourthForget.sendActions(for: .touchUpInside)
        XCTAssertNil(store.devices[second.storageKey])
        XCTAssertTrue(fourthField.text?.isEmpty ?? true)
        XCTAssertFalse(fourthForget.isEnabled)

        let errorFiller = MockAdminFiller()
        errorFiller.result = "页面存在多个或不确定的密码框，已停止填入。请手动输入。"
        let errorSheet = AdminPasswordSheet(identity: first, store: store, filler: errorFiller)
        errorSheet.loadViewIfNeeded()
        let errorField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: errorSheet.view))
        let errorFill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: errorSheet.view))
        errorField.text = "synthetic-error"
        errorFill.sendActions(for: .touchUpInside)
        let message = await wait {
            let label = self.find(UILabel.self, id: "adminMessage", in: errorSheet.view)
            return label?.text?.contains("多个") == true
        }
        XCTAssertTrue(message)
    }

    private func relativeLuminance(_ color: UIColor, traits: UITraitCollection) -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let resolved = color.resolvedColor(with: traits)
        XCTAssertTrue(resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        func linear(_ component: CGFloat) -> CGFloat {
            component <= 0.03928 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private func contrastRatio(_ first: UIColor, _ second: UIColor, traits: UITraitCollection) -> CGFloat {
        let a = relativeLuminance(first, traits: traits)
        let b = relativeLuminance(second, traits: traits)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testPasswordRevealButtonTitleContrastCaretRemaskAndSubmission() async throws {
        let parent = UIView()
        parent.overrideUserInterfaceStyle = .dark
        let field = SecurePasswordField(frame: CGRect(x: 0, y: 0, width: 320, height: 50))
        parent.addSubview(field)
        field.backgroundColor = ThemePalette.field
        field.placeholder = "密码"
        field.text = "synthetic-secret"
        let button = try XCTUnwrap(field.rightView as? PasswordRevealButton)
        XCTAssertEqual(button.title(for: .normal), "显示")
        XCTAssertNotNil(button.image(for: .normal))
        XCTAssertEqual(button.accessibilityIdentifier, "passwordEye")
        XCTAssertGreaterThanOrEqual(button.intrinsicContentSize.width, 82)
        XCTAssertGreaterThanOrEqual(button.intrinsicContentSize.height, 44)
        let right = field.rightViewRect(forBounds: CGRect(x: 0, y: 0, width: 320, height: 50))
        XCTAssertGreaterThanOrEqual(right.width, 82)
        XCTAssertGreaterThanOrEqual(right.height, 44)
        XCTAssertEqual(right.maxX, 316, accuracy: 0.5)
        XCTAssertEqual(field.overrideUserInterfaceStyle, .unspecified)
        let placeholder = try XCTUnwrap(field.attributedPlaceholder)
        let placeholderColor = try XCTUnwrap(
            placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let background = try XCTUnwrap(field.backgroundColor)
        let lightRatio = contrastRatio(placeholderColor, background, traits: lightTraits)
        let darkRatio = contrastRatio(placeholderColor, background, traits: darkTraits)
        XCTAssertGreaterThanOrEqual(lightRatio, 3.5, "light placeholder contrast: \(lightRatio)")
        XCTAssertGreaterThanOrEqual(darkRatio, 3.5, "dark placeholder contrast: \(darkRatio)")
        let lightLuminance = relativeLuminance(placeholderColor, traits: lightTraits)
        let darkLuminance = relativeLuminance(placeholderColor, traits: darkTraits)
        XCTAssertGreaterThan(darkLuminance, lightLuminance + 0.1)
        let editing = field.editingRect(forBounds: CGRect(x: 0, y: 0, width: 320, height: 50))
        XCTAssertLessThanOrEqual(editing.maxX, right.minX - 5)
        let titleColor = try XCTUnwrap(button.titleColor(for: .normal))
        let resolvedTitle = titleColor.resolvedColor(with: button.traitCollection)
        var red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        XCTAssertTrue(resolvedTitle.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertGreaterThan(blue, red)
        XCTAssertGreaterThan(blue, green)
        if let start = field.position(from: field.beginningOfDocument, offset: 3),
           let end = field.position(from: field.beginningOfDocument, offset: 8) {
            field.selectedTextRange = field.textRange(from: start, to: end)
        }
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(button.title(for: .normal), "隐藏")
        XCTAssertFalse(field.isSecureTextEntry)
        XCTAssertEqual(field.text, "synthetic-secret")
        XCTAssertEqual(button.accessibilityLabel, "隐藏密码")
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(button.title(for: .normal), "显示")
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertEqual(field.text, "synthetic-secret")
        button.sendActions(for: .touchUpInside)
        XCTAssertFalse(field.isSecureTextEntry)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertEqual(button.title(for: .normal), "显示")
        XCTAssertEqual(field.text, "synthetic-secret")

        let identity = try XCTUnwrap(DeviceCredentialIdentity.local(url: URL(string: "https://192.168.1.80")!))
        let filler = MockAdminFiller()
        filler.result = "设备返回错误"
        let suite = "GLKVMTouch-RevealTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let sheet = AdminPasswordSheet(identity: identity, store: MockCredentialStore(), filler: filler,
                                       purpose: .nativeWebRTC, defaults: defaults)
        sheet.loadViewIfNeeded()
        let rawAdminField = try XCTUnwrap(find(UITextField.self, id: "adminPassword", in: sheet.view))
        let adminField = try XCTUnwrap(rawAdminField as? SecurePasswordField)
        adminField.text = "native-secret"
        let eye = try XCTUnwrap(adminField.rightView as? UIButton)
        XCTAssertEqual(eye.title(for: .normal), "显示")
        eye.sendActions(for: .touchUpInside)
        XCTAssertEqual(eye.title(for: .normal), "隐藏")
        XCTAssertFalse(adminField.isSecureTextEntry)
        let fill = try XCTUnwrap(find(UIButton.self, id: "adminFill", in: sheet.view))
        fill.sendActions(for: .touchUpInside)
        let remasked = await wait { adminField.isSecureTextEntry && eye.title(for: .normal) == "显示" }
        XCTAssertTrue(remasked)
        XCTAssertEqual(adminField.text, "native-secret")
        XCTAssertEqual(filler.filled, "native-secret")
    }

    func testAdminPasswordFillOriginValidation() {
        XCTAssertEqual(AdminPasswordFill.originString(URL(string: "https://Device.Example.test:8443/path?x=1")),
                       "https://device.example.test:8443")
        XCTAssertEqual(AdminPasswordFill.originString(URL(string: "https://device.example.test/path")),
                       "https://device.example.test:443")
        XCTAssertNil(AdminPasswordFill.originString(URL(string: "http://device.example.test/")))
        XCTAssertNil(AdminPasswordFill.originString(URL(string: "https://user:pass@device.example.test/")))
        let expected = "https://device.example.test:8443"
        XCTAssertNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:8443/login"),
            expectedOrigin: expected, practice: false, isLoading: false, active: true))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:9443/login"),
            expectedOrigin: expected, practice: false, isLoading: false, active: true))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://other.example.test:8443/login"),
            expectedOrigin: expected, practice: false, isLoading: false, active: true))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:8443/login"),
            expectedOrigin: expected, practice: true, isLoading: false, active: true))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:8443/login"),
            expectedOrigin: expected, practice: false, isLoading: true, active: true))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:8443/login"),
            expectedOrigin: expected, practice: false, isLoading: false, active: false))
        XCTAssertNotNil(AdminPasswordFill.validate(url: URL(string: "https://device.example.test:8443/login"),
            expectedOrigin: nil, practice: false, isLoading: false, active: true))
    }

    func testAdminPasswordFillSyntheticFixtureAndSafety() async throws {
        let root = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? Desktop
        }.first)
        root.stop()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        root.view.addSubview(web)
        root.view.layoutIfNeeded()
        defer { web.removeFromSuperview(); root.view.layoutIfNeeded() }
        let origin = "https://device.example.test:8443"
        let html = """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        </head><body>
        <form id="login" onsubmit="document.body.dataset.submitted='yes';return false;">
        <div id="pw-wrap"><input id="pw" type="password" autocomplete="current-password"></div>
        <button type="submit">Sign in</button>
        </form></body></html>
        """
        web.loadHTMLString(html, baseURL: URL(string: origin + "/login")!)
        let ready = await waitWebReady(web)
        XCTAssertTrue(ready)
        let hidden = try await web.evaluateJavaScript("document.hidden") as? Bool
        XCTAssertEqual(hidden, false)
        let password = "synthetic-\"admin\"-$1\\path"
        let firstError = await runDomFill(web: web, password: password)
        XCTAssertNil(firstError)
        let value = try await web.evaluateJavaScript("document.getElementById('pw').value") as? String
        XCTAssertEqual(value, password)
        let submitted = try await web.evaluateJavaScript("document.body.dataset.submitted || ''") as? String
        XCTAssertEqual(submitted, "")
        _ = try await web.evaluateJavaScript(
            "(() => { const i = document.createElement('input'); i.type = 'password'; i.id = 'extra'; document.body.appendChild(i); return 'ok'; })()")
        let ambiguous = await runDomFill(web: web, password: "should-not-fill")
        XCTAssertNotNil(ambiguous)
        let unchanged = try await web.evaluateJavaScript("document.getElementById('pw').value") as? String
        XCTAssertEqual(unchanged, password)
        _ = try await web.evaluateJavaScript(
            "document.getElementById('extra').remove(); document.getElementById('pw').disabled = true; 'ok'")
        let disabled = await runDomFill(web: web, password: "should-not-fill")
        XCTAssertNotNil(disabled)
        _ = try await web.evaluateJavaScript("document.getElementById('pw').disabled = false; 'ok'")
        _ = try await web.evaluateJavaScript(
            "document.getElementById('pw-wrap').style.display = 'none'; 'ok'")
        let invisibleAncestor = await runDomFill(web: web, password: "should-not-fill")
        XCTAssertNotNil(invisibleAncestor)
        _ = try await web.evaluateJavaScript(
            "document.getElementById('pw-wrap').style.display = ''; document.getElementById('pw-wrap').style.position = 'fixed'; document.getElementById('pw-wrap').style.left = '-2000px'; 'ok'")
        let offscreen = await runDomFill(web: web, password: "should-not-fill")
        XCTAssertNotNil(offscreen)
        _ = try await web.evaluateJavaScript(
            "document.getElementById('pw-wrap').style.position = ''; document.getElementById('pw-wrap').style.left = ''; document.getElementById('login').setAttribute('action', 'https://evil.example.test/login'); 'ok'")
        let crossOriginForm = await runDomFill(web: web, password: "should-not-fill")
        XCTAssertNotNil(crossOriginForm)
        _ = try await web.evaluateJavaScript("document.getElementById('login').removeAttribute('action'); 'ok'")
        let mismatch = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            AdminPasswordFill.run(web: web, expectedOrigin: "https://other.example.test:8443",
                                  password: "should-not-fill") {
                continuation.resume(returning: $0)
            }
        }
        XCTAssertNotNil(mismatch)
        let stillOriginal = try await web.evaluateJavaScript("document.getElementById('pw').value") as? String
        XCTAssertEqual(stillOriginal, password)
        let submittedAfter = try await web.evaluateJavaScript("document.body.dataset.submitted || ''") as? String
        XCTAssertEqual(submittedAfter, "")
        let restored = await runDomFill(web: web, password: "synthetic-restored")
        XCTAssertNil(restored)
        let restoredValue = try await web.evaluateJavaScript("document.getElementById('pw').value") as? String
        XCTAssertEqual(restoredValue, "synthetic-restored")
    }
}
