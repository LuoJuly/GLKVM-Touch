import AVFoundation
import UIKit
import XCTest
@testable import GLKVMTouch

@MainActor
final class RemoteVideoToolsTests: XCTestCase {
    private func frame(width: Int = 320) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, width, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixel, [])
        if let base = CVPixelBufferGetBaseAddress(pixel) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(pixel) * CVPixelBufferGetHeight(pixel))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        return try XCTUnwrap(NativeVideoDisplay.makeSampleBuffer(pixelBuffer: pixel, presentationTimeStamp: .zero))
    }

    private func finish(_ recorder: RemoteVideoRecorder) async -> RemoteRecordingFile? {
        await withCheckedContinuation { continuation in
            recorder.finish(at: 11) { continuation.resume(returning: $0) }
        }
    }

    func testDetachedVideoNeverStartsRecordingOrPiP() {
        let tools = RemoteVideoTools()
        let view = DirectVideoView(frame: .zero)
        let presenter = UIViewController()
        tools.bind(view: view, media: SessionMedia())
        tools.toggleRecording(from: presenter)
        tools.togglePictureInPicture()
        XCTAssertNil(view.recordingFrame)
        XCTAssertNil(presenter.presentedViewController)
        XCTAssertFalse(tools.isRecording)
        XCTAssertFalse(tools.isPictureInPictureActive)
        tools.enteringBackground()
        tools.disconnect()
        tools.close()
        XCTAssertFalse(tools.hasPendingRecording)
    }

    func testEmptyAndCancelledRecordingsHaveNoShareableFile() async throws {
        let empty = RemoteVideoRecorder { _ in XCTFail("No frames should not cause an interruption") }
        let emptyFile = await finish(empty)
        XCTAssertNil(emptyFile)
        let cancelled = RemoteVideoRecorder { _ in XCTFail("Cancelled frame must not reach the encoder") }
        cancelled.cancel()
        cancelled.append(try frame(), at: 10)
        let cancelledFile = await finish(cancelled)
        XCTAssertNil(cancelledFile)
    }

    func testTemporaryDirectoryRemovedOnRelease() throws {
        var file: RemoteRecordingFile? = try RemoteRecordingFile()
        let url = try XCTUnwrap(file?.url)
        try Data([1]).write(to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        file = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    func testResolutionChangePreservesFirstSilentVideo() async throws {
        var interruptions: [String] = []
        let recorder = RemoteVideoRecorder { interruptions.append($0) }
        recorder.append(try frame(), at: 10)
        recorder.append(try frame(width: 640), at: 10.2)
        let output = await finish(recorder)
        let file = try XCTUnwrap(output)
        defer { withExtendedLifetime(file) {} }
        XCTAssertEqual(interruptions.count, 1)
        XCTAssertTrue(interruptions.first?.contains("分辨率") == true)
        let asset = AVURLAsset(url: file.url)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertTrue(audio.isEmpty)
        let track = try XCTUnwrap(video.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 240))
    }
}
