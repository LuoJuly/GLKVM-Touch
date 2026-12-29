import XCTest
import AVFoundation
import UIKit
@testable import GLKVMTouch

@MainActor
final class DirectH264Tests: XCTestCase {
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    private func bytes(fromHex hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return Data() }
            data.append(byte)
            index = next
        }
        return data
    }

    private func syntheticStream() throws -> (stream: Data, first: Data, second: Data) {
        let base64 = "AAAAAQkQAAAAAWdCwArZBHsBEAAAAwAQAAADAUjxImSAAAAAAWjLg8sgAAABZYiEBLxGKAAMxMcAAX1o4AAiQycnJ111111114AAAAABCTAAAAFBmjgL+Ng="
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        XCTAssertEqual(data.count, 89)
        let expectedHex = "000000010910000000016742c00ad9047b011000000300100000030148f12264800000000168cb83cb2000000165888404bc4628000cc4c700017d68e00022432727275d75d75d75d780000000010930000001419a380bf8d8"
        XCTAssertEqual(data, bytes(fromHex: expectedHex))
        let secondAUD = Data([0x00, 0x00, 0x00, 0x01, 0x09, 0x30])
        let split = try XCTUnwrap(data.range(of: secondAUD))
        XCTAssertEqual(split.lowerBound - data.startIndex, 74)
        let first = data.subdata(in: data.startIndex..<split.lowerBound)
        let second = data.subdata(in: split.lowerBound..<data.endIndex)
        return (data, first, second)
    }

    func testProtocolNegotiationStartAndBinaryParsing() throws {
        XCTAssertEqual(DirectH264Protocol.negotiatedH264(
            "{\"event_type\":\"media\",\"event\":{\"video\":{\"h264\":{\"profile_level_id\":\"42e01f\"}}}}"), true)
        XCTAssertEqual(DirectH264Protocol.negotiatedH264(
            "{\"event_type\":\"media\",\"event\":{\"video\":{\"h264\":{}}}}"), true)
        XCTAssertEqual(DirectH264Protocol.negotiatedH264(
            "{\"event_type\":\"media\",\"event\":{\"video\":{\"h264\":null}}}"), false)
        XCTAssertEqual(DirectH264Protocol.negotiatedH264(
            "{\"event_type\":\"media\",\"event\":{\"video\":{\"vp8\":{}}}}"), false)
        XCTAssertNil(DirectH264Protocol.negotiatedH264("{\"event_type\":\"mouse_move\",\"event\":{}}"))
        XCTAssertNil(DirectH264Protocol.negotiatedH264("not-json"))

        let start = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(DirectH264Protocol.startMessage().utf8)) as? [String: Any])
        XCTAssertEqual(start["event_type"] as? String, "start")
        let event = try XCTUnwrap(start["event"] as? [String: Any])
        XCTAssertEqual(event["type"] as? String, "video")
        XCTAssertEqual(event["format"] as? String, "h264")

        XCTAssertEqual(DirectH264Protocol.heartbeat, Data([0x00]))
        XCTAssertEqual(DirectH264Protocol.pong, Data([0xFF]))
        XCTAssertEqual(DirectH264Protocol.parseBinary(Data([0xFF])), .pong)
        XCTAssertNil(DirectH264Protocol.parseBinary(Data()))
        XCTAssertNil(DirectH264Protocol.parseBinary(Data([0x00])))
        XCTAssertNil(DirectH264Protocol.parseBinary(Data([0x01, 0x01])))
        XCTAssertNil(DirectH264Protocol.parseBinary(Data([0x02, 0x01, 0x00, 0x00, 0x00, 0x01, 0x65])))
        let packet = Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x01, 0x41, 0x9a])
        XCTAssertEqual(DirectH264Protocol.parseBinary(packet),
                       .video(keyframe: false, payload: Data([0x00, 0x00, 0x00, 0x01, 0x41, 0x9a])))
        let key = Data([0x01, 0x07, 0x00, 0x00, 0x01, 0x65, 0x88])
        XCTAssertEqual(DirectH264Protocol.parseBinary(key),
                       .video(keyframe: true, payload: Data([0x00, 0x00, 0x01, 0x65, 0x88])))
        let oversized = Data(repeating: 0x01, count: DirectH264Protocol.maxMessageBytes + 1)
        XCTAssertNil(DirectH264Protocol.parseBinary(oversized))
    }

    func testHeartbeatMissedResetAndTimeoutBoundary() {
        var tracker = DirectHeartbeatTracker()
        for _ in 0..<4 {
            tracker.sent()
            XCTAssertFalse(tracker.timedOut)
        }
        tracker.pong()
        XCTAssertEqual(tracker.missed, 0)
        for _ in 0..<4 {
            tracker.sent()
            XCTAssertFalse(tracker.timedOut)
        }
        tracker.sent()
        XCTAssertTrue(tracker.timedOut)
        tracker.pong()
        XCTAssertFalse(tracker.timedOut)
    }

    func testAnnexBParserHandlesThreeAndFourByteStartCodesAndSyntheticFrames() throws {
        let synthetic = try syntheticStream()
        let first = try XCTUnwrap(DirectH264Parser.parse(synthetic.first))
        XCTAssertTrue(first.hasIDR)
        XCTAssertEqual(first.sps?.first, 0x67)
        XCTAssertEqual(first.pps?.first, 0x68)
        let idrLength = UInt32(first.avcc.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        XCTAssertEqual(idrLength, 29)
        XCTAssertEqual(first.avcc.count, 33)
        XCTAssertEqual(first.avcc[first.avcc.startIndex + 4], 0x65)
        XCTAssertEqual(first.sps?.count, 23)
        XCTAssertEqual(first.pps?.count, 5)
        let second = try XCTUnwrap(DirectH264Parser.parse(synthetic.second))
        XCTAssertEqual(synthetic.second.count, 15)
        XCTAssertFalse(second.hasIDR)
        XCTAssertNil(second.sps)
        XCTAssertNil(second.pps)
        let sliceLength = UInt32(second.avcc.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        XCTAssertEqual(sliceLength, 6)
        XCTAssertEqual(second.avcc.count, 10)
        XCTAssertEqual(second.avcc[second.avcc.startIndex + 4], 0x41)

        let mixed = Data([0x00, 0x00, 0x01, 0x09, 0x10,
                          0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xC0,
                          0x00, 0x00, 0x00, 0x01, 0x68, 0xCB,
                          0x00, 0x00, 0x01, 0x65, 0x88])
        let unit = try XCTUnwrap(DirectH264Parser.parse(mixed))
        XCTAssertTrue(unit.hasIDR)
        XCTAssertEqual(unit.sps, Data([0x67, 0x42, 0xC0]))
        XCTAssertEqual(unit.pps, Data([0x68, 0xCB]))
        XCTAssertEqual(Array(unit.avcc), [0, 0, 0, 2, 0x65, 0x88])
        let withTrailingZeros = try XCTUnwrap(DirectH264Parser.parse(mixed + Data([0x00, 0x00])))
        XCTAssertEqual(Array(withTrailingZeros.avcc), [0, 0, 0, 2, 0x65, 0x88])

        let parameterOnly = try XCTUnwrap(DirectH264Parser.parse(
            Data([0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xC0, 0x00, 0x00, 0x00, 0x01, 0x68, 0xCB])))
        XCTAssertFalse(parameterOnly.hasIDR)
        XCTAssertTrue(parameterOnly.avcc.isEmpty)
        XCTAssertNil(DirectH264Parser.parse(Data()))
        XCTAssertNil(DirectH264Parser.parse(Data([0x12, 0x34, 0x00, 0x00, 0x01, 0x65])))
        XCTAssertNil(DirectH264Parser.parse(Data([0x00, 0x00, 0x01, 0x65, 0x88, 0x00, 0x00, 0x00, 0x01])))
        XCTAssertNil(DirectH264Parser.parse(Data([0x00, 0x00, 0x01])))
        XCTAssertNil(DirectH264Parser.parse(Data([0x00, 0x00, 0x01, 0x09, 0x10])))
        var manyNALs = Data([0x00, 0x00, 0x01, 0x67, 0x42, 0xC0,
                             0x00, 0x00, 0x01, 0x68, 0xCB])
        for _ in 0..<(DirectH264Parser.maxNALUnits - 1) {
            manyNALs.append(contentsOf: [0x00, 0x00, 0x01, 0x09, 0x30])
        }
        XCTAssertNil(DirectH264Parser.parse(manyNALs))
    }

    func testRealVideoToolboxDecodesSyntheticTwoFrameStreamAndSnapshot() async throws {
        let synthetic = try syntheticStream()
        let decoder = NativeDirectDecoder()
        var sizes: [CGSize] = []
        var decodedCount = 0
        var failures: [NativeSessionError] = []
        decoder.onFirstFrame = { sizes.append($0) }
        decoder.onDecodedFrame = { _ in decodedCount += 1 }
        decoder.onFailure = { failures.append($0) }
        decoder.feed(synthetic.first, keyframe: true)
        let first = await waitUntil(5) { decodedCount >= 1 || !failures.isEmpty }
        XCTAssertTrue(first, "decoder did not produce a first frame")
        XCTAssertTrue(failures.isEmpty, "unexpected failure \(failures)")
        XCTAssertEqual(sizes.first, CGSize(width: 64, height: 48))
        decoder.feed(synthetic.second, keyframe: false)
        let second = await waitUntil(5) { decodedCount >= 2 || !failures.isEmpty }
        XCTAssertTrue(second, "decoder did not produce the second frame")
        XCTAssertTrue(failures.isEmpty, "unexpected failure \(failures)")
        XCTAssertEqual(sizes.last, CGSize(width: 64, height: 48))
        XCTAssertEqual(decodedCount, 2)

        var snapshot: UIImage?
        decoder.snapshot(.loupe(CGPoint(x: 0.5, y: 0.5))) { snapshot = $0 }
        let captured = await waitUntil(5) { snapshot != nil }
        XCTAssertTrue(captured)
        XCTAssertNotNil(snapshot)
        if let snapshot { XCTAssertGreaterThan(snapshot.size.width, 0) }
        var full: UIImage?
        decoder.snapshot(.desktop(.right)) { full = $0 }
        let fullReady = await waitUntil(5) { full != nil }
        XCTAssertTrue(fullReady)
        XCTAssertEqual(full?.size, CGSize(width: 48, height: 64))
        decoder.close()
    }

    func testDecoderAwaitsInitialIDRAndRecoversAfterQueueDrop() async throws {
        let synthetic = try syntheticStream()
        let waiting = NativeDirectDecoder()
        var waitingCount = 0
        var waitingFailures: [NativeSessionError] = []
        waiting.onDecodedFrame = { _ in waitingCount += 1 }
        waiting.onFailure = { waitingFailures.append($0) }
        waiting.feed(synthetic.second, keyframe: false)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(waitingCount, 0)
        XCTAssertTrue(waitingFailures.isEmpty)
        waiting.feed(synthetic.first, keyframe: true)
        let recovered = await waitUntil(5) { waitingCount >= 1 || !waitingFailures.isEmpty }
        XCTAssertTrue(recovered)
        XCTAssertTrue(waitingFailures.isEmpty)
        waiting.close()

        let bounded = NativeDirectDecoder()
        var decoded = 0
        var failures: [NativeSessionError] = []
        bounded.onDecodedFrame = { _ in decoded += 1 }
        bounded.onFailure = { failures.append($0) }
        bounded.feed(synthetic.first, keyframe: true)
        let started = await waitUntil(5) { decoded >= 1 || !failures.isEmpty }
        XCTAssertTrue(started)
        for _ in 0..<(NativeDirectDecoder.maxQueuedFrames + 8) {
            bounded.feed(synthetic.second, keyframe: false)
        }
        bounded.feed(synthetic.second, keyframe: false)
        try await Task.sleep(nanoseconds: 250_000_000)
        let beforeKeyframe = decoded
        XCTAssertTrue(failures.isEmpty)
        bounded.feed(synthetic.first, keyframe: true)
        let recoveredAfterDrop = await waitUntil(5) { decoded > beforeKeyframe || !failures.isEmpty }
        XCTAssertTrue(recoveredAfterDrop)
        XCTAssertTrue(failures.isEmpty)
        bounded.close()
        bounded.feed(synthetic.first, keyframe: true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(failures.isEmpty)
    }

    func testParserDetectsParameterSetChangesAndDecoderClosesCleanly() async throws {
        let synthetic = try syntheticStream()
        var changed = synthetic.first
        let spsIndex = try XCTUnwrap(changed.range(of: Data([0x67, 0x42, 0xC0]))?.lowerBound)
        changed[spsIndex + 1] = 0x4D
        changed[spsIndex + 2] = 0x40
        let unit = try XCTUnwrap(DirectH264Parser.parse(changed))
        XCTAssertEqual(unit.sps?[1], 0x4D)
        XCTAssertEqual(unit.sps?[2], 0x40)
        XCTAssertTrue(unit.hasIDR)
        let decoder = NativeDirectDecoder()
        var failures: [NativeSessionError] = []
        var decoded = 0
        decoder.onDecodedFrame = { _ in decoded += 1 }
        decoder.onFailure = { failures.append($0) }
        decoder.feed(synthetic.first, keyframe: true)
        let first = await waitUntil(5) { decoded >= 1 || !failures.isEmpty }
        XCTAssertTrue(first)
        XCTAssertTrue(failures.isEmpty)
        decoder.close()
        let closed = NativeDirectDecoder()
        var decodedAfterClose = 0
        closed.onDecodedFrame = { _ in decodedAfterClose += 1 }
        closed.close()
        closed.feed(synthetic.first, keyframe: true)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(decodedAfterClose, 0)
    }
}
