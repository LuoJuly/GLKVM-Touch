import AVFoundation

/// A private, short-lived file. The share sheet holds it only while the user chooses a destination.
final class RemoteRecordingFile {
    private static let root: URL = {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("GLKVMTouch-Recordings", isDirectory: true)
        // Called once per process. No recording in the current process can exist yet.
        if let leftovers = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for item in leftovers where UUID(uuidString: item.lastPathComponent) != nil {
                try? manager.removeItem(at: item)
            }
        }
        return directory
    }()

    private let directory: URL
    let url: URL

    static func cleanUpInterruptedRecordings() {
        DispatchQueue.global(qos: .utility).async { _ = Self.root }
    }

    init() throws {
        let directory = Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.directory = directory
        url = directory.appendingPathComponent("GLKVM-\(Int(Date().timeIntervalSince1970)).mp4")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

/// The display callback must never wait for the encoder or retain an unbounded queue of desktop frames.
final class RemoteVideoRecorder {
    private let queue = DispatchQueue(label: "GLKVMTouch.remoteRecording", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 2)
    private let onInterruption: (String) -> Void
    private var output: RemoteRecordingFile?
    private var writer: AVAssetWriter?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var width = 0
    private var height = 0
    private var startTime: TimeInterval = 0
    private var lastTick: Int64 = -1
    private var interrupted = false
    private var ended = false

    init(onInterruption: @escaping (String) -> Void) {
        self.onInterruption = onInterruption
    }

    func append(_ sample: CMSampleBuffer, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let image = CMSampleBufferGetImageBuffer(sample),
              slots.wait(timeout: .now()) == .success else { return }
        queue.async { [self] in
            defer { slots.signal() }
            guard !ended, !interrupted else { return }
            let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
            if writer == nil {
                do { try start(width: w, height: h, time: time) }
                catch { interrupt("无法开始录屏，请检查存储空间和画面分辨率"); return }
            }
            guard w == width, h == height else {
                interrupt("画面分辨率已变化，录屏已停止")
                return
            }
            // Use the local monotonic clock. Source timestamps may restart or be invalid.
            let tick = Int64((time - startTime) * 30)
            guard tick > lastTick, let adaptor else { return }
            guard writer?.status == .writing else { interrupt("录屏写入失败"); return }
            guard adaptor.assetWriterInput.isReadyForMoreMediaData else { return }
            if adaptor.append(image, withPresentationTime: CMTime(value: tick, timescale: 30)) {
                lastTick = tick
            } else {
                interrupt("录屏写入中断，请检查存储空间")
            }
        }
    }

    private func start(width: Int, height: Int, time: TimeInterval) throws {
        let file = try RemoteRecordingFile()
        let writer = try AVAssetWriter(outputURL: file.url, fileType: .mp4)
        guard width > 0, height > 0, width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(12_000_000, max(1_500_000, width * height * 3)),
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any]
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        self.output = file
        self.writer = writer
        self.adaptor = adaptor
        self.width = width
        self.height = height
        self.startTime = time
    }

    private func interrupt(_ reason: String) {
        interrupted = true
        DispatchQueue.main.async { [onInterruption] in onInterruption(reason) }
    }

    func finish(at time: TimeInterval = ProcessInfo.processInfo.systemUptime,
                completion: @escaping (RemoteRecordingFile?) -> Void) {
        queue.async { [self] in
            guard !ended, let writer, let output, lastTick >= 0, writer.status == .writing else {
                cancelOnQueue()
                DispatchQueue.main.async { completion(nil) }
                return
            }
            ended = true
            let end = max(lastTick + 1, Int64((time - startTime) * 30))
            writer.endSession(atSourceTime: CMTime(value: end, timescale: 30))
            adaptor?.assetWriterInput.markAsFinished()
            self.output = nil
            writer.finishWriting {
                let result = writer.status == .completed ? output : nil
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    func cancel() { queue.async { [self] in cancelOnQueue() } }

    private func cancelOnQueue() {
        guard !ended else { return }
        ended = true
        if writer?.status == .writing { writer?.cancelWriting() }
        output = nil
    }
}
