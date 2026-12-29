import XCTest
@testable import GLKVMTouch

final class SessionMonitorTests: XCTestCase {
    private let poor = ConnectionRates(bitrateKbps: 2_000, fps: 60, rttMilliseconds: 200)
    private let good = ConnectionRates(bitrateKbps: 2_000, fps: 60, rttMilliseconds: 100)

    private func stream(_ bitrate: Int? = 8_000, min: Int? = 100, max: Int? = 20_000,
                        h264: Bool = true, fps: Int = 60) -> NativeVideoStreamerState {
        NativeVideoStreamerState(
            features: .init(resolution: true, h264: h264, zeroDelay: true, vencMode: true),
            limits: .init(resolutions: ["1920x1080"], fpsMin: 10, fpsMax: 60,
                          bitrateMin: min, bitrateMax: max),
            params: .init(resolution: "1920x1080", desiredFPS: fps, h264Bitrate: bitrate,
                          zeroDelay: false, vencMode: "normal"))
    }

    func testHistoryKeepsOnlyLatest60SamplesAndPreservesGaps() {
        var history = SessionSignalHistory()
        for i in 0..<69 { history.append(ConnectionRates(rttMilliseconds: Double(i))) }
        history.append(ConnectionRates())
        XCTAssertEqual(history.samples.count, 60)
        XCTAssertEqual(history.samples.first?.rttMilliseconds, 10)
        XCTAssertNil(history.samples.last?.rttMilliseconds)
        XCTAssertEqual(SessionSignalHistory.hud(poor), "200 ms · 2.0 Mbps · 60 fps")
        XCTAssertEqual(SessionSignalHistory.hud(.init(bitrateKbps: 850)), "— · 850 kbps · —")
    }

    func testRequiresEditableBoundedH264() {
        XCTAssertNil(SessionBitratePolicy(stream(h264: false)))
        XCTAssertNil(SessionBitratePolicy(stream(nil)))
        XCTAssertNil(SessionBitratePolicy(stream(min: nil)))
        XCTAssertNil(SessionBitratePolicy(stream(min: -1)))
        XCTAssertNil(SessionBitratePolicy(stream(max: nil)))
        XCTAssertNil(SessionBitratePolicy(stream(max: 7_999)))
        XCTAssertNil(SessionBitratePolicy(stream(min: 8_000)))
        XCTAssertNil(SessionBitratePolicy(stream(min: 8_001, max: 7_999)))
    }

    func testOnlyConsecutiveBadNetworkEvidenceCanReduceBitrate() throws {
        var policy = try XCTUnwrap(SessionBitratePolicy(stream()))
        let loss = ConnectionRates(bitrateKbps: 500, packetLossPercent: 3, rttMilliseconds: 30)
        let stalled = ConnectionRates(bitrateKbps: 0, fps: 0, rttMilliseconds: 800)
        XCTAssertNil(policy.target(for: poor, at: 1))
        XCTAssertNil(policy.target(for: loss, at: 2))
        XCTAssertNil(policy.target(for: stalled, at: 3))
        XCTAssertNil(policy.target(for: poor, at: 4))
        XCTAssertNil(policy.target(for: poor, at: 5))
        XCTAssertNil(policy.target(for: poor, at: 12))
        XCTAssertNil(policy.target(for: loss, at: 13))
        XCTAssertEqual(policy.target(for: poor, at: 14), 6_000)
        XCTAssertEqual(policy.current, 8_000)
        XCTAssertNil(policy.target(for: ConnectionRates(), at: 15))
        for i in 16...25 {
            XCTAssertNil(policy.target(for: .init(bitrateKbps: 900, fps: 0), at: Double(i)))
        }
    }

    func testCooldownAndGradualRecoveryNeverExceedInitialTarget() throws {
        var policy = try XCTUnwrap(SessionBitratePolicy(stream()))
        XCTAssertTrue(policy.confirm(6_000, readback: stream(6_000), at: 0))
        for i in 1..<15 { XCTAssertNil(policy.target(for: good, at: Double(i))) }
        XCTAssertEqual(policy.target(for: good, at: 15), 7_000)
        XCTAssertTrue(policy.confirm(7_000, readback: stream(7_000), at: 15))
        for i in 16...24 { XCTAssertNil(policy.target(for: good, at: Double(i))) }
        XCTAssertNil(policy.target(for: poor, at: 25))
        for i in 26...34 { XCTAssertNil(policy.target(for: good, at: Double(i))) }
        XCTAssertEqual(policy.target(for: good, at: 35), 8_000)
        XCTAssertTrue(policy.confirm(8_000, readback: stream(), at: 35))
        for i in 36...60 { XCTAssertNil(policy.target(for: good, at: Double(i))) }
    }

    func testFloorUsesCeilingOfQuarterAndRespectsDeviceLimits() throws {
        for minimum in [100, 3_000] {
            var policy = try XCTUnwrap(SessionBitratePolicy(stream(8_003, min: minimum)))
            XCTAssertEqual(policy.minimum, max(2_001, minimum))
            for t in 0...120 {
                if let target = policy.target(for: poor, at: Double(t)) {
                    XCTAssertGreaterThanOrEqual(target, policy.minimum)
                    XCTAssertTrue(policy.confirm(target, readback: stream(target, min: minimum), at: Double(t)))
                }
            }
            XCTAssertEqual(policy.current, policy.minimum)
        }
    }

    func testOnlyBitrateIsWrittenAndExternalChangesBlockUpdates() throws {
        var policy = try XCTUnwrap(SessionBitratePolicy(stream()))
        let change = try XCTUnwrap(policy.update(for: 6_000, afterReading: stream()))
        XCTAssertEqual(change.query, [URLQueryItem(name: "h264_bitrate", value: "6000")])
        XCTAssertEqual(change.draft, NativeVideoSettingsDraft.from(stream(6_000)))
        XCTAssertNil(policy.update(for: 6_000, afterReading: stream(7_000)))
        XCTAssertNil(policy.update(for: 6_000, afterReading: stream(fps: 30)))
        XCTAssertNil(policy.update(for: 6_000, afterReading: stream(min: 200)))
        XCTAssertNil(policy.update(for: 1_999, afterReading: stream()))
        XCTAssertNil(policy.update(for: 8_001, afterReading: stream()))
        XCTAssertFalse(policy.confirm(6_000, readback: stream(7_000), at: 5))
        XCTAssertFalse(policy.confirm(6_000, readback: stream(6_000, fps: 30), at: 5))
        XCTAssertEqual(policy.current, 8_000)
        XCTAssertTrue(policy.confirm(6_000, readback: stream(6_000), at: 6))
        XCTAssertNil(policy.update(for: 5_000, afterReading: stream()))
        XCTAssertNotNil(policy.update(for: 5_000, afterReading: stream(6_000)))
    }

    func testUnavailableAndInvalidNetworkValuesAreNeutral() {
        XCTAssertEqual(SessionBitratePolicy.quality(.init()), .neutral)
        XCTAssertEqual(SessionBitratePolicy.quality(.init(packetLossPercent: .nan)), .neutral)
        XCTAssertEqual(SessionBitratePolicy.quality(.init(rttMilliseconds: .infinity)), .neutral)
        XCTAssertEqual(SessionBitratePolicy.quality(.init(packetLossPercent: 120)), .neutral)
        XCTAssertEqual(SessionBitratePolicy.quality(.init(packetLossPercent: 2, rttMilliseconds: 70)), .neutral)
        XCTAssertEqual(SessionBitratePolicy.quality(.init(packetLossPercent: 4)), .poor)
    }
}
