import AVFoundation
import WebRTC

struct SessionMedia: Equatable {
    var sound = false
    var microphone = false
    var camera = false
    var backgroundAudio = false
    var needsRTC: Bool { sound || camera }
    var captures: Bool { microphone || camera }

    mutating func stopCapture() {
        microphone = false
        camera = false
    }

    static func supports(_ kind: String, sending: Bool, sdp: String) -> Bool {
        let sections = sdp.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\nm=")
        return sections.dropFirst().contains {
            let lines = $0.components(separatedBy: "\n")
            guard let first = lines.first, first.hasPrefix(kind + " "),
                  !first.hasPrefix(kind + " 0 "), !lines.contains("a=inactive") else { return false }
            return !lines.contains(sending ? "a=recvonly" : "a=sendonly")
        }
    }

    // Only report codecs accepted in the answer, never infer active repair from the offer.
    static func fecDescription(_ sdp: String) -> String {
        let video = sdp.lowercased().replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\nm=").filter { $0.hasPrefix("video ") && !$0.hasPrefix("video 0 ") }
            .joined(separator: "\n")
        if video.contains(" flexfec-03/") { return "已协商 FlexFEC" }
        if video.contains(" red/") && video.contains(" ulpfec/") { return "已协商 RED + ULPFEC" }
        return "对端未协商视频 FEC"
    }
}

// Owned by a single peer. No local capture is created until permission and a matching offer exist.
final class LocalMedia {
    private var capturer: RTCCameraVideoCapturer?
    private var soundTrack: RTCAudioTrack?
    private var cameraTrack: RTCVideoTrack?
    private(set) var error: String?

    func attach(options: SessionMedia, offer: String, factory: RTCPeerConnectionFactory,
                peer: RTCPeerConnection) -> Bool {
        if options.sound && !SessionMedia.supports("audio", sending: true, sdp: offer) { return false }
        if options.microphone && soundTrack == nil {
            guard AVAudioSession.sharedInstance().recordPermission == .granted,
                  SessionMedia.supports("audio", sending: false, sdp: offer) else { return false }
            let track = factory.audioTrack(withTrackId: "touch-mic")
            guard peer.add(track, streamIds: ["touch"]) != nil else { return false }
            soundTrack = track
        }
        if options.camera && cameraTrack == nil {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                  SessionMedia.supports("video", sending: false, sdp: offer),
                  let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front }),
                  let format = RTCCameraVideoCapturer.supportedFormats(for: device)
                    .filter({ $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 24 && $0.maxFrameRate >= 24 } })
                    .min(by: { abs(CMVideoFormatDescriptionGetDimensions($0.formatDescription).width - 640) <
                               abs(CMVideoFormatDescriptionGetDimensions($1.formatDescription).width - 640) })
            else { return false }
            let source = factory.videoSource()
            let capture = RTCCameraVideoCapturer(delegate: source)
            let video = factory.videoTrack(with: source, trackId: "touch-camera")
            guard peer.add(video, streamIds: ["touch"]) != nil else { return false }
            capturer = capture
            cameraTrack = video
            capture.startCapture(with: device, format: format, fps: 24) { [weak self] error in
                if error != nil {
                    DispatchQueue.main.async { self?.error = "摄像头启动失败" }
                }
            }
        }
        return true
    }

    func stop() {
        soundTrack?.isEnabled = false
        cameraTrack?.isEnabled = false
        capturer?.stopCapture()
        cameraTrack = nil
        soundTrack = nil
        capturer = nil
    }
    deinit { stop() }
}
