import CoreFoundation
import UIKit

enum ConnectionStatusRow: String, CaseIterable, Hashable {
    case hdmi, mouse, keyboard, audio, videoFormat, edid, bitrate, fps, packetLoss, latency, transport

    var title: String {
        switch self {
        case .hdmi: return "HDMI"
        case .mouse: return "鼠标"
        case .keyboard: return "键盘"
        case .audio: return "音频"
        case .videoFormat: return "视频格式"
        case .edid: return "EDID"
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
    var codec: String? = nil
    var rates = ConnectionRates()
}

enum ConnectionStatusDisplay {
    static func values(_ metrics: ConnectionStatusMetrics) -> [ConnectionStatusRow: String] {
        let loss = metrics.transport == .directH264 ?
            ConnectionStatusFormatter.unavailable :
            ConnectionStatusFormatter.packetLoss(metrics.rates.packetLossPercent)
        return [
            .hdmi: ConnectionStatusFormatter.hdmi(metrics.hdmiOnline),
            .mouse: ConnectionStatusFormatter.mouse(metrics.mouseOnline),
            .keyboard: ConnectionStatusFormatter.keyboard(metrics.keyboardOnline),
            .audio: ConnectionStatusFormatter.audio(metrics.audioEnabled),
            .videoFormat: ConnectionStatusFormatter.videoFormat(transport: metrics.transport, codec: metrics.codec),
            .edid: ConnectionStatusFormatter.text(metrics.edid),
            .bitrate: ConnectionStatusFormatter.bitrate(metrics.rates.bitrateKbps),
            .fps: ConnectionStatusFormatter.fps(metrics.rates.fps),
            .packetLoss: loss,
            .latency: ConnectionStatusFormatter.latency(metrics.rates.rttMilliseconds),
            .transport: ConnectionStatusFormatter.transportName(metrics.transport)
        ]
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
    private weak var site: Console?
    private let isCurrent: () -> Bool
    private let backdrop = UIControl()
    private let panel = UIView()
    private let scroll = UIScrollView()
    private let rowsStack = UIStackView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let infoButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private var showsDetails = false
    private var rowViews: [ConnectionStatusRow: ConnectionStatusRowView] = [:]
    private var timer: Timer?
    private var deviceTask: Task<Void, Never>?
    private var generation = 0
    private var webRTCGeneration = 0
    private var deviceInfoInFlight = false
    private var webRTCStatsInFlight = false
    private var lastDeviceInfoFetch: TimeInterval = 0
    private let deviceInfoInterval: TimeInterval = 5
    private var deviceInfo: ConnectionStatusDeviceInfo?
    private var webRTCSample: WebRTCStatsSample?
    private var activeTransport: NativeActiveTransport?
    private var rates = ConnectionRates()
    private var tracker = ConnectionRateTracker()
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

        let symbol = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        infoButton.setImage(UIImage(systemName: "info.circle", withConfiguration: symbol), for: .normal)
        infoButton.tintColor = ThemePalette.secondaryText
        infoButton.backgroundColor = .clear
        infoButton.accessibilityIdentifier = "connectionStatusInfo"
        infoButton.accessibilityLabel = "详细信息"
        infoButton.accessibilityHint = "展开或收起连接详情"
        infoButton.translatesAutoresizingMaskIntoConstraints = false
        infoButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        infoButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        infoButton.addAction(UIAction { [weak self] _ in self?.toggleDetails() }, for: .touchUpInside)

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

        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [titleLabel, spacer, infoButton, closeButton])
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

        detailLabel.font = .systemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = ThemePalette.secondaryText
        detailLabel.numberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.isHidden = true
        detailLabel.accessibilityIdentifier = "connectionStatusDetail"

        for row in ConnectionStatusRow.allCases {
            let rowView = ConnectionStatusRowView(row: row)
            rowViews[row] = rowView
            rowsStack.addArrangedSubview(rowView)
            if row == .audio {
                rowsStack.addArrangedSubview(makeDivider())
            }
            if row == .transport {
                rowsStack.setCustomSpacing(4, after: rowView)
                rowsStack.addArrangedSubview(detailLabel)
            }
        }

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

    private func toggleDetails() {
        guard let detail = detailLabel.text, !detail.isEmpty else { return }
        showsDetails.toggle()
        updateUI()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        if showsDetails {
            let bottom = max(0, scroll.contentSize.height - scroll.bounds.height)
            scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        } else {
            scroll.setContentOffset(.zero, animated: false)
        }
    }

    private func updateInfoButtonState() {
        let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let name = showsDetails ? "info.circle.fill" : "info.circle"
        infoButton.setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
        infoButton.tintColor = showsDetails ? ThemePalette.accent : ThemePalette.secondaryText
        infoButton.accessibilityValue = showsDetails ? "已展开" : "已收起"
        infoButton.isEnabled = !(detailLabel.text ?? "").isEmpty
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        closing = false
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
        infoButton.tintColor = showsDetails ? ThemePalette.accent : ThemePalette.secondaryText
        detailLabel.textColor = ThemePalette.secondaryText
        rowViews.values.forEach { $0.applyAppearance() }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        cancelWork()
        dismiss(animated: true)
    }

    private func startUpdates() {
        guard timer == nil, !closing else { return }
        guard isCurrent(), let site, site.isNativeTransport, site.deviceSession != nil else {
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
        webRTCStatsInFlight = false
        generation &+= 1
        webRTCGeneration &+= 1
        tracker.reset()
    }

    private func clearLive() {
        deviceInfo = nil
        webRTCSample = nil
        activeTransport = nil
        rates = ConnectionRates()
        tracker.reset()
    }

    private func tick() {
        guard !closing, isViewLoaded else { return }
        guard isCurrent(), let site, site.isNativeTransport, let session = site.deviceSession else {
            cancelWork()
            clearLive()
            updateUI()
            return
        }
        let transport = session.activeNativeTransport
        if transport != activeTransport {
            activeTransport = transport
            tracker.reset()
            rates = ConnectionRates()
            webRTCSample = nil
            webRTCStatsInFlight = false
            webRTCGeneration &+= 1
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch transport {
        case .directH264:
            if let metrics = session.directMetrics(at: now) {
                let sample = ConnectionCounterSample(
                    timestamp: now,
                    bytes: Double(metrics.payloadBytes),
                    frames: Double(metrics.decodedFrames),
                    rttMilliseconds: metrics.rttMilliseconds,
                    codec: "Direct H.264")
                rates = tracker.update(sample)
            } else {
                tracker.reset()
                rates = ConnectionRates()
            }
        case .webRTC:
            requestWebRTCStats(session: session)
        case .none:
            tracker.reset()
            rates = ConnectionRates()
            webRTCSample = nil
        }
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

    private func requestWebRTCStats(session: NativeWebRTCSession) {
        guard !webRTCStatsInFlight else { return }
        webRTCStatsInFlight = true
        let capturedGeneration = generation
        let capturedWebRTCGeneration = webRTCGeneration
        session.webRTCStatistics { [weak self] sample in
            guard let self, capturedGeneration == self.generation,
                  capturedWebRTCGeneration == self.webRTCGeneration else { return }
            self.webRTCStatsInFlight = false
            guard self.isCurrent(), let site = self.site, site.isNativeTransport,
                  let current = site.deviceSession, current === session,
                  current.activeNativeTransport == .webRTC else {
                self.cancelWork()
                self.clearLive()
                self.updateUI()
                return
            }
            guard let sample else {
                self.tracker.reset()
                self.webRTCSample = nil
                self.rates = ConnectionRates()
                self.updateUI()
                return
            }
            self.webRTCSample = sample
            let now = ProcessInfo.processInfo.systemUptime
            self.rates = self.tracker.update(ConnectionCounterSample(
                timestamp: now,
                bytes: sample.bytesReceived,
                frames: sample.framesDecoded,
                packetsReceived: sample.packetsReceived,
                packetsLost: sample.packetsLost,
                rttMilliseconds: sample.roundTripTimeSeconds.map { $0 * 1000 },
                codec: sample.codec))
            self.updateUI()
        }
    }

    private func updateUI() {
        guard isViewLoaded else { return }
        let live: NativeWebRTCSession? = site?.isNativeTransport == true ? site?.deviceSession : nil
        let transport = live?.activeNativeTransport
        let metrics = ConnectionStatusMetrics(
            hdmiOnline: deviceInfo?.hdmiOnline,
            mouseOnline: deviceInfo?.hid?.mouseOnline,
            keyboardOnline: deviceInfo?.hid?.keyboardOnline,
            audioEnabled: live.map { $0.media.sound },
            transport: transport,
            edid: deviceInfo?.edid,
            codec: webRTCSample?.codec,
            rates: rates)
        let values = ConnectionStatusDisplay.values(metrics)
        for (row, view) in rowViews {
            view.setValue(values[row] ?? ConnectionStatusFormatter.unavailable)
        }
        let detail = secondaryText()
        let detailChanged = detailLabel.text != detail
        let hiddenChanged = detailLabel.isHidden != (!showsDetails || detail.isEmpty)
        detailLabel.text = detail
        detailLabel.isHidden = !showsDetails || detail.isEmpty
        updateInfoButtonState()
        if hiddenChanged || (showsDetails && detailChanged) {
            view.setNeedsLayout()
        }
    }

    private func secondaryText() -> String {
        guard let site else { return "" }
        let mode: String
        if site.practice { mode = "离线练习" }
        else if site.local != nil { mode = "本地连接" }
        else if site.relay != nil { mode = "国内云设备" }
        else { mode = "国内云网页版" }
        let state = site.loading ? "连接中" : (site.ready ? "已识别画面" : "等待画面")
        let input: String
        if site.isNativeTransport {
            input = "原生输入通道"
        } else if site.practice {
            input = "离线练习页面输入"
        } else if let hid = site.webHIDRouteStatus {
            input = "网页同源输入：\(hid.label)"
        } else if site.local != nil || site.relay != nil {
            input = "网页输入：等待画面或同源输入通道"
        } else {
            input = "网页回退输入"
        }
        let source: String
        if let formatted = ConnectionStatusFormatter.sourceResolution(site.sourceSize) {
            source = "画面分辨率 \(formatted)"
        } else {
            source = "未检测到可控制的画面"
        }
        return "\(mode) · \(site.transportLabel)\n\(state) · 输入：\(input)\n\(source)"
    }
}
