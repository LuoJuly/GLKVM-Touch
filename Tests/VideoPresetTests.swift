import UIKit
import XCTest
@testable import GLKVMTouch

@MainActor
final class VideoPresetTests: XCTestCase {
    private func state(fps: (Int, Int) = (1, 60), bitrate: (Int, Int) = (500, 10_000),
                       h264: Bool = true, currentFPS: Int? = 30) -> NativeVideoStreamerState {
        NativeVideoStreamerState(
            features: .init(resolution: true, h264: h264, zeroDelay: true, vencMode: true),
            limits: .init(resolutions: ["1920x1080", "1280x720"], fpsMin: fps.0, fpsMax: fps.1,
                          bitrateMin: bitrate.0, bitrateMax: bitrate.1),
            params: .init(resolution: "1920x1080", desiredFPS: currentFPS, h264Bitrate: 4000,
                          zeroDelay: false, vencMode: "normal"))
    }

    func testTargetsRespectBothDeviceLimits() {
        let defaults = NativeVideoPreset.options(for: state())
        XCTAssertEqual(defaults.map(\.title), ["省流", "均衡", "清晰"])
        XCTAssertEqual(defaults.map(\.fps), [15, 30, 60])
        XCTAssertEqual(defaults.map(\.bitrate), [1500, 4000, 8000])
        let limited = NativeVideoPreset.options(for: state(fps: (20, 50), bitrate: (2000, 6000)))
        XCTAssertEqual(limited.map(\.fps), [20, 30, 50])
        XCTAssertEqual(limited.map(\.bitrate), [2000, 4000, 6000])
    }

    func testMissingFixedAndDuplicateOptions() {
        let fpsOnly = NativeVideoPreset.options(for: state(fps: (1, 30), h264: false))
        XCTAssertEqual(fpsOnly.map(\.fps), [15, 30])
        XCTAssertEqual(fpsOnly.map(\.title), ["15 fps", "30 fps"])
        XCTAssertTrue(fpsOnly.allSatisfy { $0.bitrate == nil })
        let bitrateOnly = NativeVideoPreset.options(for: state(currentFPS: nil))
        XCTAssertEqual(bitrateOnly.map(\.bitrate), [1500, 4000, 8000])
        XCTAssertTrue(bitrateOnly.allSatisfy { $0.fps == nil })
        XCTAssertTrue(NativeVideoPreset.options(for: state(fps: (30, 30), bitrate: (8000, 500))).isEmpty)
        XCTAssertTrue(NativeVideoPreset.options(for: state(fps: (1, 10), h264: false)).isEmpty)
    }

    func testSelectionPrefillsWithoutSavingAndManualEditClearsSelection() async throws {
        let original = state()
        let services = NativeVideoSettingsServices(
            transportLabel: "Direct H.264", sourceResolution: "1920 × 1080", viewOptions: .init(),
            updateView: { _ in false }, loadPrivacy: { .failure(.unavailable) },
            applyPrivacy: { _ in XCTFail("Unexpected privacy write"); return .failure(.unavailable) },
            loadStreamer: { .success(original) },
            applyStreamer: { _, _ in XCTFail("Unexpected streamer write"); return .failure(.unavailable) },
            loadEdid: { .failure(.unavailable) },
            applyEdid: { _ in XCTFail("Unexpected EDID write"); return .failure(.unavailable) },
            openFullWeb: { XCTFail("Unexpected web fallback") })
        let controller = SessionSettingsController(services: services)
        controller.loadViewIfNeeded()
        func find(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for child in view.subviews {
                if let result = find(id, in: child) { return result }
            }
            return nil
        }
        for _ in 0..<100 {
            if find("sessionVideoPreset", in: controller.view) != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let presets = try XCTUnwrap(find("sessionVideoPreset", in: controller.view) as? UISegmentedControl)
        let fps = try XCTUnwrap(find("sessionFps", in: controller.view) as? UITextField)
        let bitrate = try XCTUnwrap(find("sessionBitrate", in: controller.view) as? UITextField)
        let apply = try XCTUnwrap(find("sessionApplyStreamer", in: controller.view) as? UIButton)
        XCTAssertFalse(apply.isEnabled)
        presets.selectedSegmentIndex = 0
        presets.sendActions(for: .valueChanged)
        XCTAssertEqual(fps.text, "15")
        XCTAssertEqual(bitrate.text, "1500")
        XCTAssertTrue(apply.isEnabled)
        bitrate.text = "2200"
        bitrate.sendActions(for: .editingChanged)
        XCTAssertEqual(presets.selectedSegmentIndex, UISegmentedControl.noSegment)
        presets.selectedSegmentIndex = 1
        presets.sendActions(for: .valueChanged)
        XCTAssertFalse(apply.isEnabled)
    }
}
