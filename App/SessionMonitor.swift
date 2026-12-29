import UIKit

struct SessionSignalHistory {
    static let capacity = 60
    private(set) var samples = [ConnectionRates]()

    mutating func append(_ rates: ConnectionRates) {
        samples.append(rates)
        if samples.count > Self.capacity { samples.removeFirst() }
    }

    static func hud(_ sample: ConnectionRates) -> String {
        let rate: String
        if let kbps = sample.bitrateKbps, kbps.isFinite, kbps >= 1_000 {
            rate = String(format: "%.1f Mbps", locale: Locale(identifier: "en_US_POSIX"), kbps / 1_000)
        } else {
            rate = ConnectionStatusFormatter.bitrate(sample.bitrateKbps)
        }
        return [ConnectionStatusFormatter.latency(sample.rttMilliseconds), rate,
                ConnectionStatusFormatter.fps(sample.fps)].joined(separator: " · ")
    }
}

/// Only live network evidence can change the target. A still desktop or a slow decoder
/// by itself does not imply congestion.
struct SessionBitratePolicy {
    enum Quality: Equatable { case poor, good, neutral }
    let initial: Int
    let minimum: Int
    private(set) var current: Int
    private var expected: NativeVideoStreamerState
    private var bad = 0
    private var good = 0
    private var previousSample: TimeInterval?
    private var lastWrite: TimeInterval?

    init?(_ state: NativeVideoStreamerState) {
        guard state.hasBitrateControl, let value = state.params.h264Bitrate,
              let low = state.limits.bitrateMin, let high = state.limits.bitrateMax,
              low >= 0, value > low, value <= high, value > 1 else { return nil }
        minimum = max(low, value / 4 + (value % 4 == 0 ? 0 : 1))
        initial = value
        current = value
        expected = state
    }

    static func quality(_ rates: ConnectionRates) -> Quality {
        let loss = rates.packetLossPercent
        let rtt = rates.rttMilliseconds
        if let loss, !loss.isFinite || !(0...100).contains(loss) { return .neutral }
        if let rtt, !rtt.isFinite || rtt < 0 { return .neutral }
        if (loss ?? 0) >= 3 || (rtt ?? 0) >= 200 { return .poor }
        if let rtt, rtt <= 100, (loss ?? 0) <= 1 { return .good }
        return .neutral
    }

    mutating func target(for rates: ConnectionRates, at now: TimeInterval) -> Int? {
        if let previousSample, now <= previousSample || now - previousSample > 2.5 {
            bad = 0
            good = 0
        }
        previousSample = now
        guard now.isFinite, let kbps = rates.bitrateKbps, kbps.isFinite, kbps > 0 else {
            bad = 0
            good = 0
            return nil
        }
        let quality = Self.quality(rates)
        bad = quality == .poor ? min(3, bad + 1) : 0
        good = quality == .good ? min(10, good + 1) : 0
        if let lastWrite, now - lastWrite < 15 { return nil }
        if bad == 3, current > minimum { return max(minimum, current - max(1, current / 4)) }
        if good == 10, current < initial { return current + min(initial - current, max(1, initial / 8)) }
        return nil
    }

    // Revalidate the complete stream settings against the last confirmed state. Build a
    // one-field request even if other controls become available in a firmware update.
    func update(for target: Int, afterReading state: NativeVideoStreamerState)
        -> (query: [URLQueryItem], draft: NativeVideoSettingsDraft)? {
        guard state == expected, target != current, (minimum...initial).contains(target) else { return nil }
        var draft = NativeVideoSettingsDraft.from(state)
        draft.h264Bitrate = target
        return ([URLQueryItem(name: "h264_bitrate", value: String(target))], draft)
    }

    mutating func confirm(_ target: Int, readback: NativeVideoStreamerState, at now: TimeInterval) -> Bool {
        guard update(for: target, afterReading: expected) != nil,
              readback.features == expected.features, readback.limits == expected.limits,
              readback.params.h264Bitrate == target,
              readback.params.resolution == expected.params.resolution,
              readback.params.desiredFPS == expected.params.desiredFPS,
              readback.params.zeroDelay == expected.params.zeroDelay,
              readback.params.vencMode == expected.params.vencMode else { return false }
        current = target
        expected = readback
        lastWrite = now
        bad = 0
        good = 0
        return true
    }
}

@MainActor
final class SessionMonitor {
    var onUpdate: ((String?) -> Void)?
    var onNotice: ((String) -> Void)?
    var onMetrics: (() -> Void)?
    private weak var site: Console?
    private weak var session: NativeWebRTCSession?
    private var timer: Timer?
    private var statsID: UUID?
    private var lastStatsRequest: TimeInterval = 0
    private var tracker = ConnectionRateTracker()
    private(set) var history = SessionSignalHistory()
    private(set) var rates = ConnectionRates()
    private(set) var codec: String?
    private(set) var transport: NativeActiveTransport?
    private(set) var binding = UUID()
    private(set) var hudEnabled = false
    private var lastHUD: String?
    private var policy: SessionBitratePolicy?
    private var latestTarget: Int?
    private var adaptationID = UUID()
    private var work: Task<Void, Never>?
    private weak var confirmation: UIAlertController?
    private(set) var note: String?

    var input: NativeInputTransport { site?.inputTransport ?? .unavailable }
    var adapting: Bool { policy != nil }
    var checking: Bool { !adapting && work != nil }
    private var mismatchedCodec: Bool {
        guard transport == .webRTC, let codec else { return false }
        return codec != "H.264"
    }
    var running: Bool {
        guard timer != nil, let session, let site else { return false }
        return site.ready && !site.loading && site.deviceSession === session &&
            session.activeNativeTransport == transport
    }

    func isBound(to site: Console) -> Bool { self.site === site && running }

    deinit {
        timer?.invalidate()
        work?.cancel()
    }

    func bind(_ site: Console) {
        guard UIApplication.shared.applicationState == .active else { suspend(); return }
        guard site.ready, !site.loading, let session = site.deviceSession,
              let transport = session.activeNativeTransport else { stop(); return }
        if self.site !== site || self.session !== session || self.transport != transport {
            stop()
            self.site = site
            self.session = session
            self.transport = transport
        }
        guard timer == nil else { return }
        if !history.samples.isEmpty { history.append(ConnectionRates()) }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.sample() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        sample()
    }

    func suspend() {
        guard timer != nil || policy != nil || work != nil || confirmation != nil else { return }
        timer?.invalidate()
        timer = nil
        statsID = nil
        tracker.reset()
        rates = ConnectionRates()
        codec = nil
        pauseAdaptation()
        publish()
    }

    func stop() {
        suspend()
        site = nil
        session = nil
        transport = nil
        hudEnabled = false
        history = SessionSignalHistory()
        note = nil
        binding = UUID()
        onMetrics = nil
    }

    func setHUD(_ enabled: Bool) {
        hudEnabled = enabled && running
        publish()
    }

    private func publish() {
        let value = hudEnabled && running ? SessionSignalHistory.hud(rates) : nil
        if lastHUD != value {
            lastHUD = value
            onUpdate?(value)
        }
        onMetrics?()
    }

    private func sample() {
        guard timer != nil else { return }
        guard running, let session else { suspend(); return }
        let now = ProcessInfo.processInfo.systemUptime
        switch transport {
        case .directH264:
            let snapshot = session.directMetrics(at: now)
            record(snapshot.map {
                ConnectionCounterSample(timestamp: now, bytes: Double($0.payloadBytes),
                                        frames: Double($0.decodedFrames), rttMilliseconds: $0.rttMilliseconds,
                                        codec: "Direct H.264")
            })
        case .webRTC:
            guard statsID == nil || now - lastStatsRequest > 4 else { record(nil); return }
            let id = UUID()
            statsID = id
            lastStatsRequest = now
            session.webRTCStatistics { [weak self] sample in
                guard let self, self.statsID == id else { return }
                self.statsID = nil
                guard self.running else { self.suspend(); return }
                self.record(sample.map {
                    ConnectionCounterSample(timestamp: ProcessInfo.processInfo.systemUptime,
                                            bytes: $0.bytesReceived, frames: $0.framesDecoded,
                                            packetsReceived: $0.packetsReceived, packetsLost: $0.packetsLost,
                                            rttMilliseconds: $0.roundTripTimeSeconds.map { $0 * 1000 },
                                            codec: $0.codec)
                })
            }
        case nil: break
        }
    }

    private func record(_ sample: ConnectionCounterSample?) {
        if let sample {
            rates = tracker.update(sample)
        } else {
            tracker.reset()
            rates = ConnectionRates()
        }
        codec = sample?.codec
        history.append(rates)
        if adapting && mismatchedCodec { fail("视频编码已变化，已停止自动码率。") }
        latestTarget = policy?.target(for: rates, at: ProcessInfo.processInfo.systemUptime)
        if work == nil, let target = latestTarget {
            adjust(to: target)
        }
        publish()
    }

    func pauseAdaptation() {
        adaptationID = UUID()
        work?.cancel()
        work = nil
        confirmation?.dismiss(animated: false)
        confirmation = nil
        note = adapting ? "已停止自动调节，设备保留最后一次设置。" : nil
        policy = nil
        latestTarget = nil
        onMetrics?()
    }

    private func fail(_ message: String) {
        pauseAdaptation()
        note = message
        onMetrics?()
        onNotice?(message)
    }

    private func canContinue(_ id: UUID, client: NativeKVMDClient) -> Bool {
        guard adaptationID == id, !Task.isCancelled else { return false }
        guard running, UIApplication.shared.applicationState == .active,
              session?.settingsClient() === client else {
            pauseAdaptation()
            return false
        }
        return true
    }

    func requestAdaptation(from presenter: UIViewController) {
        guard running, !adapting, work == nil, confirmation == nil else { return }
        guard !mismatchedCodec, let client = session?.settingsClient() else {
            fail("当前通道不支持调节 H.264 码率。")
            return
        }
        note = "正在读取设备的码率范围…"
        let id = UUID()
        adaptationID = id
        work = Task { [weak self, weak presenter] in
            guard self?.canContinue(id, client: client) == true else { return }
            let result = await client.loadStreamerSettings()
            guard let self, self.canContinue(id, client: client) else { return }
            self.work = nil
            guard let presenter, presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil,
                  !presenter.isBeingDismissed, presenter.navigationController?.isBeingDismissed != true else {
                self.pauseAdaptation()
                return
            }
            guard case let .success(state) = result, let candidate = SessionBitratePolicy(state) else {
                self.fail("无法读取可调的 H.264 码率，未开启自动调节。")
                return
            }
            let prompt = UIAlertController(
                title: "开启自动码率？",
                message: "这会修改设备的 H.264 码率，可能影响其他观看者。当前为 \(candidate.initial) kbps，将在 \(candidate.minimum)–\(candidate.initial) kbps 内调节。\n\n仅在本次会话生效。关闭、打开视频设置、进入后台或断开后，设备保留最后一次设置。",
                preferredStyle: .alert)
            prompt.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                guard let self, self.adaptationID == id else { return }
                self.confirmation = nil
                self.pauseAdaptation()
            })
            prompt.addAction(UIAlertAction(title: "开启", style: .default) { [weak self] _ in
                guard let self, self.canContinue(id, client: client) else { return }
                self.confirmation = nil
                guard !self.mismatchedCodec else { self.fail("当前通道不支持调节 H.264 码率。"); return }
                self.policy = candidate
                self.note = "设备目标 \(candidate.current) kbps · 调节范围 \(candidate.minimum)–\(candidate.initial) kbps"
                self.onMetrics?()
            })
            self.confirmation = prompt
            presenter.present(prompt, animated: true)
        }
        onMetrics?()
    }

    private func adjust(to target: Int) {
        guard let client = session?.settingsClient(), var policy else {
            fail("设备连接已变化，已停止自动码率。")
            return
        }
        let id = adaptationID
        work = Task { [weak self] in
            guard self?.canContinue(id, client: client) == true else { return }
            let read = await client.loadStreamerSettings()
            guard let self, self.canContinue(id, client: client) else { return }
            guard case let .success(state) = read else { self.fail("读取设备失败，已停止自动码率。"); return }
            guard let change = policy.update(for: target, afterReading: state) else {
                self.fail("视频设置已被更改，已停止自动码率。")
                return
            }
            guard self.latestTarget == target else { self.work = nil; return }
            let result = await client.applyStreamerSettings(query: change.query, draft: change.draft)
            guard self.canContinue(id, client: client) else { return }
            guard case let .success(updated) = result,
                  policy.confirm(target, readback: updated, at: ProcessInfo.processInfo.systemUptime) else {
                self.fail("未能确认设备码率，已停止自动调节，请检查视频设置。")
                return
            }
            self.work = nil
            self.latestTarget = nil
            self.policy = policy
            self.note = "设备目标 \(target) kbps · 调节范围 \(policy.minimum)–\(policy.initial) kbps"
            self.onMetrics?()
        }
    }
}
