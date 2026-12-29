import UIKit
import XCTest
@testable import GLKVMTouch

@MainActor
final class HomeFeedbackTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func testCoffeeOnlyShowsAlipayLinkForMatchingCode() throws {
        let coffee = CoffeeController()
        let views = descendants(of: coffee.view)
        let method = try XCTUnwrap(views.compactMap { $0 as? UISegmentedControl }.first)
        let link = try XCTUnwrap(views.compactMap { $0 as? UIButton }.first { $0.configuration?.title == "打开支付宝" })
        let code = try XCTUnwrap(views.first { $0.accessibilityLabel == "微信收款码" })
        XCTAssertTrue(link.isHidden)
        for index in [1, 0] {
            method.selectedSegmentIndex = index
            method.sendActions(for: .valueChanged)
            XCTAssertEqual(link.isHidden, index == 0)
            XCTAssertEqual(code.accessibilityLabel, index == 0 ? "微信收款码" : "支付宝收款码")
        }
    }

    func testCoffeeAndOtherSettingsUseTheSameIconColumn() throws {
        let home = Home()
        home.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let settings = try XCTUnwrap(descendants(of: home).compactMap { $0 as? UIButton }
            .first { $0.accessibilityLabel == "设置" })
        settings.sendActions(for: .touchUpInside)
        home.layoutIfNeeded()
        let cards = descendants(of: home).compactMap { $0 as? UIButton }.filter { $0.configuration?.subtitle != nil }
        let coffee = try XCTUnwrap(cards.first { $0.configuration?.title == "请我喝杯咖啡" })
        XCTAssertGreaterThanOrEqual(cards.count, 7)
        for card in cards {
            let icon = try XCTUnwrap(card.subviews.first { $0.accessibilityIdentifier == "settingsCardIcon" } as? UIImageView)
            XCTAssertNotNil(icon.image)
            XCTAssertEqual(icon.contentMode, .scaleAspectFit)
            XCTAssertEqual(icon.bounds.size, CGSize(width: 26, height: 26))
            XCTAssertEqual(card.configuration?.contentInsets.leading, coffee.configuration?.contentInsets.leading)
            XCTAssertGreaterThanOrEqual(card.bounds.height, 76)
        }
        var opened = false
        home.coffee = { opened = true }
        coffee.sendActions(for: .touchUpInside)
        XCTAssertTrue(opened)
    }

    func testLocalFavoritesAndLastConnectionRequireSavedIdentityAndReadyFrame() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try XCTUnwrap(Cloud.localURL("work.local"))
        let b = try XCTUnwrap(Cloud.localURL("work.local:8443"))
        let other = try XCTUnwrap(Cloud.localURL("other.local"))
        let id = try XCTUnwrap(DeviceCredentialIdentity.local(url: a))
        let info = RemotePreferences(id, defaults: defaults)
        let home = Home(localDefaults: defaults)
        var opened: [URL] = []
        home.local = { opened.append($0) }
        LocalSession.save(a, name: "办公室", in: defaults)
        LocalSession.save(b, name: "第二台", in: defaults)
        XCTAssertFalse(home.openSavedDevice(other))
        XCTAssertTrue(home.openSavedDevice(b))
        let pins = descendants(of: home).compactMap { $0 as? UIButton }.filter { $0.accessibilityIdentifier == "localPin" }
        try XCTUnwrap(pins.last).sendActions(for: .touchUpInside)
        XCTAssertTrue(info.pinnedDevice)
        XCTAssertEqual(LocalSession.displayed(in: defaults).map(\.name), ["办公室", "第二台"])
        XCTAssertEqual(opened, [b])
        XCTAssertTrue(home.openSavedDevice(a))
        XCTAssertNil(info.lastConnection)
        home.didConnect(id)
        XCTAssertNotNil(info.lastConnection)
        XCTAssertFalse(RemotePreferences(.local(url: b), defaults: defaults).pinnedDevice)
        LocalSession.save(a, name: nil, in: defaults)
        XCTAssertFalse(home.openSavedDevice(a))
        XCTAssertFalse(info.pinnedDevice)
        XCTAssertNil(info.lastConnection)
        XCTAssertEqual(opened, [b, a])
    }

    func testHomePinsDoNotLeakBetweenCloudAccounts() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = RemotePreferences(.cloud(account: "a", deviceID: "MAC"), defaults: defaults)
        let second = RemotePreferences(.cloud(account: "b", deviceID: "MAC"), defaults: defaults)
        first.toggleDevicePin()
        first.recordConnection()
        XCTAssertTrue(first.pinnedDevice)
        XCTAssertNotNil(first.lastConnectionText)
        XCTAssertFalse(second.pinnedDevice)
        XCTAssertNil(second.lastConnectionText)
    }

    func testReachabilityIsLocalCredentialFreeAndDoesNotAssertDeviceOffline() throws {
        for input in ["https://example.com", "http://10.0.0.1", "https://user:pw@demo.local", "https://demo.local/login"] {
            XCTAssertNil(SavedDeviceProbe.request(for: LocalSession(address: input, name: "")))
        }
        let request = try XCTUnwrap(SavedDeviceProbe.request(for: LocalSession(address: "https://kvm.local:8443", name: "")))
        XCTAssertEqual(request.httpMethod, "HEAD")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(SavedDeviceStatus.classify(URLError(.timedOut)), .unreachable)
        XCTAssertEqual(SavedDeviceStatus.classify(URLError(.serverCertificateUntrusted)), .untrusted)
        XCTAssertEqual(SavedDeviceStatus.classify(URLError(.cancelled)), .unknown)
    }

    func testSavedLocalDevicesConnectFromRowAndKeepManualDraft() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for index in 1...5 {
            let url = try XCTUnwrap(Cloud.localURL("kvm\(index).local"))
            LocalSession.save(url, name: "设备 \(index)", in: defaults)
        }
        let home = Home(localDefaults: defaults)
        home.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        var opened: [URL] = []
        home.local = { opened.append($0) }
        let tab = try XCTUnwrap(descendants(of: home).first { $0.accessibilityLabel == "本地连接" } as? UIButton)
        tab.sendActions(for: .touchUpInside)
        home.layoutIfNeeded()
        func matching(_ id: String) -> [UIView] {
            descendants(of: home).filter { $0.accessibilityIdentifier == id }
        }
        XCTAssertEqual(matching("localSavedConnect").count, 3)
        let menu = try XCTUnwrap(matching("localSavedMenu").first as? UIButton)
        XCTAssertTrue(menu.showsMenuAsPrimaryAction)
        XCTAssertGreaterThanOrEqual(menu.bounds.width, 44)
        XCTAssertEqual(menu.menu?.children.map(\.title), ["重命名", "移除本地记录"])
        let more = try XCTUnwrap(matching("localHistoryToggle").first as? UIButton)
        more.sendActions(for: .touchUpInside)
        XCTAssertEqual(matching("localSavedConnect").count, 5)
        let address = try XCTUnwrap(matching("localHost").first as? UITextField)
        let name = try XCTUnwrap(matching("localAlias").first as? UITextField)
        address.text = "work.local:8443"
        name.text = "办公室"
        let first = try XCTUnwrap(matching("localSavedConnect").first as? UIButton)
        XCTAssertEqual(first.configuration?.title, "设备 5")
        let last = try XCTUnwrap(matching("localSavedConnect").last as? UIButton)
        last.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, [try XCTUnwrap(Cloud.localURL("kvm1.local"))])
        XCTAssertEqual(address.text, "work.local:8443")
        XCTAssertEqual(name.text, "办公室")
        XCTAssertEqual((matching("localSavedConnect").first as? UIButton)?.configuration?.title, "设备 1")
        let connect = try XCTUnwrap(matching("localConnect").first as? UIButton)
        connect.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(opened.last, Cloud.localURL("work.local:8443"))
        XCTAssertEqual((matching("localSavedConnect").first as? UIButton)?.configuration?.title, "办公室")
        address.text = "invalid"
        connect.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened.count, 2)
    }

    func testLocalHistoryTreatsSameHostAndPortAsOneDeviceAndKeepsOrderOnRename() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("WORK.local", forKey: "localHost")
        defaults.set("Legacy", forKey: "localAlias")
        let work = try XCTUnwrap(Cloud.localURL("https://work.local:443/"))
        let other = try XCTUnwrap(Cloud.localURL("work.local:8443"))
        LocalSession.save(work, name: "work.local", in: defaults)
        XCTAssertEqual(LocalSession.list(in: defaults).map(\.name), [""])
        LocalSession.save(other, name: "备用", in: defaults)
        LocalSession.save(work, name: " 办公室 ", in: defaults, renameOnly: true)
        XCTAssertEqual(LocalSession.list(in: defaults).map(\.name), ["备用", "办公室"])
        LocalSession.save(work, name: nil, in: defaults)
        LocalSession.save(work, name: "已移除", in: defaults, renameOnly: true)
        XCTAssertEqual(LocalSession.list(in: defaults).map(\.address), [other.absoluteString])
    }

    func testCloudColumnWhileResizing() {
        let home = Home()
        for width: CGFloat in [320, 390, 440, 1024, 375] {
            home.frame = CGRect(x: 0, y: 0, width: width, height: 850)
            home.setNeedsLayout()
            home.layoutIfNeeded()
            let frame = home.cloudHome.convert(home.cloudHome.bounds, to: home)
            XCTAssertEqual(frame.width, min(620, width - 28), accuracy: 1)
            XCTAssertEqual(frame.midX, width / 2, accuracy: 1)
        }
    }

    func testMouseFeedbackIsNonInteractiveAndReplacesPriorText() {
        let badge = MouseFeedback(frame: .zero)
        let safe = CGRect(x: 54, y: 12, width: 720, height: 320)
        badge.show(.drag, in: safe)
        XCTAssertEqual(badge.text, "拖动")
        badge.show(.rightClick, in: safe)
        XCTAssertEqual(badge.text, "鼠标右键")
        XCTAssertTrue(safe.contains(badge.frame))
        XCTAssertFalse(badge.isUserInteractionEnabled)
        badge.clear()
        XCTAssertTrue(badge.isHidden)
    }
}
