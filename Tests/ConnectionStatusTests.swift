import XCTest
import UIKit
@testable import GLKVMTouch

final class ConnectionStatusTests: XCTestCase {
    private func jsonData(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private func makeEdidHex() -> String {
        var block = [UInt8](repeating: 0, count: 128)
        block.replaceSubrange(0..<8, with: [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00])
        block[54] = 0x02
        block[55] = 0x3A
        block[56] = 0x80
        block[57] = 0x18
        block[58] = 0x70
        block[59] = 0x38
        block[60] = 0x2D
        block[61] = 0x40
        let sum = block[0..<127].reduce(0) { ($0 + Int($1)) & 0xFF }
        block[127] = UInt8((256 - sum) & 0xFF)
        return block.map { String(format: "%02x", $0) }.joined()
    }

    func testRowOrderTitlesAndIcons() {
        let native = ConnectionStatusDisplay.values(ConnectionStatusMetrics())
        let titles = ConnectionStatusRow.allCases.filter { native[$0] != nil }.map(\.title)
        XCTAssertEqual(titles, ["HDMI", "鼠标", "键盘", "音频", "视频格式", "EDID",
                                "码率", "帧率", "丢包率", "网络延迟", "传输方式"])
        for row in ConnectionStatusRow.allCases.prefix(4) {
            XCTAssertNotNil(row.iconName, "\(row) should have an icon")
        }
        for row in ConnectionStatusRow.allCases.dropFirst(4) {
            XCTAssertNil(row.iconName, "\(row) should not have an icon")
        }
    }

    func testFormatterValuesAndUnavailableFallbacks() {
        XCTAssertEqual(ConnectionStatusFormatter.hdmi(true), "已连接")
        XCTAssertEqual(ConnectionStatusFormatter.hdmi(false), "未连接")
        XCTAssertEqual(ConnectionStatusFormatter.hdmi(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.mouse(true), "在线")
        XCTAssertEqual(ConnectionStatusFormatter.mouse(false), "离线")
        XCTAssertEqual(ConnectionStatusFormatter.mouse(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.keyboard(true), "在线")
        XCTAssertEqual(ConnectionStatusFormatter.keyboard(false), "离线")
        XCTAssertEqual(ConnectionStatusFormatter.keyboard(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.audio(true), "已启用")
        XCTAssertEqual(ConnectionStatusFormatter.audio(false), "未启用")
        XCTAssertEqual(ConnectionStatusFormatter.audio(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.text(" WebSocket "), "WebSocket")
        XCTAssertEqual(ConnectionStatusFormatter.text(""), "—")
        XCTAssertEqual(ConnectionStatusFormatter.text(nil), "—")

        XCTAssertEqual(ConnectionStatusFormatter.bitrate(1250.0), "1250 kbps")
        XCTAssertEqual(ConnectionStatusFormatter.bitrate(0.0), "0 kbps")
        XCTAssertEqual(ConnectionStatusFormatter.bitrate(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.bitrate(-1), "—")
        XCTAssertEqual(ConnectionStatusFormatter.bitrate(Double.nan), "—")
        XCTAssertEqual(ConnectionStatusFormatter.bitrate(Double.infinity), "—")

        XCTAssertEqual(ConnectionStatusFormatter.fps(29.97), "30 fps")
        XCTAssertEqual(ConnectionStatusFormatter.fps(0.0), "0 fps")
        XCTAssertEqual(ConnectionStatusFormatter.fps(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.fps(-2), "—")
        XCTAssertEqual(ConnectionStatusFormatter.fps(Double.nan), "—")

        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(0.0), "0.0%")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(1.24), "1.2%")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(12.36), "12.4%")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(100.0), "100.0%")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(-0.1), "—")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(100.1), "—")
        XCTAssertEqual(ConnectionStatusFormatter.packetLoss(Double.nan), "—")

        XCTAssertEqual(ConnectionStatusFormatter.latency(0.0), "0 ms")
        XCTAssertEqual(ConnectionStatusFormatter.latency(12.4), "12 ms")
        XCTAssertEqual(ConnectionStatusFormatter.latency(23.6), "24 ms")
        XCTAssertEqual(ConnectionStatusFormatter.latency(nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.latency(-1), "—")
        XCTAssertEqual(ConnectionStatusFormatter.latency(Double.infinity), "—")

        XCTAssertEqual(ConnectionStatusFormatter.resolution("2560×1440"), "2560 × 1440")
        XCTAssertEqual(ConnectionStatusFormatter.resolution(" 1920 x 1080 "), "1920 × 1080")
        XCTAssertNil(ConnectionStatusFormatter.resolution(nil))
        XCTAssertNil(ConnectionStatusFormatter.resolution("   "))
        XCTAssertEqual(ConnectionStatusFormatter.sourceResolution(CGSize(width: 2560, height: 1440)),
                       "2560 × 1440")
        XCTAssertNil(ConnectionStatusFormatter.sourceResolution(nil))
        XCTAssertNil(ConnectionStatusFormatter.sourceResolution(CGSize(width: 0, height: 1440)))
        XCTAssertNil(ConnectionStatusFormatter.sourceResolution(CGSize(width: CGFloat.nan, height: 1440)))

        XCTAssertEqual(ConnectionStatusFormatter.videoFormat(transport: .directH264, codec: nil),
                       "Direct H.264")
        XCTAssertEqual(ConnectionStatusFormatter.videoFormat(transport: .webRTC, codec: "H.264"), "H.264")
        XCTAssertEqual(ConnectionStatusFormatter.videoFormat(transport: .webRTC, codec: nil), "—")
        XCTAssertEqual(ConnectionStatusFormatter.videoFormat(transport: nil, codec: "H.264"), "—")
        XCTAssertEqual(ConnectionStatusFormatter.transportName(.directH264), "WebSocket")
        XCTAssertEqual(ConnectionStatusFormatter.transportName(.webRTC), "WebRTC")
        XCTAssertEqual(ConnectionStatusFormatter.transportName(nil), "—")
    }

    func testHIDParsing() throws {
        let data = try jsonData(["ok": true, "result": [
            "mouse": ["online": true, "outputs": ["active": "usb"]],
            "keyboard": ["online": false],
            "jiggler": ["enabled": false]
        ]])
        XCTAssertEqual(ConnectionStatusParser.parseHID(data: data, statusCode: 200),
                       ConnectionStatusHID(mouseOnline: true, keyboardOnline: false))

        let partial = try jsonData(["ok": true, "result": [
            "mouse": ["online": true],
            "keyboard": [:]
        ]])
        XCTAssertEqual(ConnectionStatusParser.parseHID(data: partial, statusCode: 200),
                       ConnectionStatusHID(mouseOnline: true, keyboardOnline: nil))

        let nonBoolean = try jsonData(["ok": true, "result": [
            "mouse": ["online": 1],
            "keyboard": ["online": "true"]
        ]])
        XCTAssertNil(ConnectionStatusParser.parseHID(data: nonBoolean, statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseHID(data: data, statusCode: 401))
        XCTAssertNil(ConnectionStatusParser.parseHID(
            data: try jsonData(["ok": false, "result": ["mouse": ["online": true]]]), statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseHID(data: Data("not json".utf8), statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseHID(
            data: try jsonData(["ok": true, "result": ["mouse": [:], "keyboard": [:]]]), statusCode: 200))
    }

    func testStreamerHDMIParsingUsesSourceOnlineOnly() throws {
        let online = try jsonData(["ok": true, "result": [
            "streamer": ["source": ["online": true], "ready": false],
            "features": ["h264": true]
        ]])
        XCTAssertEqual(ConnectionStatusParser.parseHDMI(data: online, statusCode: 200), true)

        let offline = try jsonData(["ok": true, "result": [
            "streamer": ["source": ["online": false], "ready": true]
        ]])
        XCTAssertEqual(ConnectionStatusParser.parseHDMI(data: offline, statusCode: 200), false)

        let readyOnly = try jsonData(["ok": true, "result": [
            "streamer": ["source": [:], "ready": true]
        ]])
        XCTAssertNil(ConnectionStatusParser.parseHDMI(data: readyOnly, statusCode: 200))

        let flat = try jsonData(["ok": true, "result": ["source": ["online": true]]])
        XCTAssertEqual(ConnectionStatusParser.parseHDMI(data: flat, statusCode: 200), true)

        let nonBoolean = try jsonData(["ok": true, "result": [
            "streamer": ["source": ["online": 1], "ready": true]
        ]])
        XCTAssertNil(ConnectionStatusParser.parseHDMI(data: nonBoolean, statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseHDMI(data: online, statusCode: 404))
        XCTAssertNil(ConnectionStatusParser.parseHDMI(
            data: try jsonData(["ok": false, "result": ["streamer": ["source": ["online": true]]]]),
            statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseHDMI(data: Data("not json".utf8), statusCode: 200))
    }

    func testEDIDParsingUsesNativeParserAndResolutionFormatter() throws {
        let edid = makeEdidHex()
        let current = try jsonData(["ok": true, "result": ["edid": " \n\(edid)\t"]])
        XCTAssertEqual(ConnectionStatusParser.parseEDID(data: current, statusCode: 200), "1920 × 1080")

        let factory = try jsonData(["ok": true, "result": ["edid": ""]])
        XCTAssertNil(ConnectionStatusParser.parseEDID(data: factory, statusCode: 200))

        var bad = Array(edid)
        bad[bad.count - 1] = bad[bad.count - 1] == "0" ? "1" : "0"
        let invalid = try jsonData(["ok": true, "result": ["edid": String(bad)]])
        XCTAssertNil(ConnectionStatusParser.parseEDID(data: invalid, statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseEDID(data: current, statusCode: 500))
        XCTAssertNil(ConnectionStatusParser.parseEDID(
            data: try jsonData(["ok": true, "result": [:]]), statusCode: 200))
        XCTAssertNil(ConnectionStatusParser.parseEDID(data: Data("not json".utf8), statusCode: 200))
    }

    func testWebRTCStatisticsSampleParsing() {
        let stats: [String: ConnectionStatistic] = [
            "inbound-audio": ConnectionStatistic(type: "inbound-rtp", values: [
                "kind": "audio", "bytesReceived": 999_999
            ]),
            "inbound-video": ConnectionStatistic(type: "inbound-rtp", values: [
                "kind": "video", "bytesReceived": 220_000, "framesDecoded": 180,
                "packetsReceived": 320, "packetsLost": 8, "codecId": "codec-1"
            ]),
            "codec-1": ConnectionStatistic(type: "codec", values: ["mimeType": "video/H264"]),
            "pair-old": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "in progress", "currentRoundTripTime": 0.5
            ]),
            "pair-current": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "nominated": true, "currentRoundTripTime": 0.023
            ])
        ]
        let sample = WebRTCStatsParser.sample(stats)
        XCTAssertEqual(sample.bytesReceived ?? -1, 220_000, accuracy: 0.0001)
        XCTAssertEqual(sample.framesDecoded ?? -1, 180, accuracy: 0.0001)
        XCTAssertEqual(sample.packetsReceived ?? -1, 320, accuracy: 0.0001)
        XCTAssertEqual(sample.packetsLost ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(sample.roundTripTimeSeconds ?? -1, 0.023, accuracy: 0.0001)
        XCTAssertEqual(sample.codec, "H.264")

        let fallbackPair: [String: ConnectionStatistic] = [
            "inbound": ConnectionStatistic(type: "inbound-rtp", values: [
                "mediaType": "video", "bytesReceived": 10, "framesDecoded": 2,
                "packetsReceived": 3, "packetsLost": 0, "codecId": "vp8"
            ]),
            "vp8": ConnectionStatistic(type: "codec", values: ["mimeType": "video/VP8"]),
            "pair": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "currentRoundTripTime": 0.012
            ])
        ]
        let fallback = WebRTCStatsParser.sample(fallbackPair)
        XCTAssertEqual(fallback.codec, "VP8")
        XCTAssertEqual(fallback.roundTripTimeSeconds ?? -1, 0.012, accuracy: 0.0001)

        let selectedPair: [String: ConnectionStatistic] = [
            "transport": ConnectionStatistic(type: "transport", values: [
                "selectedCandidatePairId": "pair-selected"
            ]),
            "pair-selected": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "currentRoundTripTime": 0.011
            ]),
            "pair-nominated": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "nominated": true, "currentRoundTripTime": 0.5
            ])
        ]
        XCTAssertEqual(WebRTCStatsParser.sample(selectedPair).roundTripTimeSeconds ?? -1, 0.011,
                       accuracy: 0.0001)

        let failedSelectedPair: [String: ConnectionStatistic] = [
            "transport": ConnectionStatistic(type: "transport", values: [
                "selectedCandidatePairId": "pair-failed"
            ]),
            "pair-failed": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "failed", "nominated": true, "currentRoundTripTime": 0.001
            ]),
            "pair-plain": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "currentRoundTripTime": 0.05
            ]),
            "pair-nominated": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "nominated": true, "currentRoundTripTime": 0.02
            ])
        ]
        XCTAssertEqual(WebRTCStatsParser.sample(failedSelectedPair).roundTripTimeSeconds ?? -1, 0.02,
                       accuracy: 0.0001)

        let invalid: [String: ConnectionStatistic] = [
            "inbound": ConnectionStatistic(type: "inbound-rtp", values: [
                "kind": "video", "bytesReceived": -5, "framesDecoded": Double.nan,
                "packetsReceived": "12", "packetsLost": -2, "codecId": "missing"
            ]),
            "pair": ConnectionStatistic(type: "candidate-pair", values: [
                "state": "succeeded", "currentRoundTripTime": -0.2
            ])
        ]
        let empty = WebRTCStatsParser.sample(invalid)
        XCTAssertNil(empty.bytesReceived)
        XCTAssertNil(empty.framesDecoded)
        XCTAssertNil(empty.packetsReceived)
        XCTAssertNil(empty.packetsLost)
        XCTAssertNil(empty.roundTripTimeSeconds)
        XCTAssertNil(empty.codec)
        XCTAssertEqual(WebRTCStatsParser.normalizeCodec("video/H265"), "H.265")
        XCTAssertEqual(WebRTCStatsParser.normalizeCodec("video/av01"), "AV1")
        XCTAssertNil(WebRTCStatsParser.normalizeCodec("   "))
    }

    func testRateTrackerSamplesColdStartDeltasResetAndGuards() {
        var tracker = ConnectionRateTracker()
        let cold = tracker.update(ConnectionCounterSample(
            timestamp: 10, bytes: 1_000, frames: 10, packetsReceived: 100,
            packetsLost: 0, rttMilliseconds: 24))
        XCTAssertNil(cold.bitrateKbps)
        XCTAssertNil(cold.fps)
        XCTAssertNil(cold.packetLossPercent)
        XCTAssertEqual(cold.rttMilliseconds ?? -1, 24, accuracy: 0.0001)

        let steady = tracker.update(ConnectionCounterSample(
            timestamp: 11, bytes: 21_000, frames: 70, packetsReceived: 190,
            packetsLost: 10, rttMilliseconds: 30))
        XCTAssertEqual(steady.bitrateKbps ?? -1, 160, accuracy: 0.0001)
        XCTAssertEqual(steady.fps ?? -1, 60, accuracy: 0.0001)
        XCTAssertEqual(steady.packetLossPercent ?? -1, 10, accuracy: 0.0001)
        XCTAssertEqual(steady.rttMilliseconds ?? -1, 30, accuracy: 0.0001)

        let idle = tracker.update(ConnectionCounterSample(
            timestamp: 12, bytes: 21_000, frames: 70, packetsReceived: 190,
            packetsLost: 10, rttMilliseconds: 28))
        XCTAssertEqual(idle.bitrateKbps ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(idle.fps ?? -1, 0, accuracy: 0.0001)
        XCTAssertNil(idle.packetLossPercent)
        XCTAssertEqual(idle.rttMilliseconds ?? -1, 28, accuracy: 0.0001)

        let duplicate = tracker.update(ConnectionCounterSample(
            timestamp: 12, bytes: 31_000, frames: 100, packetsReceived: 220,
            packetsLost: 10, rttMilliseconds: 21))
        XCTAssertNil(duplicate.bitrateKbps)
        XCTAssertNil(duplicate.fps)
        XCTAssertNil(duplicate.packetLossPercent)
        XCTAssertEqual(duplicate.rttMilliseconds ?? -1, 21, accuracy: 0.0001)

        let resumed = tracker.update(ConnectionCounterSample(
            timestamp: 13, bytes: 41_000, frames: 130, packetsReceived: 250,
            packetsLost: 10, rttMilliseconds: 19))
        XCTAssertEqual(resumed.bitrateKbps ?? -1, 80, accuracy: 0.0001)
        XCTAssertEqual(resumed.fps ?? -1, 30, accuracy: 0.0001)
        XCTAssertEqual(resumed.packetLossPercent ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(resumed.rttMilliseconds ?? -1, 19, accuracy: 0.0001)

        let reset = tracker.update(ConnectionCounterSample(
            timestamp: 14, bytes: 100, frames: 5, packetsReceived: 5,
            packetsLost: 0, rttMilliseconds: 18))
        XCTAssertNil(reset.bitrateKbps)
        XCTAssertNil(reset.fps)
        XCTAssertNil(reset.packetLossPercent)
        XCTAssertEqual(reset.rttMilliseconds ?? -1, 18, accuracy: 0.0001)

        let afterReset = tracker.update(ConnectionCounterSample(
            timestamp: 15, bytes: 1_100, frames: 25, packetsReceived: 15,
            packetsLost: 1, rttMilliseconds: 17))
        XCTAssertEqual(afterReset.bitrateKbps ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(afterReset.fps ?? -1, 20, accuracy: 0.0001)
        XCTAssertEqual(afterReset.packetLossPercent ?? -1, 100.0 / 11.0, accuracy: 0.0001)

        let gap = tracker.update(ConnectionCounterSample(
            timestamp: 25, bytes: 5_100, frames: 50, packetsReceived: 50,
            packetsLost: 1, rttMilliseconds: 15))
        XCTAssertNil(gap.bitrateKbps)
        XCTAssertNil(gap.fps)
        XCTAssertNil(gap.packetLossPercent)
        XCTAssertEqual(gap.rttMilliseconds ?? -1, 15, accuracy: 0.0001)

        let afterGap = tracker.update(ConnectionCounterSample(
            timestamp: 26, bytes: 6_100, frames: 60, packetsReceived: 60,
            packetsLost: 1, rttMilliseconds: 14))
        XCTAssertEqual(afterGap.bitrateKbps ?? -1, 8, accuracy: 0.0001)
        XCTAssertEqual(afterGap.fps ?? -1, 10, accuracy: 0.0001)
        XCTAssertEqual(afterGap.packetLossPercent ?? -1, 0, accuracy: 0.0001)

        let invalid = tracker.update(ConnectionCounterSample(
            timestamp: 27, bytes: Double.nan, frames: 70, packetsReceived: 70,
            packetsLost: 1, rttMilliseconds: -5))
        XCTAssertNil(invalid.bitrateKbps)
        XCTAssertNil(invalid.fps)
        XCTAssertNil(invalid.packetLossPercent)
        XCTAssertNil(invalid.rttMilliseconds)

        let rebaseline = tracker.update(ConnectionCounterSample(
            timestamp: 28, bytes: 100, frames: 1, packetsReceived: 1,
            packetsLost: 0, rttMilliseconds: 10))
        XCTAssertNil(rebaseline.bitrateKbps)
        XCTAssertNil(rebaseline.fps)
        XCTAssertNil(rebaseline.packetLossPercent)
        XCTAssertEqual(rebaseline.rttMilliseconds ?? -1, 10, accuracy: 0.0001)

        tracker.reset()
        let resetCold = tracker.update(ConnectionCounterSample(
            timestamp: 29, bytes: 200, frames: 2, packetsReceived: 2, packetsLost: 0))
        XCTAssertNil(resetCold.bitrateKbps)
        XCTAssertNil(resetCold.fps)
        XCTAssertNil(resetCold.packetLossPercent)
        XCTAssertNil(resetCold.rttMilliseconds)
    }

    func testDisplayValuesForDirectWebRTCAndUnavailable() {
        let direct = ConnectionStatusMetrics(
            hdmiOnline: true, mouseOnline: true, keyboardOnline: false,
            audioEnabled: false, transport: .directH264, edid: "2560 × 1440", codec: nil,
            rates: ConnectionRates(bitrateKbps: 1_800, fps: 60,
                                   packetLossPercent: 0, rttMilliseconds: 12))
        let directValues = ConnectionStatusDisplay.values(direct)
        XCTAssertEqual(directValues[.hdmi], "已连接")
        XCTAssertEqual(directValues[.mouse], "在线")
        XCTAssertEqual(directValues[.keyboard], "离线")
        XCTAssertEqual(directValues[.audio], "未启用")
        XCTAssertEqual(directValues[.videoFormat], "Direct H.264")
        XCTAssertEqual(directValues[.edid], "2560 × 1440")
        XCTAssertEqual(directValues[.bitrate], "1800 kbps")
        XCTAssertEqual(directValues[.fps], "60 fps")
        XCTAssertEqual(directValues[.packetLoss], "—")
        XCTAssertEqual(directValues[.latency], "12 ms")
        XCTAssertEqual(directValues[.transport], "WebSocket")

        let webRTC = ConnectionStatusMetrics(
            hdmiOnline: false, mouseOnline: false, keyboardOnline: true,
            audioEnabled: true, transport: .webRTC, edid: nil, codec: "H.264",
            rates: ConnectionRates(bitrateKbps: 2_345.6, fps: 29.97,
                                   packetLossPercent: 1.24, rttMilliseconds: 23.4))
        let webValues = ConnectionStatusDisplay.values(webRTC)
        XCTAssertEqual(webValues[.hdmi], "未连接")
        XCTAssertEqual(webValues[.mouse], "离线")
        XCTAssertEqual(webValues[.keyboard], "在线")
        XCTAssertEqual(webValues[.audio], "已启用")
        XCTAssertEqual(webValues[.videoFormat], "H.264")
        XCTAssertEqual(webValues[.edid], "—")
        XCTAssertEqual(webValues[.bitrate], "2346 kbps")
        XCTAssertEqual(webValues[.fps], "30 fps")
        XCTAssertEqual(webValues[.packetLoss], "1.2%")
        XCTAssertEqual(webValues[.latency], "23 ms")
        XCTAssertEqual(webValues[.transport], "WebRTC")

        let unavailable = ConnectionStatusDisplay.values(ConnectionStatusMetrics())
        XCTAssertEqual(unavailable.count, 11)
        XCTAssertTrue(unavailable.values.allSatisfy { $0 == "—" })
    }

    func testShowOnlyKnownSourceResolutionsDistinctFromEDID() {
        var metrics = ConnectionStatusMetrics(transport: .directH264, edid: "2560x1440",
                                              sourceSize: CGSize(width: 2560, height: 1440))
        let matching = ConnectionStatusDisplay.values(metrics)
        XCTAssertEqual(matching.count, 11)
        XCTAssertEqual(matching[.edid], "2560 × 1440")
        XCTAssertNil(matching[.resolution])

        metrics.sourceSize = CGSize(width: 1920, height: 1080)
        let different = ConnectionStatusDisplay.values(metrics)
        XCTAssertEqual(different.count, 12)
        XCTAssertEqual(different[.resolution], "1920 × 1080")
        XCTAssertEqual(different[.edid], "2560 × 1440")
        metrics.edid = nil
        XCTAssertEqual(ConnectionStatusDisplay.values(metrics)[.resolution], "1920 × 1080")
        metrics.sourceSize = .zero
        XCTAssertNil(ConnectionStatusDisplay.values(metrics)[.resolution])
    }

    func testWebStatusShowsOnlyCurrentPageAndInputData() {
        let size = CGSize(width: 1920, height: 1080)
        let loading = ConnectionStatusDisplay.webValues(mode: .relay, loading: true, ready: true,
                                                        sourceSize: size, route: .connected)
        XCTAssertEqual(loading, [.session: "国内云设备网页", .picture: "加载中"])
        let waiting = ConnectionStatusDisplay.webValues(mode: .local, loading: false, ready: false,
                                                        sourceSize: nil, route: nil)
        XCTAssertEqual(waiting, [.session: "本地网页", .picture: "等待画面"])
        let active = ConnectionStatusDisplay.webValues(mode: .local, loading: false, ready: true,
                                                       sourceSize: size, route: .connected)
        XCTAssertEqual(active, [.session: "本地网页", .picture: "已识别画面",
                                .resolution: "1920 × 1080", .input: "同源通道已连接"])
        for route in [WebHIDRouteStatus.error, .closed, .timeout, .unavailable] {
            let fallback = ConnectionStatusDisplay.webValues(mode: .relay, loading: false, ready: true,
                                                             sourceSize: nil, route: route)
            XCTAssertTrue(fallback[.input]?.contains("网页回退") == true)
            XCTAssertNil(fallback[.resolution])
        }
        let practice = ConnectionStatusDisplay.webValues(mode: .practice, loading: false, ready: true,
                                                         sourceSize: nil, route: nil)
        XCTAssertEqual(practice, [.session: "离线练习", .picture: "已识别画面", .input: "练习页面"])
    }
}
