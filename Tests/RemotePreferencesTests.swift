import XCTest
@testable import GLKVMTouch

final class RemotePreferencesTests: XCTestCase {
    func testPerDeviceSettingsAndOrientationIsolation() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = RemotePreferences(.local(url: URL(string: "https://192.168.1.10")!), defaults: defaults)
        let other = RemotePreferences(.local(url: URL(string: "https://192.168.1.11")!), defaults: defaults)
        XCTAssertNotNil(local.key)
        XCTAssertNotEqual(local.key, other.key)
        XCTAssertTrue(local.configuration("touchProtection"))
        defaults.set(0.9, forKey: "mouseOpacity")
        local.set(0.5, "mouseOpacity")
        XCTAssertEqual(local.value("mouseOpacity", fallback: 0), 0.5)
        XCTAssertEqual(other.value("mouseOpacity", fallback: 0), 0.9)
        let landscape = RemotePreferences.Layout(rotation: 90, zoom: 1.5, lockY: 0.2, mouseY: 0.8)
        local.save(landscape, wide: true)
        XCTAssertEqual(local.layout(wide: true), landscape)
        XCTAssertEqual(local.layout(wide: false), .init())
        XCTAssertEqual(other.layout(wide: true), .init())
    }

    func testToolbarCanNeverHideMoreOrDuplicateItems() {
        XCTAssertEqual(RemotePreferences.validTools([]), ["more"])
        XCTAssertEqual(RemotePreferences.validTools(["keyboard", "bad", "keyboard"]), ["keyboard", "more"])
        XCTAssertEqual(RemotePreferences.validTools(["more", "status", "more"]), ["more", "status"])
    }

    func testPalmGuardAndTapDrift() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let edge = CGPoint(x: 6, y: 45), center = CGPoint(x: 150, y: 220)
        XCTAssertFalse(TouchProtection.looksLikePalm(radius: 12, point: edge, bounds: bounds))
        XCTAssertTrue(TouchProtection.looksLikePalm(radius: 32, point: edge, bounds: bounds))
        XCTAssertFalse(TouchProtection.looksLikePalm(radius: 32, point: center, bounds: bounds))
        XCTAssertTrue(TouchProtection.looksLikePalm(radius: 45, point: center, bounds: bounds))
        XCTAssertFalse(TouchProtection.cancelsTap(contacts: 1, required: 1, drift: 8))
        XCTAssertTrue(TouchProtection.cancelsTap(contacts: 1, required: 1, drift: 10))
        XCTAssertTrue(TouchProtection.cancelsTap(contacts: 2, required: 1, drift: 0))
        XCTAssertTrue(TouchProtection.cancelsTap(contacts: 2, required: 2, drift: 8))
    }
}
