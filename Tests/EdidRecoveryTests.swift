import XCTest
@testable import GLKVMTouch

final class EdidRecoveryTests: XCTestCase {
    private var catalog: [NativeEdidPreset] { NativeDisplayPresets.sections(device: []).flatMap(\.presets) }

    func testDeviceIsolationAndUnavailableBackups() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = RemotePreferences(.cloud(account: "a", deviceID: "1"), defaults: defaults)
        let b = RemotePreferences(.cloud(account: "a", deviceID: "2"), defaults: defaults)
        let hd = try XCTUnwrap(catalog.first { $0.resolution == "1920×1080" })
        let uhd = try XCTUnwrap(catalog.first { $0.resolution == "3840×2160" })
        a.rememberEDID(uhd.edid.lowercased(), replacingWith: hd.edid)
        a.rememberEDID("", replacingWith: hd.edid)
        a.rememberEDID(hd.edid, replacingWith: hd.edid)
        XCTAssertNil(b.previousEdid)
        XCTAssertEqual(a.previousEdid, uhd.edid)
        var state = NativeEdidLoad(current: hd.edid, presets: nil, presetsError: .unavailable)
        XCTAssertEqual(state.recoveryPreset(previous: a.previousEdid)?.resolution, "3840×2160")
        XCTAssertNil(state.recoveryPreset(previous: "invalid"))
        XCTAssertNil(state.recoveryPreset(previous: hd.edid))
        state.model = "GL-RMQ1"
        XCTAssertNil(state.recoveryPreset(previous: a.previousEdid))
        state.model = "RM10"
        for raw in ["", "unknown"] {
            state.current = raw
            XCTAssertNil(state.recoveryPreset(previous: a.previousEdid))
        }
    }

    @MainActor
    func testRestoreChecksFreshStateBeforeBackupAndVerifiesReadback() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let profile = RemotePreferences(.cloud(account: "a", deviceID: "1"), defaults: defaults)
        let before = try XCTUnwrap(catalog.first { $0.resolution == "1920×1080" })
        let saved = try XCTUnwrap(catalog.first { $0.resolution == "3840×2160" })
        profile.rememberEDID(saved.edid, replacingWith: before.edid)
        let displayed = NativeEdidLoad(current: before.edid, presets: [], presetsError: nil)
        let restore = try XCTUnwrap(displayed.recoveryPreset(previous: profile.previousEdid))
        var fresh = displayed
        var writes = 0
        var response: Result<String, NativeVideoSettingsError> = .failure(.rejected)
        let services = NativeVideoSettingsServices(
            transportLabel: "WebRTC", sourceResolution: nil, viewOptions: .init(), updateView: { _ in false },
            loadPrivacy: { .failure(.unavailable) }, applyPrivacy: { _ in .failure(.unavailable) },
            loadStreamer: { .failure(.unavailable) }, applyStreamer: { _, _ in .failure(.unavailable) },
            loadEdid: { .success(fresh) }, applyEdid: { value in
                writes += 1
                XCTAssertEqual(value, saved.edid)
                XCTAssertEqual(profile.previousEdid, before.edid)
                return response
            }, openFullWeb: {})
        func attempt() async -> Result<String, NativeVideoSettingsError> {
            await services.writeConfirmedEdid(restore, displayed: displayed, restoring: true, profile: profile)
        }
        fresh.current = saved.edid
        _ = await attempt()
        fresh = displayed
        fresh.model = "Comet Q"
        _ = await attempt()
        XCTAssertEqual(writes, 0)
        fresh = displayed
        _ = await attempt()
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(profile.previousEdid, saved.edid)
        response = .success(before.edid)
        let mismatch = await attempt()
        XCTAssertEqual(mismatch, .failure(.notApplied))
        XCTAssertEqual(profile.previousEdid, saved.edid)
        response = .success(saved.edid)
        let success = await attempt()
        XCTAssertEqual(success, .success(saved.edid))
        XCTAssertEqual(profile.previousEdid, before.edid)
    }
}
