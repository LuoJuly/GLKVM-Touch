import AVFoundation
import AVKit
import UIKit

/// One instance per native session. All view and session callbacks run on the main queue.
final class RemoteVideoTools: NSObject {
    var onNotice: ((String) -> Void)?
    var onChange: (() -> Void)?
    var onPictureInPictureStoppedInBackground: (() -> Void)?

    private weak var source: DirectVideoView?
    private var media = SessionMedia()
    private var closed = false
    private var pip: AVPictureInPictureController?
    private weak var pipScene: UIWindowScene?
    private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var recorder: RemoteVideoRecorder?
    private weak var presenter: UIViewController?
    private weak var confirmation: UIAlertController?
    private var pending: RemoteRecordingFile?
    private var finalizationTask: UIBackgroundTaskIdentifier = .invalid

    var supportsPictureInPicture: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    var isPictureInPictureActive: Bool { pip != nil }
    var isRecording: Bool { recorder != nil }
    private(set) var isFinishing = false
    var hasPendingRecording: Bool { pending != nil }

    override init() {
        super.init()
        RemoteRecordingFile.cleanUpInterruptedRecordings()
    }

    func bind(view: DirectVideoView?, media: SessionMedia) {
        guard !closed else { return }
        if source !== view { disconnect() }
        self.media = media
        source = view
    }

    func enteringBackground() {
        confirmation?.dismiss(animated: false)
        confirmation = nil
        stopRecording()
        // Stop receiving frames first. Give the encoder time to write the MP4 index before suspension.
        if isFinishing, !closed, finalizationTask == .invalid,
           presenter?.viewIfLoaded?.window?.windowScene?.activationState == .background {
            finalizationTask = UIApplication.shared.beginBackgroundTask(withName: "Finish GLKVM recording") { [weak self] in
                self?.endFinalizationTask()
            }
        }
    }

    private func endFinalizationTask() {
        guard finalizationTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(finalizationTask)
        finalizationTask = .invalid
    }

    func disconnect() {
        enteringBackground()
        source = nil
        endPictureInPicture(notifyBackground: false)
    }

    func close() {
        closed = true
        onNotice = nil
        onChange = nil
        onPictureInPictureStoppedInBackground = nil
        source?.recordingFrame = nil
        recorder?.cancel()
        recorder = nil
        isFinishing = false
        presenter = nil
        pending = nil
        endFinalizationTask()
        disconnect()
    }

    func toggleRecording(from presenter: UIViewController) {
        guard !closed, !isFinishing else { return }
        if isRecording { stopRecording(); return }
        if pending != nil { showRecordingIfNeeded(from: presenter); return }
        guard let source, source.window?.windowScene?.activationState == .foregroundActive,
              presenter.presentedViewController == nil, confirmation == nil else { return }
        let prompt = UIAlertController(
            title: "开始录制远程画面？",
            message: "将录制完整的远程桌面，包括缩放范围外的内容。不会录制声音或手机上的控件。\n切到后台会停止录制。请在断开前通过分享菜单保存，取消分享会删除临时视频。",
            preferredStyle: .alert)
        prompt.addAction(UIAlertAction(title: "取消", style: .cancel))
        prompt.addAction(UIAlertAction(title: "开始录制", style: .default) { [weak self, weak presenter, weak source, weak prompt] _ in
            guard let self, !self.closed, let presenter, let source, self.source === source,
                  let prompt, self.confirmation === prompt, !self.isRecording, !self.isFinishing,
                  source.window?.windowScene?.activationState == .foregroundActive else { return }
            self.confirmation = nil
            self.presenter = presenter
            let recorder = RemoteVideoRecorder { [weak self] reason in
                guard let self, self.isRecording else { return }
                self.onNotice?(reason)
                self.stopRecording()
            }
            self.recorder = recorder
            source.recordingFrame = { [weak recorder] sample in recorder?.append(sample) }
            self.onChange?()
        })
        confirmation = prompt
        presenter.present(prompt, animated: true)
    }

    private func stopRecording() {
        guard let recorder else { return }
        source?.recordingFrame = nil
        self.recorder = nil
        isFinishing = true
        onChange?()
        recorder.finish { [weak self] movie in
            guard let self, !self.closed else { return }
            self.endFinalizationTask()
            self.isFinishing = false
            self.pending = movie
            self.onChange?()
            guard movie != nil else {
                self.onNotice?("未生成视频，请确认远程画面正常且有足够存储空间")
                return
            }
            if let presenter = self.presenter { self.showRecordingIfNeeded(from: presenter) }
        }
    }

    func showRecordingIfNeeded(from presenter: UIViewController) {
        guard let movie = pending, !closed,
              let view = presenter.viewIfLoaded, view.window?.windowScene?.activationState == .foregroundActive,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed else { return }
        let share = UIActivityViewController(activityItems: [movie.url], applicationActivities: nil)
        if let popover = share.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        share.completionWithItemsHandler = { [weak self, movie] _, _, _, error in
            // The activity owns a reference until completion. Let the user retry a failed export.
            guard error != nil, let self, !self.closed, self.pending == nil, !self.isRecording else { return }
            self.pending = movie
            self.onChange?()
            self.onNotice?("分享失败，可在更多操作中重新保存录屏")
        }
        pending = nil
        self.presenter = nil
        onChange?()
        presenter.present(share, animated: true)
    }

    func togglePictureInPicture() {
        guard !closed else { return }
        if pip != nil { endPictureInPicture(); return }
        guard supportsPictureInPicture, let source, source.window?.windowScene?.activationState == .foregroundActive else {
            onNotice?("当前设备或画面暂不支持画中画")
            return
        }
        guard !media.captures else {
            onNotice?("请先关闭摄像头与麦克风转发，再开启画中画")
            return
        }
        // WebRTC manages its own audio session when remote audio is enabled.
        if !media.sound {
            let audio = AVAudioSession.sharedInstance()
            previousAudio = (audio.category, audio.mode, audio.categoryOptions)
            do {
                try audio.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
                try audio.setActive(true)
            } catch {
                restoreAudio()
                onNotice?("无法启动画中画，请稍后再试")
                return
            }
        }
        let content = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: source.displayLayer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: content)
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.requiresLinearPlayback = true
        controller.delegate = self
        pipScene = source.window?.windowScene
        pip = controller
        onChange?()
        startWhenReady(controller, retries: 20)
    }

    private func startWhenReady(_ controller: AVPictureInPictureController, retries: Int) {
        guard controller === pip else { return }
        guard pipScene?.activationState == .foregroundActive else {
            endPictureInPicture()
            return
        }
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak controller] in
                guard let self, let controller, controller === self.pip, !controller.isPictureInPictureActive else { return }
                self.pictureInPictureFailed()
            }
        } else if retries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak controller] in
                guard let controller else { return }
                self?.startWhenReady(controller, retries: retries - 1)
            }
        } else {
            pictureInPictureFailed()
        }
    }

    private func pictureInPictureFailed() {
        endPictureInPicture()
        onNotice?("当前无法使用画中画，请稍后再试")
    }

    private func restoreAudio() {
        guard let previousAudio else { return }
        self.previousAudio = nil
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(previousAudio.0, mode: previousAudio.1, options: previousAudio.2)
    }

    private func endPictureInPicture(notifyBackground: Bool = true) {
        guard let controller = pip else { return }
        pip = nil
        controller.delegate = nil
        controller.stopPictureInPicture()
        controller.contentSource = nil
        restoreAudio()
        onChange?()
        if notifyBackground, pipScene?.activationState == .background {
            onPictureInPictureStoppedInBackground?()
        }
        pipScene = nil
    }
}

extension RemoteVideoTools: AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        if controller === pip { endPictureInPicture() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                   failedToStartPictureInPictureWithError error: Error) {
        if controller === pip { pictureInPictureFailed() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                   restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping @Sendable (Bool) -> Void) {
        completionHandler(controller === pip && source?.window != nil)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        // The remote desktop is a live stream. Stop viewing rather than leaving a stale frame.
        if !playing, controller === pip { endPictureInPicture() }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                   didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                   completion completionHandler: @escaping @Sendable () -> Void) {
        completionHandler()
    }
}
