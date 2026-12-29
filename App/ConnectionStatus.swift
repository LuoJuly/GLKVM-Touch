import CoreFoundation
import UIKit

enum ConnectionStatusRow: String, CaseIterable, Hashable {
    case hdmi, mouse, keyboard, audio, videoFormat, edid
    case session, picture, resolution, input
    case bitrate, fps, packetLoss, latency, transport

    var title: String {
        switch self {
        case .hdmi: return "HDMI"
        case .mouse: return "鼠标"
        case .keyboard: return "键盘"
        case .audio: return "音频"
        case .videoFormat: return "视频格式"
        case .edid: return "EDID"
        case .session: return "会话类型"
        case .picture: return "画面状态"
        case .resolution: return "画面分辨率"
        case .input: return "输入通道"
        case .bitrate: return "码率"
        case .fps: return "帧率"
        case .packetLoss: return "丢包率"
        case .latency: return "网络延迟"
        case .transport: return "传输方式"
        }
    }

    var iconName: String? {
        switch self {
        case .hdmi: return "display"
        case .mouse: return "computermouse"
        case .keyboard: return "keyboard"
        case .audio: return "speaker.wave.2"
        default: return nil
        }
    }
}

enum ConnectionStatusFormatter {
    static let unavailable = "—"
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func hdmi(_ connected: Bool?) -> String { presence(connected, yes: "已连接", no: "未连接") }
    static func mouse(_ online: Bool?) -> String { presence(online, yes: "在线", no: "离线") }
    static func keyboard(_ online: Bool?) -> String { presence(online, yes: "在线", no: "离线") }
    static func audio(_ enabled: Bool?) -> String { presence(enabled, yes: "已启用", no: "未启用") }

    private static func presence(_ value: Bool?, yes: String, no: String) -> String {
        guard let value else { return unavailable }
        return value ? yes : no
    }

    static func text(_ value: String?) -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return unavailable
        }
        return trimmed
    }

    static func bitrate(_ kbps: Double?) -> String {
        guard let kbps, kbps.isFinite, kbps >= 0 else { return unavailable }
        return String(format: "%.0f kbps", locale: posix, kbps)
    }

    static func fps(_ fps: Double?) -> String {
        guard let fps, fps.isFinite, fps >= 0 else { return unavailable }
        return String(format: "%.0f fps", locale: posix, fps)
    }

    static func packetLoss(_ percent: Double?) -> String {
        guard let percent, percent.isFinite, percent >= 0, percent <= 100 else { return unavailable }
        return String(format: "%.1f%%", locale: posix, percent)
    }

    static func latency(_ milliseconds: Double?) -> String {
        guard let milliseconds, milliseconds.isFinite, milliseconds >= 0 else { return unavailable }
        return String(format: "%.0f ms", locale: posix, milliseconds)
    }

    static func resolution(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let parts = trimmed.split(whereSeparator: { $0 == "×" || $0 == "x" || $0 == "X" })
        if parts.count == 2 {
            let width = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let height = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !width.isEmpty, !height.isEmpty { return "\(width) × \(height)" }
        }
        return trimmed
    }

    static func sourceResolution(_ size: CGSize?) -> String? {
        guard let size, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return String(format: "%.0f × %.0f", locale: posix, size.width, size.height)
    }

    static func videoFormat(transport: NativeActiveTransport?, codec: String?) -> String {
        switch transport {
        case .directH264: return "Direct H.264"
        case .webRTC: return text(codec)
        case .none: return unavailable
        }
    }

    static func transportName(_ transport: NativeActiveTransport?) -> String {
        switch transport {
        case .directH264: return "WebSocket"
        case .webRTC: return "WebRTC"
        case .none: return unavailable
        }
    }
}

private enum ConnectionStatusJSON {
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct ConnectionStatusHID: Equatable {
    var mouseOnline: Bool? = nil
    var keyboardOnline: Bool? = nil
}

struct ConnectionStatusDeviceInfo: Equatable {
    var hid: ConnectionStatusHID? = nil
    var hdmiOnline: Bool? = nil
    var edid: String? = nil

    static let empty = ConnectionStatusDeviceInfo()
}

enum ConnectionStatusParser {
    static func parseHID(data: Data, statusCode: Int) -> ConnectionStatusHID? {
        guard let result = try? DeviceEndpoint.result(data, statusCode) else { return nil }
        let mouse = result["mouse"] as? DeviceInfo
        let keyboard = result["keyboard"] as? DeviceInfo
        let mouseOnline = ConnectionStatusJSON.boolean(mouse?["online"])
        let keyboardOnline = ConnectionStatusJSON.boolean(keyboard?["online"])
        guard mouseOnline != nil || keyboardOnline != nil else { return nil }
        return ConnectionStatusHID(mouseOnline: mouseOnline, keyboardOnline: keyboardOnline)
    }

    static func parseHDMI(data: Data, statusCode: Int) -> Bool? {
        guard let result = try? DeviceEndpoint.result(data, statusCode) else { return nil }
        let streamer = result["streamer"] as? DeviceInfo
        let source = (streamer?["source"] as? DeviceInfo) ?? (result["source"] as? DeviceInfo)
        return ConnectionStatusJSON.boolean(source?["online"])
    }

    static func parseEDID(data: Data, statusCode: Int) -> String? {
        guard let current = try? NativeVideoSettingsParser.parseEdidCurrent(data: data, statusCode: statusCode),
              let normalized = NativeEdidTools.normalize(current),
              let resolution = NativeEdidTools.resolution(fromNormalized: normalized) else { return nil }
        return ConnectionStatusFormatter.resolution(resolution)
    }
}

enum ConnectionStatusAPI {
    static func loadDeviceInfo(client: NativeKVMDClient) async -> ConnectionStatusDeviceInfo {
        async let hid = try? client.authenticatedAPI(method: "GET", path: "/api/hid", timeout: 12)
        async let streamer = try? client.authenticatedAPI(method: "GET", path: "/api/streamer", timeout: 12)
        async let edid = try? client.authenticatedAPI(method: "GET", path: "/api/upgrade/get_edid", timeout: 12)
        let responses = await (hid, streamer, edid)
        return ConnectionStatusDeviceInfo(
            hid: responses.0.flatMap { ConnectionStatusParser.parseHID(data: $0.data, statusCode: $0.statusCode) },
            hdmiOnline: responses.1.flatMap { ConnectionStatusParser.parseHDMI(data: $0.data, statusCode: $0.statusCode) },
            edid: responses.2.flatMap { ConnectionStatusParser.parseEDID(data: $0.data, statusCode: $0.statusCode) }
        )
    }
}

struct ConnectionStatistic {
    let type: String
    let values: [String: Any]
}

struct WebRTCStatsSample: Equatable {
    var bytesReceived: Double? = nil
    var framesDecoded: Double? = nil
    var packetsReceived: Double? = nil
    var packetsLost: Double? = nil
    var roundTripTimeSeconds: Double? = nil
    var codec: String? = nil
}

enum WebRTCStatsParser {
    static func sample(_ statistics: [String: ConnectionStatistic]) -> WebRTCStatsSample {
        var sample = WebRTCStatsSample()
        let inbound = statistics.values.filter { stat in
            guard stat.type == "inbound-rtp" else { return false }
            let kind = ConnectionStatusJSON.string(stat.values["kind"]) ??
                ConnectionStatusJSON.string(stat.values["mediaType"])
            return kind?.lowercased() == "video"
        }.max { lhs, rhs in
            (ConnectionStatusJSON.number(lhs.values["bytesReceived"]) ?? -1) <
                (ConnectionStatusJSON.number(rhs.values["bytesReceived"]) ?? -1)
        }
        if let values = inbound?.values {
            sample.bytesReceived = nonNegative(ConnectionStatusJSON.number(values["bytesReceived"]))
            sample.framesDecoded = nonNegative(ConnectionStatusJSON.number(values["framesDecoded"]))
            sample.packetsReceived = nonNegative(ConnectionStatusJSON.number(values["packetsReceived"]))
            sample.packetsLost = nonNegative(ConnectionStatusJSON.number(values["packetsLost"]))
            if let codecId = ConnectionStatusJSON.string(values["codecId"]),
               let codec = statistics[codecId], codec.type == "codec",
               let mime = ConnectionStatusJSON.string(codec.values["mimeType"]) {
                sample.codec = normalizeCodec(mime)
            }
        }
        let selectedPair = statistics.values.lazy.compactMap { stat -> ConnectionStatistic? in
            guard stat.type == "transport",
                  let id = ConnectionStatusJSON.string(stat.values["selectedCandidatePairId"]),
                  let pair = statistics[id], pair.type == "candidate-pair",
                  state(pair) != "failed", roundTrip(pair) != nil else { return nil }
            return pair
        }.first
        let succeededPairs = statistics.values.filter {
            $0.type == "candidate-pair" && state($0) == "succeeded" && roundTrip($0) != nil
        }
        let chosen = selectedPair ?? succeededPairs.first(where: nominated) ?? succeededPairs.first
        if let pair = chosen {
            sample.roundTripTimeSeconds = roundTrip(pair)
        }
        return sample
    }

    static func normalizeCodec(_ mime: String) -> String? {
        guard let trimmed = ConnectionStatusJSON.string(mime) else { return nil }
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed }
        let subtype = String(trimmed[trimmed.index(after: slash)...])
        switch subtype.lowercased() {
        case "h264": return "H.264"
        case "h265", "hevc": return "H.265"
        case "vp8": return "VP8"
        case "vp9": return "VP9"
        case "av1": return "AV1"
        default: return subtype.uppercased()
        }
    }

    private static func state(_ stat: ConnectionStatistic) -> String {
        ConnectionStatusJSON.string(stat.values["state"])?.lowercased() ?? ""
    }

    private static func nominated(_ stat: ConnectionStatistic) -> Bool {
        ConnectionStatusJSON.boolean(stat.values["nominated"]) == true
    }

    private static func roundTrip(_ stat: ConnectionStatistic) -> Double? {
        nonNegative(ConnectionStatusJSON.number(stat.values["currentRoundTripTime"]))
    }

    private static func nonNegative(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

struct ConnectionCounterSample: Equatable {
    var timestamp: TimeInterval
    var bytes: Double? = nil
    var frames: Double? = nil
    var packetsReceived: Double? = nil
    var packetsLost: Double? = nil
    var rttMilliseconds: Double? = nil
    var codec: String? = nil
}

struct ConnectionRates: Equatable {
    var bitrateKbps: Double? = nil
    var fps: Double? = nil
    var packetLossPercent: Double? = nil
    var rttMilliseconds: Double? = nil
}

struct ConnectionRateTracker {
    static let maxGap: TimeInterval = 5
    private var previous: ConnectionCounterSample?

    mutating func reset() { previous = nil }

    mutating func update(_ sample: ConnectionCounterSample) -> ConnectionRates {
        var output = ConnectionRates(rttMilliseconds: valid(sample.rttMilliseconds))
        guard sample.timestamp.isFinite else {
            previous = nil
            return output
        }
        let currentCounters = [sample.bytes, sample.frames, sample.packetsReceived, sample.packetsLost]
            .compactMap { $0 }
        if currentCounters.contains(where: { !$0.isFinite || $0 < 0 }) {
            previous = nil
            return output
        }
        guard let previous = previous else {
            self.previous = sample
            return output
        }
        let dt = sample.timestamp - previous.timestamp
        guard dt.isFinite, dt > 0, dt <= Self.maxGap else {
            self.previous = sample
            return output
        }
        let byteDelta = delta(previous.bytes, sample.bytes)
        let frameDelta = delta(previous.frames, sample.frames)
        let receivedDelta = delta(previous.packetsReceived, sample.packetsReceived)
        let lostDelta = delta(previous.packetsLost, sample.packetsLost)
        if [byteDelta, frameDelta, receivedDelta, lostDelta].contains(where: { delta in
            guard let delta else { return false }
            return !delta.isFinite || delta < 0
        }) {
            self.previous = sample
            return output
        }
        self.previous = sample
        if let byteDelta, let kbps = valid(byteDelta * 8 / dt / 1000) {
            output.bitrateKbps = kbps
        }
        if let frameDelta, let fps = valid(frameDelta / dt) {
            output.fps = fps
        }
        if let receivedDelta, let lostDelta {
            let total = receivedDelta + lostDelta
            if total > 0, let percent = valid(lostDelta / total * 100), percent <= 100 {
                output.packetLossPercent = percent
            }
        }
        return output
    }

    private func delta(_ previous: Double?, _ current: Double?) -> Double? {
        guard let previous, let current else { return nil }
        return current - previous
    }

    private func valid(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

struct ConnectionStatusMetrics: Equatable {
    var hdmiOnline: Bool? = nil
    var mouseOnline: Bool? = nil
    var keyboardOnline: Bool? = nil
    var audioEnabled: Bool? = nil
    var transport: NativeActiveTransport? = nil
    var edid: String? = nil
    var sourceSize: CGSize? = nil
    var codec: String? = nil
    var rates = ConnectionRates()
}

enum ConnectionStatusDisplay {
    enum WebMode: String {
        case practice = "离线练习"
        case local = "本地网页"
        case relay = "国内云设备网页"
        case portal = "国内云门户"
    }

    static func values(_ metrics: ConnectionStatusMetrics) -> [ConnectionStatusRow: String] {
        let loss = metrics.transport == .directH264 ?
            ConnectionStatusFormatter.unavailable :
            ConnectionStatusFormatter.packetLoss(metrics.rates.packetLossPercent)
        let edid = ConnectionStatusFormatter.resolution(metrics.edid)
        var result: [ConnectionStatusRow: String] = [
            .hdmi: ConnectionStatusFormatter.hdmi(metrics.hdmiOnline),
            .mouse: ConnectionStatusFormatter.mouse(metrics.mouseOnline),
            .keyboard: ConnectionStatusFormatter.keyboard(metrics.keyboardOnline),
            .audio: ConnectionStatusFormatter.audio(metrics.audioEnabled),
            .videoFormat: ConnectionStatusFormatter.videoFormat(transport: metrics.transport, codec: metrics.codec),
            .edid: ConnectionStatusFormatter.text(edid),
            .bitrate: ConnectionStatusFormatter.bitrate(metrics.rates.bitrateKbps),
            .fps: ConnectionStatusFormatter.fps(metrics.rates.fps),
            .packetLoss: loss,
            .latency: ConnectionStatusFormatter.latency(metrics.rates.rttMilliseconds),
            .transport: ConnectionStatusFormatter.transportName(metrics.transport)
        ]
        if let source = ConnectionStatusFormatter.sourceResolution(metrics.sourceSize), source != edid {
            result[.resolution] = source
        }
        return result
    }

    static func webValues(mode: WebMode, loading: Bool, ready: Bool, sourceSize: CGSize?,
                          route: WebHIDRouteStatus?) -> [ConnectionStatusRow: String] {
        var result: [ConnectionStatusRow: String] = [
            .session: mode.rawValue,
            .picture: loading ? "加载中" : (ready ? "已识别画面" : "等待画面")
        ]
        // A navigation can briefly leave the previous page's size and input route available.
        guard ready, !loading else { return result }
        result[.resolution] = ConnectionStatusFormatter.sourceResolution(sourceSize)
        switch mode {
        case .practice: result[.input] = "练习页面"
        case .portal: result[.input] = "网页输入"
        case .local, .relay:
            switch route {
            case .connecting: result[.input] = "同源通道连接中"
            case .connected: result[.input] = "同源通道已连接"
            case .timeout: result[.input] = "网页回退（握手超时）"
            case .closed: result[.input] = "网页回退（连接关闭）"
            case .error: result[.input] = "网页回退（连接失败）"
            case .unavailable: result[.input] = "网页回退（通道不可用）"
            case .none: result[.input] = "等待同源通道"
            }
        }
        return result
    }
}

private final class ConnectionStatusRowView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private var available = false
    let row: ConnectionStatusRow

    init(row: ConnectionStatusRow) {
        self.row = row
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "connectionStatusRow-\(row.rawValue)"
        isAccessibilityElement = true
        accessibilityLabel = row.title

        titleLabel.text = row.title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        titleLabel.textColor = ThemePalette.text
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.85
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        valueLabel.textColor = ThemePalette.text
        valueLabel.textAlignment = .right
        valueLabel.numberOfLines = 1
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.75
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        var arranged: [UIView] = []
        if let iconName = row.iconName {
            iconView.image = UIImage(systemName: iconName)
            iconView.contentMode = .scaleAspectFit
            iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 14),
                iconView.heightAnchor.constraint(equalToConstant: 14)
            ])
            arranged.append(iconView)
        }
        arranged.append(titleLabel)
        arranged.append(valueLabel)

        let stack = UIStackView(arrangedSubviews: arranged)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 21),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyAppearance()
        setValue(ConnectionStatusFormatter.unavailable)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValue(_ value: String) {
        available = value != ConnectionStatusFormatter.unavailable
        valueLabel.text = value
        applyAppearance()
        accessibilityValue = value
    }

    func applyAppearance() {
        iconView.tintColor = ThemePalette.accent
        titleLabel.textColor = ThemePalette.text
        valueLabel.textColor = available ? ThemePalette.text : ThemePalette.secondaryText
    }
}

final class ConnectionStatusController: UIViewController {
    var monitor: SessionMonitor?
    private let localMonitor = SessionMonitor()
    private let trendsButton = UIButton(type: .system)
    private weak var site: Console?
    private let isCurrent: () -> Bool
    private let backdrop = UIControl()
    private let panel = UIView()
    private let scroll = UIScrollView()
    private let rowsStack = UIStackView()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var visibleRows: [ConnectionStatusRow] = []
    private var rowViews: [ConnectionStatusRow: ConnectionStatusRowView] = [:]
    private var timer: Timer?
    private var deviceTask: Task<Void, Never>?
    private var generation = 0
    private var deviceInfoInFlight = false
    private var lastDeviceInfoFetch: TimeInterval = 0
    private let deviceInfoInterval: TimeInterval = 5
    private var deviceInfo: ConnectionStatusDeviceInfo?
    private var closing = false

    init(site: Console, isCurrent: @escaping () -> Bool) {
        self.site = site
        self.isCurrent = isCurrent
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        timer?.invalidate()
        deviceTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.accessibilityViewIsModal = true

        backdrop.backgroundColor = .clear
        backdrop.isOpaque = false
        backdrop.accessibilityIdentifier = "connectionStatusBackdrop"
        backdrop.isAccessibilityElement = true
        backdrop.accessibilityTraits = .button
        backdrop.accessibilityLabel = "关闭连接状态"
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(backdrop)

        panel.backgroundColor = ThemePalette.card.withAlphaComponent(0.74)
        panel.isOpaque = false
        panel.layer.cornerRadius = 14
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 0.7
        panel.layer.shadowOpacity = 0.12
        panel.layer.shadowRadius = 10
        panel.layer.shadowOffset = CGSize(width: 0, height: 3)
        panel.clipsToBounds = false
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)

        titleLabel.text = "连接状态"
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        titleLabel.textColor = ThemePalette.text
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.accessibilityIdentifier = "connectionStatusTitle"

        closeButton.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)), for: .normal)
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = .clear
        closeButton.accessibilityIdentifier = "connectionStatusClose"
        closeButton.accessibilityLabel = "关闭连接状态"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)

        var trends = UIButton.Configuration.tinted()
        trends.title = "趋势与诊断"
        trends.image = UIImage(systemName: "chart.xyaxis.line")
        trends.imagePadding = 7
        trends.baseForegroundColor = ThemePalette.accentStrong
        trends.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        trends.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .systemFont(ofSize: 13, weight: .semibold)
            return result
        }
        trendsButton.configuration = trends
        trendsButton.accessibilityIdentifier = "connectionTrends"
        trendsButton.addAction(UIAction { [weak self] _ in self?.showTrends() }, for: .touchUpInside)
        let trendHeight = trendsButton.heightAnchor.constraint(equalToConstant: 40)
        trendHeight.priority = .defaultHigh
        trendHeight.isActive = true

        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [titleLabel, spacer, closeButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 0
        header.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(header)

        rowsStack.axis = .vertical
        rowsStack.alignment = .fill
        rowsStack.spacing = 1
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scroll)
        scroll.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)
        ])

        let safe = view.safeAreaLayoutGuide
        let desiredWidth = panel.widthAnchor.constraint(equalToConstant: 236)
        desiredWidth.priority = UILayoutPriority(998)
        let fitHeight = scroll.heightAnchor.constraint(equalTo: rowsStack.heightAnchor)
        fitHeight.priority = UILayoutPriority(249)
        let minScrollHeight = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minScrollHeight.priority = UILayoutPriority(250)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -60),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 10),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 236),
            desiredWidth,
            panel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
            panel.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 10),
            header.topAnchor.constraint(equalTo: panel.topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 44),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -8),
            fitHeight,
            minScrollHeight
        ])

        applyAppearance()
        updateUI()
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground(_:)),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private func makeDivider() -> UIView {
        let divider = UIView()
        divider.backgroundColor = ThemePalette.border
        divider.translatesAutoresizingMaskIntoConstraints = false
        let wrap = UIView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(divider)
        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 5),
            divider.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            divider.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1)
        ])
        return wrap
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        closing = false
        closeButton.isEnabled = true
        startUpdates()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelWork()
        closeButton.isEnabled = false
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    @objc private func themeChanged(_ notification: Notification) {
        applyAppearance()
        updateUI()
    }

    @objc private func appDidEnterBackground(_ notification: Notification) {
        cancelWork()
    }

    @objc private func appWillEnterForeground(_ notification: Notification) {
        guard isViewLoaded, view.window != nil, !closing else { return }
        startUpdates()
    }

    private func applyAppearance() {
        panel.backgroundColor = ThemePalette.card.withAlphaComponent(0.74)
        panel.layer.borderColor = ThemePalette.text.resolvedColor(with: traitCollection)
            .withAlphaComponent(0.16).cgColor
        panel.layer.shadowColor = ThemePalette.scrim.resolvedColor(with: traitCollection).cgColor
        backdrop.backgroundColor = .clear
        titleLabel.textColor = ThemePalette.text
        closeButton.tintColor = ThemePalette.secondaryText
        rowViews.values.forEach { $0.applyAppearance() }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        cancelWork()
        dismiss(animated: true)
    }

    private func showTrends() {
        guard !closing, isCurrent(), presentedViewController == nil, let site,
              let monitor, monitor.isBound(to: site) else { return }
        let page = SessionTrendsController(monitor: monitor)
        let navigation = UINavigationController(rootViewController: page)
        navigation.modalPresentationStyle = .formSheet
        navigation.preferredContentSize = CGSize(width: 480, height: 760)
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func startUpdates() {
        guard timer == nil, !closing else { return }
        guard isCurrent(), site != nil else {
            updateUI()
            return
        }
        cancelWork()
        clearLive()
        lastDeviceInfoFetch = 0
        let newTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        newTimer.tolerance = 0.1
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
        tick()
    }

    private func cancelWork() {
        timer?.invalidate()
        timer = nil
        deviceTask?.cancel()
        deviceTask = nil
        deviceInfoInFlight = false
        generation &+= 1
        localMonitor.stop()
    }

    private func clearLive() {
        deviceInfo = nil
        localMonitor.stop()
    }

    private func tick() {
        guard !closing, isViewLoaded else { return }
        guard isCurrent(), let site else {
            cancelWork()
            clearLive()
            updateUI()
            return
        }
        guard site.isNativeTransport, let session = site.deviceSession else {
            // WebKit and practice sessions only read state already tracked by Console.
            clearLive()
            updateUI()
            return
        }
        if monitor == nil { localMonitor.bind(site) }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastDeviceInfoFetch >= deviceInfoInterval {
            refreshDeviceInfo(session: session)
        }
        updateUI()
    }

    private func refreshDeviceInfo(session: NativeWebRTCSession) {
        guard !deviceInfoInFlight, let client = session.settingsClient() else { return }
        lastDeviceInfoFetch = ProcessInfo.processInfo.systemUptime
        deviceInfoInFlight = true
        let capturedGeneration = generation
        deviceTask = Task { [weak self] in
            let info = await ConnectionStatusAPI.loadDeviceInfo(client: client)
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                self?.finishDeviceInfo(info, client: client, capturedGeneration: capturedGeneration)
            }
        }
    }

    private func finishDeviceInfo(_ info: ConnectionStatusDeviceInfo, client: NativeKVMDClient,
                                  capturedGeneration: Int) {
        guard capturedGeneration == generation else { return }
        deviceTask = nil
        deviceInfoInFlight = false
        guard isCurrent(), let site, site.isNativeTransport,
              site.deviceSession?.settingsClient() === client else {
            cancelWork()
            clearLive()
            updateUI()
            return
        }
        deviceInfo = info
        updateUI()
    }

    private func updateUI() {
        guard isViewLoaded else { return }
        let values = currentValues()
        let rows = ConnectionStatusRow.allCases.filter { values[$0] != nil }
        if rows != visibleRows {
            visibleRows = rows
            rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            rowViews.removeAll()
            rowsStack.addArrangedSubview(trendsButton)
            rowsStack.setCustomSpacing(5, after: trendsButton)
            for row in rows {
                let item = ConnectionStatusRowView(row: row)
                rowViews[row] = item
                rowsStack.addArrangedSubview(item)
                if row == .audio { rowsStack.addArrangedSubview(makeDivider()) }
            }
        }
        trendsButton.isHidden = !isCurrent() || site.map { monitor?.isBound(to: $0) == true } != true
        for (row, value) in values {
            rowViews[row]?.setValue(value)
        }
    }

    private func currentValues() -> [ConnectionStatusRow: String] {
        guard isCurrent(), let site else { return [.session: "已结束"] }
        if !site.isNativeTransport {
            let mode: ConnectionStatusDisplay.WebMode
            if site.practice { mode = .practice }
            else if site.local != nil { mode = .local }
            else if site.relay != nil { mode = .relay }
            else { mode = .portal }
            return ConnectionStatusDisplay.webValues(mode: mode, loading: site.loading, ready: site.ready,
                                                     sourceSize: site.sourceSize, route: site.webHIDRouteStatus)
        }
        let live = site.deviceSession
        let source = monitor ?? localMonitor
        let bound = source.isBound(to: site)
        let metrics = ConnectionStatusMetrics(
            hdmiOnline: deviceInfo?.hdmiOnline,
            mouseOnline: deviceInfo?.hid?.mouseOnline,
            keyboardOnline: deviceInfo?.hid?.keyboardOnline,
            audioEnabled: live.map { $0.media.sound },
            transport: live?.activeNativeTransport,
            edid: deviceInfo?.edid,
            sourceSize: site.sourceSize,
            codec: bound ? source.codec : nil,
            rates: bound ? source.rates : ConnectionRates())
        return ConnectionStatusDisplay.values(metrics)
    }
}

/// A gap in the measurements is deliberately left blank instead of drawing a zero.
private final class SessionTrendPlot: UIView {
    private let color: UIColor
    private var values: [Double?] = []

    init(color: UIColor) {
        self.color = color
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        heightAnchor.constraint(equalToConstant: 58).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValues(_ samples: [Double?]) {
        values = samples.map { value in
            guard let value, value.isFinite, value >= 0 else { return nil }
            return value
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let plot = bounds.insetBy(dx: 4, dy: 5)
        guard plot.width > 0, plot.height > 0 else { return }
        let lines = UIBezierPath()
        for y in [plot.minY, plot.midY, plot.maxY] {
            lines.move(to: CGPoint(x: plot.minX, y: y))
            lines.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        ThemePalette.border.setStroke()
        lines.lineWidth = 0.75
        lines.stroke()
        guard let peak = values.compactMap({ $0 }).max() else { return }
        let step = plot.width / CGFloat(max(1, values.count - 1))
        let path = UIBezierPath()
        path.lineWidth = 2
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        color.setStroke()
        color.setFill()
        var connected = false
        for (index, value) in values.enumerated() {
            guard let value else { connected = false; continue }
            let point = CGPoint(x: plot.maxX - CGFloat(values.count - 1 - index) * step,
                                y: plot.maxY - CGFloat(value / max(1, peak)) * plot.height)
            if connected { path.addLine(to: point) } else { path.move(to: point) }
            let last = index == values.count - 1
            if last || (!connected && values[index + 1] == nil) {
                let r: CGFloat = last ? 3 : 1.5
                UIBezierPath(ovalIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r)).fill()
            }
            connected = true
        }
        path.stroke()
    }
}

private final class SessionTrendsController: UIViewController {
    private let monitor: SessionMonitor
    private let binding: UUID
    private let sampleTitle = UILabel()
    private let rtt = UILabel()
    private let bitrate = UILabel()
    private let latencyPlot = SessionTrendPlot(color: ThemePalette.accentStrong)
    private let bitratePlot = SessionTrendPlot(color: ThemePalette.success)
    private let latencyRange = UILabel()
    private let bitrateRange = UILabel()
    private let network = UILabel()
    private let loss = UILabel()
    private let fps = UILabel()
    private let input = UILabel()
    private let hud = UISwitch()
    private let automatic = UISwitch()
    private let note = UILabel()

    init(monitor: SessionMonitor) {
        self.monitor = monitor
        self.binding = monitor.binding
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "趋势与诊断"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成", style: .done, target: self, action: #selector(close))
        view.backgroundColor = ThemePalette.background
        view.tintColor = ThemePalette.accentStrong
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        for label in [sampleTitle, latencyRange, bitrateRange, note] {
            label.font = .preferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = ThemePalette.secondaryText
            label.numberOfLines = 0
        }
        for toggle in [hud, automatic] { toggle.onTintColor = ThemePalette.accent }
        hud.addAction(UIAction { [weak self] _ in
            guard let self, self.active else { return }
            self.monitor.setHUD(self.hud.isOn)
        }, for: .valueChanged)
        automatic.addAction(UIAction { [weak self] _ in
            guard let self, self.active else { return }
            if self.automatic.isOn {
                self.automatic.setOn(false, animated: false)
                self.monitor.requestAdaptation(from: self)
            } else {
                self.monitor.pauseAdaptation()
            }
        }, for: .valueChanged)
        stack.addArrangedSubview(sampleTitle)
        stack.addArrangedSubview(card([
            row("网络往返延迟", rtt, color: ThemePalette.accentStrong), latencyPlot, latencyRange,
            row("接收码率", bitrate, color: ThemePalette.success), bitratePlot, bitrateRange
        ], spacing: 6))
        stack.addArrangedSubview(card([
            row("网络状况", network), row("丢包率", loss),
            row("解码帧率", fps), row("输入通道", input)
        ]))
        stack.addArrangedSubview(card([row("显示性能小窗", hud), row("自动码率", automatic), note]))
        monitor.onMetrics = { [weak self] in self?.refresh() }
        refresh()
    }

    @objc private func close() { dismiss(animated: true) }

    private var active: Bool { binding == monitor.binding && monitor.running }

    private func card(_ rows: [UIView], spacing: CGFloat = 12) -> UIView {
        let card = UIStackView(arrangedSubviews: rows)
        card.axis = .vertical
        card.spacing = spacing
        card.backgroundColor = ThemePalette.card
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
        return card
    }

    private func row(_ name: String, _ item: UIView, color: UIColor = ThemePalette.text) -> UIView {
        let label = UILabel()
        label.text = name
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemePalette.text
        if let value = item as? UILabel {
            value.textAlignment = .right
            value.textColor = color
            value.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold))
            value.adjustsFontForContentSizeCategory = true
            value.numberOfLines = 0
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        } else {
            item.accessibilityLabel = name
            label.isAccessibilityElement = false
        }
        let row = UIStackView(arrangedSubviews: [label, item])
        row.alignment = .center
        row.spacing = 10
        return row
    }

    private func refresh() {
        hud.isEnabled = active
        automatic.isEnabled = active && !monitor.checking
        hud.isOn = active && monitor.hudEnabled
        automatic.isOn = active && monitor.adapting
        guard active else {
            sampleTitle.text = "当前会话已暂停或结束"
            for label in [rtt, bitrate, network, loss, fps, input] { label.text = "—" }
            latencyPlot.setValues([])
            bitratePlot.setValues([])
            latencyRange.text = nil
            bitrateRange.text = nil
            note.text = nil
            return
        }
        let samples = monitor.history.samples
        let rates = monitor.rates
        sampleTitle.text = "\(monitor.transport?.label ?? "原生视频") · 每秒采样，最近 \(samples.count) 次"
        updatePlot(latencyPlot, label: latencyRange, values: samples.map(\.rttMilliseconds),
                   format: ConnectionStatusFormatter.latency)
        updatePlot(bitratePlot, label: bitrateRange, values: samples.map(\.bitrateKbps),
                   format: ConnectionStatusFormatter.bitrate)
        rtt.text = ConnectionStatusFormatter.latency(rates.rttMilliseconds)
        bitrate.text = ConnectionStatusFormatter.bitrate(rates.bitrateKbps)
        fps.text = ConnectionStatusFormatter.fps(rates.fps)
        loss.text = monitor.transport == .directH264 ? "通道未提供" : ConnectionStatusFormatter.packetLoss(rates.packetLossPercent)
        input.text = monitor.transport == .directH264 && monitor.input == .webSocket
            ? "WebSocket" : monitor.input.label
        switch SessionBitratePolicy.quality(rates) {
        case .poor:
            network.text = (rates.packetLossPercent ?? 0) >= 3 ? "丢包偏高" : "延迟偏高"
            network.textColor = ThemePalette.danger
        case .good:
            network.text = "良好"
            network.textColor = ThemePalette.success
        case .neutral:
            network.text = rates.rttMilliseconds == nil ? "等待测量" : "一般"
            network.textColor = ThemePalette.text
        }
        note.text = monitor.note ?? "网络持续不佳时降低设备码率，恢复后逐步调回。开启前会请你确认，停止后保留最后一次设置。"
    }

    private func updatePlot(_ plot: SessionTrendPlot, label: UILabel, values: [Double?],
                            format: (Double?) -> String) {
        plot.setValues(values)
        let measured = values.compactMap { $0 }
        if let low = measured.min(), let peak = measured.max() {
            label.text = "最低 \(format(low))     最高 \(format(peak))"
        } else {
            label.text = "等待采样"
        }
    }
}
