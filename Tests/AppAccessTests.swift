import XCTest
@testable import GLKVMTouch

final class AppAccessTests: XCTestCase {
    func testAuthenticationDoesNotLoopAcrossSystemPromptActivation() {
        var access = AppAccessState(enabled: false)
        XCTAssertEqual(access, .open)
        XCTAssertFalse(access.begin(manual: false))
        access = AppAccessState(enabled: true)
        XCTAssertTrue(access.begin(manual: false))
        XCTAssertFalse(access.begin(manual: false))
        XCTAssertFalse(access.begin(manual: true))
        access.finish(success: false)
        XCTAssertEqual(access, .retry)
        XCTAssertFalse(access.begin(manual: false))
        XCTAssertTrue(access.begin(manual: true))
        access.finish(success: true)
        XCTAssertEqual(access, .open)
    }

    func testBackgroundRequiresANewAttempt() {
        var access = AppAccessState(enabled: true)
        XCTAssertTrue(access.begin(manual: false))
        access = AppAccessState(enabled: true)
        access.finish(success: true)
        XCTAssertEqual(access, .locked)
        XCTAssertTrue(access.begin(manual: false))
        access.finish(success: true)
        XCTAssertEqual(access, .open)
    }

    func testShortcutLookupUsesSavedEndpointsNotArbitraryURLs() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try XCTUnwrap(Cloud.localURL("office.local:443"))
        let renamed = try XCTUnwrap(Cloud.localURL("office.local/"))
        let second = try XCTUnwrap(Cloud.localURL("office.local:8443"))
        LocalSession.save(first, name: "办公室", in: defaults)
        let item = try XCTUnwrap(SavedKVMDevice.choices(in: defaults).first)
        XCTAssertEqual(item.label, "办公室")
        XCTAssertFalse(item.id.contains("office.local"))
        XCTAssertEqual(SavedKVMDevice.resolve(item.id, in: defaults), first)
        XCTAssertNil(SavedKVMDevice.resolve(first.absoluteString, in: defaults))
        LocalSession.save(renamed, name: "电脑", in: defaults)
        XCTAssertEqual(SavedKVMDevice.resolve(item.id, in: defaults), renamed)
        LocalSession.save(second, name: "电脑", in: defaults)
        let choices = SavedKVMDevice.choices(in: defaults)
        XCTAssertEqual(Set(choices.map(\.id)).count, 2)
        XCTAssertEqual(Set(choices.map(\.label)).count, 2)
        LocalSession.save(renamed, name: nil, in: defaults)
        XCTAssertNil(SavedKVMDevice.resolve(item.id, in: defaults))
    }

    func testMalformedLegacyAddressDoesNotBecomeAShortcut() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for invalid in ["https://user:pass@office.local", "https://192.168.1.1/?key=abc", "https://example.com"] {
            defaults.set(invalid, forKey: "localHost")
            XCTAssertTrue(SavedKVMDevice.choices(in: defaults).isEmpty)
        }
    }
}
