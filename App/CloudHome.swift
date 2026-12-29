import UIKit

enum CloudRelayRefreshError: Error, Equatable {
    case unavailable
    case cancelled
    case expired
    case originChanged
    case failed
}

@MainActor
final class CloudHome: UIView, UITextFieldDelegate {
    private enum Busy: Equatable {
        case none, restore, list, login, otp, access(String)
    }
    private struct Pending {
        let token: String
        let username: String
        let email: String
    }
    private let blue = ThemePalette.accent
    private let dark = ThemePalette.text
    private let teal = ThemePalette.success
    private var store: CloudSessionStore
    private var client: ChinaCloudClient
    private var credentialStore: CredentialStore
    private let stack = UIStackView()
    private let accountField = UITextField()
    private let passwordField = SecurePasswordField()
    private let rememberSwitch = UISwitch()
    private let otpField = UITextField()
    private var session: CloudSession?
    private var pending: Pending?
    private var pendingAccount = ""
    private var pendingPassword: String?
    private var pendingRemember = false
    private var remembered: RememberedCredential?
    private var remember = false
    private(set) var openedIdentity: DeviceCredentialIdentity?
    private var openedMAC: String?
    private var relayRefreshTask: Task<Void, Never>?
    private var relayRefreshGeneration = 0
    private var devices: [ChinaCloudDevice] = []
    private var restored = false
    private var listLoaded = false
    private var busy: Busy = .none
    private var loginError: String?
    private var otpError: String?
    private var listError: String?
    private var actionError: String?
    private var notice: String?
    private var generation = 0
    private var task: Task<Void, Never>?
    private var active = false
    var onRelay: (URL) -> Void = { _ in }
    var onPortal: () -> Void = {}
    var openCloudAction: (Bool) -> Void = { _ in }
    var onLogoutWeb: () -> Void = {}

    init(store: CloudSessionStore = KeychainCloudSessionStore(), client: ChinaCloudClient = ChinaCloudClient(),
         credentials: CredentialStore = KeychainCredentialStore()) {
        self.store = store
        self.client = client
        self.credentialStore = credentials
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        configureFields()
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(remaskPassword),
            name: UIApplication.willResignActiveNotification, object: nil)
        render()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func configureFields() {
        accessibilityIdentifier = "cloudHome"
        accountField.placeholder = "账号 / 手机号 / 邮箱"
        accountField.textContentType = .username
        accountField.keyboardType = .emailAddress
        accountField.returnKeyType = .next
        accountField.clearButtonMode = .whileEditing
        accountField.accessibilityIdentifier = "cloudAccount"
        accountField.addAction(UIAction { [weak self] _ in self?.accountEdited() }, for: .editingChanged)
        passwordField.placeholder = "密码"
        passwordField.textContentType = .password
        passwordField.isSecureTextEntry = true
        passwordField.returnKeyType = .go
        passwordField.accessibilityIdentifier = "cloudPassword"
        rememberSwitch.onTintColor = blue
        rememberSwitch.accessibilityIdentifier = "cloudRemember"
        rememberSwitch.addAction(UIAction { [weak self] _ in self?.rememberChanged() }, for: .valueChanged)
        otpField.placeholder = "6 位验证码"
        otpField.textContentType = .oneTimeCode
        otpField.keyboardType = .numberPad
        otpField.textAlignment = .center
        otpField.accessibilityIdentifier = "cloudOTP"
        for field in [accountField, passwordField, otpField] { style(field) }
        otpField.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
    }

    private func style(_ field: UITextField) {
        field.borderStyle = .none
        field.backgroundColor = ThemePalette.field
        field.textColor = ThemePalette.text
        field.font = .systemFont(ofSize: 16)
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        if !(field is SecurePasswordField) {
            field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
            field.rightViewMode = .always
        }
        field.layer.cornerRadius = 12
        field.layer.cornerCurve = .continuous
        field.heightAnchor.constraint(equalToConstant: 50).isActive = true
        field.delegate = self
    }

    func configure(store: CloudSessionStore? = nil, client: ChinaCloudClient? = nil,
                   credentials: CredentialStore? = nil) {
        stopTask()
        cancelRelayRefresh()
        if let store { self.store = store }
        if let client { self.client = client }
        if let credentials { self.credentialStore = credentials }
        session = nil
        pending = nil
        pendingAccount = ""
        pendingPassword = nil
        pendingRemember = false
        remembered = nil
        remember = false
        rememberSwitch.isOn = false
        openedIdentity = nil
        openedMAC = nil
        devices = []
        listLoaded = false
        busy = .none
        loginError = nil
        otpError = nil
        listError = nil
        actionError = nil
        notice = nil
        accountField.text = nil
        passwordField.text = nil
        passwordField.remask()
        otpField.text = nil
        restored = false
        render()
        if active { restore() }
    }

    func setActive(_ value: Bool) {
        active = value
        if value {
            if !restored { restore(); return }
            if session != nil && !listLoaded && listError == nil && busy == .none { loadDevices() }
        } else {
            stopTask()
            pendingPassword = nil
            pendingRemember = false
            endEditing(true)
            passwordField.remask()
            render()
        }
    }

    @objc private func remaskPassword() { passwordField.remask() }

    private func loadRememberedCredential() {
        do {
            remembered = try credentialStore.loadCloudCredential()
            remember = remembered != nil
            Diagnostics.shared.record(.keychainCredentialLoad(kind: .cloudPassword, success: true))
        } catch {
            remembered = nil
            remember = false
            Diagnostics.shared.record(.keychainCredentialLoad(kind: .cloudPassword, success: false))
            if session == nil, notice == nil { notice = "无法读取钥匙串中的已保存密码，请重新输入。" }
        }
    }

    private func fillRememberedForm() {
        guard let remembered else { return }
        accountField.text = remembered.account
        passwordField.text = remembered.password
        passwordField.remask()
        remember = true
    }

    private func restore() {
        guard !restored else { return }
        do {
            session = try store.load()
            Diagnostics.shared.record(.keychainSessionLoad(success: true))
            Diagnostics.shared.record(.cloudRestore(success: session != nil))
        } catch {
            Diagnostics.shared.record(.keychainSessionLoad(success: false))
            Diagnostics.shared.record(.cloudRestore(success: false))
            notice = "无法读取钥匙串中的登录状态，请重新登录。"
        }
        loadRememberedCredential()
        restored = true
        if session != nil { loadDevices() } else { fillRememberedForm(); render() }
    }

    @objc private func themeChanged(_ notification: Notification) {
        guard restored else { return }
        stack.setNeedsLayout()
        stack.setNeedsDisplay()
    }
    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for field in [accountField, passwordField, otpField] { field.removeFromSuperview() }
        guard restored else {
            stack.addArrangedSubview(loadingPanel("正在恢复登录状态…"))
            return
        }
        if let notice {
            stack.addArrangedSubview(banner(notice, color: blue, background: blue.withAlphaComponent(0.08)))
        }
        if let pending { renderTwoFactor(pending) }
        else if let session { renderDevices(session) }
        else { renderLogin() }
    }

    private func panel(shadow: Bool = true, background: UIColor = ThemePalette.card,
                       padding: CGFloat = 16) -> (UIView, UIStackView) {
        let card = UIView()
        card.backgroundColor = background
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        if shadow {
            card.layer.shadowColor = ThemePalette.scrim.cgColor
            card.layer.shadowOpacity = 0.08
            card.layer.shadowRadius = 8
            card.layer.shadowOffset = CGSize(width: 0, height: 2)
        }
        let inner = UIStackView()
        inner.axis = .vertical
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: padding),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: padding),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -padding),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -padding)
        ])
        return (card, inner)
    }

    private func banner(_ text: String, color: UIColor, background: UIColor) -> UIView {
        let (card, inner) = panel(shadow: false, background: background, padding: 12)
        inner.addArrangedSubview(textLabel(text, 13, .medium, color))
        return card
    }

    private func primaryButton(_ title: String, busy: Bool, action: @escaping () -> Void) -> UIButton {
        var style = UIButton.Configuration.filled()
        style.title = title
        style.baseBackgroundColor = blue
        style.baseForegroundColor = .white
        style.cornerStyle = .large
        style.showsActivityIndicator = busy
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input
            output.font = .systemFont(ofSize: 16, weight: .semibold)
            return output
        }
        let button = UIButton(configuration: style, primaryAction: UIAction { _ in action() })
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        button.isEnabled = !busy
        button.accessibilityIdentifier = "cloudPrimary"
        return button
    }

    private func linkButton(_ title: String, color: UIColor? = nil, action: @escaping () -> Void) -> UIButton {
        var style = UIButton.Configuration.plain()
        style.title = title
        style.baseForegroundColor = color ?? blue
        style.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8)
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input
            output.font = .systemFont(ofSize: 14, weight: .medium)
            return output
        }
        let button = UIButton(configuration: style, primaryAction: UIAction { _ in action() })
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private func loadingPanel(_ text: String) -> UIView {
        let (card, inner) = panel()
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = blue
        spinner.startAnimating()
        row.addArrangedSubview(spinner)
        row.addArrangedSubview(textLabel(text, 14, .medium, .secondaryLabel))
        inner.addArrangedSubview(row)
        return card
    }

    private func emptyPanel() -> UIView {
        let (card, inner) = panel()
        inner.addArrangedSubview(textLabel("暂无已绑定设备", 16, .semibold, dark))
        inner.addArrangedSubview(textLabel("请先在 GLKVM 国内云或官方 App 中绑定 RM10，然后点击上方刷新。", 13, .regular, .secondaryLabel))
        return card
    }

    private func errorPanel(_ text: String, retry: @escaping () -> Void) -> UIView {
        let red = ThemePalette.danger
        let (card, inner) = panel(shadow: false,
                                  background: ThemePalette.dangerPale,
                                  padding: 14)
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
        icon.tintColor = .systemRed
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(icon)
        row.addArrangedSubview(textLabel(text, 14, .medium, red))
        inner.addArrangedSubview(row)
        let button = linkButton("重试", action: retry)
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = "cloudRetry"
        inner.addArrangedSubview(button)
        return card
    }

    private func renderLogin() {
        let (card, inner) = panel()
        inner.addArrangedSubview(textLabel("登录 GLKVM 国内云", 17, .semibold, dark))
        inner.addArrangedSubview(textLabel("登录后直接查看并打开已绑定的 RM10，无需进入云网页。", 13, .regular, .secondaryLabel))
        inner.addArrangedSubview(textLabel("账号", 12, .medium, .secondaryLabel))
        inner.addArrangedSubview(accountField)
        inner.setCustomSpacing(4, after: accountField)
        inner.addArrangedSubview(textLabel("密码", 12, .medium, .secondaryLabel))
        inner.addArrangedSubview(passwordField)
        rememberSwitch.isOn = remember
        let rememberRow = UIStackView(arrangedSubviews: [
            textLabel("记住密码", 15, .medium, dark), UIView(), rememberSwitch
        ])
        rememberRow.axis = .horizontal
        rememberRow.alignment = .center
        inner.addArrangedSubview(rememberRow)
        if let loginError {
            inner.addArrangedSubview(textLabel(loginError, 13, .medium, .systemRed))
        }
        inner.setCustomSpacing(14, after: rememberRow)
        inner.addArrangedSubview(primaryButton("登录", busy: busy == .login) { [weak self] in
            self?.submitLogin()
        })
        stack.addArrangedSubview(card)
        let fallback = linkButton("使用网页版（备用）") { [weak self] in
            guard let self, self.busy == .none else { return }
            self.endEditing(true)
            self.passwordField.text = nil
            self.onPortal()
        }
        fallback.accessibilityIdentifier = "cloudPortal"
        fallback.isEnabled = busy != .login
        let other = linkButton("其他登录方式") { [weak self] in self?.openCloudAction(false) }
        other.isEnabled = fallback.isEnabled
        let choices = UIStackView(arrangedSubviews: [other, fallback])
        choices.distribution = .fillEqually
        stack.addArrangedSubview(choices)
        stack.addArrangedSubview(textLabel("仅在本机钥匙串保存账号和登录令牌；开启「记住密码」并成功登录后，才会把密码保存到本机钥匙串，默认隐藏显示。如遇图形验证码，可使用网页版。", 12, .regular, .secondaryLabel))
    }

    private func renderTwoFactor(_ pending: Pending) {
        let (card, inner) = panel()
        inner.addArrangedSubview(textLabel("两步验证", 17, .semibold, dark))
        let identity = [pending.username, pending.email].filter { !$0.isEmpty }.joined(separator: " · ")
        let hint = identity.isEmpty
            ? "请输入认证器中的 6 位验证码。"
            : "账号 \(identity)，请输入认证器中的 6 位验证码。"
        inner.addArrangedSubview(textLabel(hint, 13, .regular, .secondaryLabel))
        inner.addArrangedSubview(otpField)
        if let otpError {
            inner.addArrangedSubview(textLabel(otpError, 13, .medium, .systemRed))
        }
        inner.setCustomSpacing(14, after: otpField)
        inner.addArrangedSubview(primaryButton("验证并登录", busy: busy == .otp) { [weak self] in
            self?.submitOTP()
        })
        stack.addArrangedSubview(card)
        let back = linkButton("返回重新登录") { [weak self] in self?.backToLogin() }
        back.accessibilityIdentifier = "cloudBack"
        stack.addArrangedSubview(back)
    }

    private var openingMAC: String? {
        if case .access(let mac) = busy { return mac }
        return nil
    }

    private func renderDevices(_ session: CloudSession) {
        let (accountCard, accountInner) = panel()
        let top = UIStackView()
        top.axis = .horizontal
        top.alignment = .center
        top.spacing = 10
        let icon = UIImageView(image: UIImage(systemName: "cloud.fill",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 24)))
        icon.tintColor = blue
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let names = UIStackView()
        names.axis = .vertical
        names.spacing = 2
        names.addArrangedSubview(textLabel("GLKVM 国内云", 12, .medium, .secondaryLabel))
        let account = textLabel(session.account, 16, .semibold, dark)
        account.numberOfLines = 1
        account.lineBreakMode = .byTruncatingMiddle
        account.adjustsFontSizeToFitWidth = true
        account.minimumScaleFactor = 0.85
        account.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        names.addArrangedSubview(account)
        let more = UIButton(type: .system)
        more.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)), for: .normal)
        more.accessibilityLabel = "云账号与设备管理"
        more.accessibilityIdentifier = "cloudAccountMenu"
        more.tintColor = blue
        more.widthAnchor.constraint(equalToConstant: 44).isActive = true
        more.heightAnchor.constraint(equalToConstant: 44).isActive = true
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [
            UIAction(title: "设备邀请与绑定", image: UIImage(systemName: "person.badge.plus")) { [weak self] _ in self?.openCloudAction(true) },
            UIAction(title: "其他登录方式", image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in self?.openCloudAction(false) },
            UIAction(title: "退出登录", image: UIImage(systemName: "rectangle.portrait.and.arrow.right"), attributes: .destructive) { [weak self] _ in self?.signOut() }
        ])
        top.addArrangedSubview(icon)
        top.addArrangedSubview(names)
        top.addArrangedSubview(more)
        accountInner.addArrangedSubview(top)
        stack.addArrangedSubview(accountCard)

        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .center
        let title = textLabel("我的设备", 16, .semibold, dark)
        let refresh = linkButton(busy == .list ? "刷新中…" : "刷新") { [weak self] in self?.loadDevices() }
        refresh.accessibilityIdentifier = "cloudRefresh"
        refresh.isEnabled = busy != .list && openingMAC == nil
        header.addArrangedSubview(title)
        header.addArrangedSubview(UIView())
        header.addArrangedSubview(refresh)
        stack.addArrangedSubview(header)

        let red = ThemePalette.danger
        let redBackground = ThemePalette.dangerPale
        if let actionError {
            stack.addArrangedSubview(banner(actionError, color: red, background: redBackground))
        }
        if let listError, !devices.isEmpty {
            stack.addArrangedSubview(errorPanel(listError) { [weak self] in self?.loadDevices() })
        }
        if devices.isEmpty {
            if busy == .list || (!listLoaded && listError == nil) {
                stack.addArrangedSubview(loadingPanel("正在加载设备列表…"))
            } else if let listError {
                stack.addArrangedSubview(errorPanel(listError) { [weak self] in self?.loadDevices() })
            } else {
                stack.addArrangedSubview(emptyPanel())
            }
        } else {
            for device in devices {
                stack.addArrangedSubview(deviceCard(device, opening: openingMAC == device.mac,
                                                    locked: openingMAC != nil || busy == .list))
            }
        }
    }

    private func statusText(_ device: ChinaCloudDevice) -> String {
        switch device.displayStatus {
        case "001": return "在线"
        case "002": return "离线"
        case "003": return "已失效"
        default: return "状态未知"
        }
    }

    private func deviceCard(_ device: ChinaCloudDevice, opening: Bool, locked: Bool) -> UIView {
        let wrap = UIView()
        wrap.layer.shadowColor = ThemePalette.scrim.cgColor
        wrap.layer.shadowOpacity = 0.08
        wrap.layer.shadowRadius = 8
        wrap.layer.shadowOffset = CGSize(width: 0, height: 2)
        let button = UIButton(type: .custom)
        button.backgroundColor = ThemePalette.card
        button.layer.cornerRadius = 16
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = true
        button.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: wrap.topAnchor),
            button.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 92)
        ])
        let panel = UIView()
        let dimmed = !device.isOnline || (locked && !opening)
        let alpha: CGFloat = dimmed ? 0.6 : 1
        panel.backgroundColor = device.isOnline ? ThemePalette.accentPale : ThemePalette.field
        panel.alpha = alpha
        panel.layer.cornerRadius = 12
        panel.layer.cornerCurve = .continuous
        panel.isUserInteractionEnabled = false
        panel.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(panel)
        let icon = UIImageView(image: UIImage(systemName: "desktopcomputer",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .medium)))
        icon.tintColor = device.isOnline ? blue : .systemGray
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(icon)
        let right = UIStackView()
        right.axis = .vertical
        right.spacing = 4
        right.alpha = alpha
        right.isUserInteractionEnabled = false
        right.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(right)
        let top = UIStackView()
        top.axis = .horizontal
        top.alignment = .center
        top.spacing = 7
        let dot = UIView()
        dot.backgroundColor = device.isOnline ? teal : .systemGray3
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        let name = textLabel(device.name.isEmpty ? "未命名设备" : device.name, 16, .semibold, dark)
        name.numberOfLines = 1
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.85
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.lineBreakMode = .byTruncatingTail
        let status = textLabel(opening ? "正在打开…" : statusText(device), 12, .medium,
                               device.isOnline ? teal : .secondaryLabel)
        status.numberOfLines = 1
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
        status.setContentHuggingPriority(.required, for: .horizontal)
        [name, dot, status].forEach { top.addArrangedSubview($0) }
        if opening {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = blue
            spinner.startAnimating()
            top.addArrangedSubview(spinner)
        }
        let ipText = device.deviceIp.isEmpty ? "本地 IP 未知" : "本地 IP \(device.deviceIp)"
        let ip = textLabel(ipText, 13, .regular, .secondaryLabel)
        let details = [device.model, device.version.isEmpty ? "" : "固件 \(device.version)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let model = textLabel(details.isEmpty ? "型号未知" : details, 12, .regular, .secondaryLabel)
        for detail in [ip, model] {
            detail.numberOfLines = 1
            detail.lineBreakMode = .byTruncatingTail
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        [top, ip, model].forEach { right.addArrangedSubview($0) }
        NSLayoutConstraint.activate([
            panel.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            panel.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14),
            panel.widthAnchor.constraint(equalToConstant: 48),
            panel.heightAnchor.constraint(equalToConstant: 48),
            icon.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
            right.leadingAnchor.constraint(equalTo: panel.trailingAnchor, constant: 14),
            right.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14),
            right.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            right.topAnchor.constraint(greaterThanOrEqualTo: button.topAnchor, constant: 12),
            right.bottomAnchor.constraint(lessThanOrEqualTo: button.bottomAnchor, constant: -12)
        ])
        button.isEnabled = device.isOnline && !locked
        button.accessibilityIdentifier = "device_\(device.id)"
        button.accessibilityLabel = "\(name.text ?? "")，\(statusText(device))，\(ipText)"
        button.accessibilityTraits = device.isOnline && !locked ? .button : [.button, .notEnabled]
        let target = device
        button.addAction(UIAction { [weak self] _ in self?.open(target) }, for: .touchUpInside)
        return wrap
    }

    private func submitLogin() {
        let account = (accountField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordField.text ?? ""
        passwordField.remask()
        guard restored, pending == nil, session == nil, busy == .none else { return }
        guard !account.isEmpty, !password.isEmpty else {
            loginError = "请输入账号和密码。"
            render()
            return
        }
        endEditing(true)
        stopTask()
        loginError = nil
        notice = nil
        busy = .login
        let gen = generation
        let rememberOptIn = remember
        pendingPassword = nil
        pendingRemember = false
        Diagnostics.shared.record(.cloudLoginStart)
        render()
        let client = self.client
        task = Task { [weak self] in
            do {
                let result = try await client.login(name: account, password: password)
                guard let self, !Task.isCancelled, self.generation == gen else { return }
                switch result {
                case .authenticated(let token):
                    Diagnostics.shared.record(.cloudLoginSuccess)
                    self.pendingAccount = ""
                    self.accept(CloudSession(account: account, token: token), gen: gen,
                                rememberedPassword: rememberOptIn ? password : nil)
                case .twoFactor(let token, let username, let email):
                    Diagnostics.shared.record(.cloudLoginMFA)
                    self.pending = Pending(token: token, username: username, email: email)
                    self.pendingAccount = account
                    self.pendingPassword = password
                    self.pendingRemember = rememberOptIn
                    self.passwordField.text = nil
                    self.passwordField.remask()
                    self.otpError = nil
                    self.finish(gen)
                }
            } catch {
                guard let self, !Task.isCancelled, self.generation == gen else { return }
                if Self.expired(error) {
                    self.expireSession()
                } else {
                    Diagnostics.shared.record(.cloudLoginError(Self.failureKind(error)))
                    self.loginError = Self.message(error, context: .login)
                    self.finish(gen)
                }
            }
        }
    }

    private func accept(_ new: CloudSession, gen: Int, rememberedPassword: String? = nil) {
        session = new
        pending = nil
        pendingAccount = ""
        pendingPassword = nil
        pendingRemember = false
        devices = []
        listLoaded = false
        listError = nil
        actionError = nil
        loginError = nil
        otpError = nil
        accountField.text = new.account
        passwordField.text = nil
        passwordField.remask()
        otpField.text = nil
        var messages: [String] = []
        do {
            try store.save(new)
            Diagnostics.shared.record(.keychainSessionSave(success: true))
        } catch {
            Diagnostics.shared.record(.keychainSessionSave(success: false))
            messages.append("钥匙串不可用，登录状态仅保留在本次运行中，重新打开 App 需要再次登录。")
        }
        if let rememberedPassword {
            do {
                try credentialStore.saveCloudCredential(account: new.account, password: rememberedPassword)
                remembered = RememberedCredential(account: new.account, password: rememberedPassword)
                remember = true
                Diagnostics.shared.record(.keychainCredentialSave(kind: .cloudPassword, success: true))
            } catch {
                remembered = nil
                remember = false
                Diagnostics.shared.record(.keychainCredentialSave(kind: .cloudPassword, success: false))
                messages.append("已登录，但记住密码保存失败，请稍后重试。")
            }
        } else {
            do {
                try credentialStore.clearCloudCredential()
                remembered = nil
                remember = false
                Diagnostics.shared.record(.keychainCredentialClear(kind: .cloudPassword, success: true))
            } catch {
                Diagnostics.shared.record(.keychainCredentialClear(kind: .cloudPassword, success: false))
                messages.append("已登录，但清除已保存密码失败，请稍后重试。")
            }
        }
        notice = messages.isEmpty ? nil : messages.joined(separator: " ")
        guard gen == generation else { return }
        task = nil
        busy = .none
        render()
        loadDevices()
    }

    private func submitOTP() {
        passwordField.remask()
        guard restored, let pending, busy == .none else { return }
        let code = (otpField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            otpError = "请输入 6 位数字验证码。"
            render()
            return
        }
        let account = pending.username.isEmpty ? pendingAccount : pending.username
        endEditing(true)
        stopTask()
        otpError = nil
        notice = nil
        busy = .otp
        let gen = generation
        Diagnostics.shared.record(.cloudOTPStart)
        render()
        let client = self.client
        let token = pending.token
        let rememberedPassword = pendingRemember ? pendingPassword : nil
        task = Task { [weak self] in
            do {
                let final = try await client.verifyOTP(pendingToken: token, code: code)
                guard let self, !Task.isCancelled, self.generation == gen else { return }
                Diagnostics.shared.record(.cloudOTPSuccess)
                Diagnostics.shared.record(.cloudLoginSuccess)
                self.accept(CloudSession(account: account, token: final), gen: gen,
                            rememberedPassword: rememberedPassword)
            } catch {
                guard let self, !Task.isCancelled, self.generation == gen else { return }
                if Self.expired(error) {
                    self.expireSession()
                } else {
                    Diagnostics.shared.record(.cloudOTPError(Self.failureKind(error)))
                    self.otpError = Self.message(error, context: .login)
                    self.finish(gen)
                }
            }
        }
    }

    private func backToLogin() {
        guard busy != .otp else { return }
        stopTask()
        pending = nil
        pendingAccount = ""
        pendingPassword = nil
        pendingRemember = false
        otpField.text = nil
        passwordField.text = nil
        passwordField.remask()
        otpError = nil
        loginError = nil
        notice = nil
        busy = .none
        render()
    }

    private func loadDevices() {
        guard restored, let session, busy != .login, busy != .otp, openingMAC == nil else { return }
        stopTask()
        let gen = generation
        let token = session.token
        busy = .list
        listError = nil
        actionError = nil
        Diagnostics.shared.record(.cloudDevicesStart)
        render()
        var requestClient = client
        requestClient.token = token
        task = Task { [weak self] in
            do {
                let list = try await requestClient.devices()
                guard let self, !Task.isCancelled, self.generation == gen, self.session?.token == token else { return }
                self.devices = list
                self.listLoaded = true
                self.listError = nil
                Diagnostics.shared.record(.cloudDevicesResult(count: list.count))
                self.finish(gen)
            } catch {
                guard let self, !Task.isCancelled, self.generation == gen, self.session?.token == token else { return }
                if Self.expired(error) {
                    self.expireSession()
                } else {
                    Diagnostics.shared.record(.cloudDevicesError(Self.failureKind(error)))
                    self.listError = Self.message(error, context: .list)
                    self.finish(gen)
                }
            }
        }
    }

    private func open(_ device: ChinaCloudDevice) {
        guard let session, device.isOnline, busy != .login, busy != .otp, busy != .list,
              openingMAC == nil else { return }
        let mac = device.mac.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mac.isEmpty else {
            actionError = "设备信息不完整，无法打开。"
            render()
            return
        }
        stopTask()
        cancelRelayRefresh()
        openedIdentity = nil
        openedMAC = nil
        let gen = generation
        let token = session.token
        var requestClient = client
        requestClient.token = token
        busy = .access(device.mac)
        actionError = nil
        Diagnostics.shared.record(.cloudAccessStart)
        render()
        task = Task { [weak self] in
            do {
                let url = try await requestClient.access(mac: mac)
                guard let self, !Task.isCancelled, self.generation == gen, self.session?.token == token else { return }
                self.task = nil
                self.busy = .none
                self.openedIdentity = DeviceCredentialIdentity.cloud(account: session.account, deviceID: device.id)
                self.openedMAC = mac
                Diagnostics.shared.record(.cloudAccessResult)
                self.render()
                self.onRelay(url)
            } catch {
                guard let self, !Task.isCancelled, self.generation == gen, self.session?.token == token else { return }
                if Self.expired(error) {
                    self.expireSession()
                } else {
                    Diagnostics.shared.record(.cloudAccessError(Self.failureKind(error)))
                    self.actionError = Self.message(error, context: .access)
                    self.finish(gen)
                }
            }
        }
    }

    func cancelRelayRefresh() {
        relayRefreshGeneration += 1
        relayRefreshTask?.cancel()
        relayRefreshTask = nil
    }

    func refreshRelayAccess(expectedOrigin: URL,
                            completion: @escaping (Result<URL, CloudRelayRefreshError>) -> Void) {
        cancelRelayRefresh()
        let refreshGen = relayRefreshGeneration
        guard let session, let mac = openedMAC, !mac.isEmpty,
              let identity = openedIdentity else {
            Diagnostics.shared.record(.cloudAccessRefresh(success: false))
            completion(.failure(.unavailable))
            return
        }
        guard expectedOrigin.scheme?.lowercased() == "https",
              let expectedHost = expectedOrigin.host?.lowercased(), !expectedHost.isEmpty,
              Cloud.allowed(expectedOrigin) else {
            Diagnostics.shared.record(.cloudAccessRefresh(success: false))
            completion(.failure(.unavailable))
            return
        }
        let expectedPort = expectedOrigin.port ?? 443
        let token = session.token
        var requestClient = client
        requestClient.token = token
        relayRefreshTask = Task { [weak self] in
            do {
                let url = try await requestClient.access(mac: mac)
                guard let self else {
                    completion(.failure(.cancelled))
                    return
                }
                guard !Task.isCancelled, self.relayRefreshGeneration == refreshGen,
                      self.session?.token == token, self.openedMAC == mac,
                      self.openedIdentity == identity else {
                    completion(.failure(.cancelled))
                    return
                }
                self.relayRefreshTask = nil
                guard Cloud.allowed(url), url.scheme?.lowercased() == "https",
                      url.host?.lowercased() == expectedHost, (url.port ?? 443) == expectedPort,
                      url.user == nil, url.password == nil else {
                    Diagnostics.shared.record(.cloudAccessRefresh(success: false))
                    completion(.failure(.originChanged))
                    return
                }
                Diagnostics.shared.record(.cloudAccessRefresh(success: true))
                completion(.success(url))
            } catch {
                guard let self else {
                    completion(.failure(.cancelled))
                    return
                }
                guard !Task.isCancelled, self.relayRefreshGeneration == refreshGen,
                      self.session?.token == token, self.openedMAC == mac,
                      self.openedIdentity == identity else {
                    completion(.failure(.cancelled))
                    return
                }
                self.relayRefreshTask = nil
                if Self.expired(error) {
                    Diagnostics.shared.record(.cloudAccessRefresh(success: false))
                    self.expireSession()
                    completion(.failure(.expired))
                } else if let cloud = error as? ChinaCloudError, cloud == .cancelled {
                    completion(.failure(.cancelled))
                } else {
                    Diagnostics.shared.record(.cloudAccessRefresh(success: false))
                    completion(.failure(.failed))
                }
            }
        }
    }

    func signOut() { _ = resetSession(notifyWeb: true, clearCredentials: false) }
    @discardableResult func forgetSession() -> Bool { resetSession(notifyWeb: false, clearCredentials: true) }

    private func resetSession(notifyWeb: Bool, clearCredentials: Bool) -> Bool {
        stopTask()
        cancelRelayRefresh()
        session = nil
        pending = nil
        pendingAccount = ""
        pendingPassword = nil
        pendingRemember = false
        devices = []
        restored = true
        listLoaded = false
        loginError = nil
        otpError = nil
        listError = nil
        actionError = nil
        notice = nil
        busy = .none
        accountField.text = nil
        passwordField.text = nil
        passwordField.remask()
        otpField.text = nil
        openedIdentity = nil
        openedMAC = nil
        var cleared = true
        do {
            try store.clear()
            Diagnostics.shared.record(.keychainSessionClear(success: true))
        } catch {
            cleared = false
            Diagnostics.shared.record(.keychainSessionClear(success: false))
            notice = "无法清除钥匙串中的登录信息，请稍后重试。"
        }
        if clearCredentials {
            do {
                try credentialStore.clearAllCredentials()
                remembered = nil
                remember = false
                rememberSwitch.isOn = false
                Diagnostics.shared.record(.keychainClearAll(success: true))
            } catch {
                cleared = false
                Diagnostics.shared.record(.keychainClearAll(success: false))
                notice = notice ?? "无法清除钥匙串中的已保存密码，请稍后重试。"
            }
        } else {
            fillRememberedForm()
        }
        render()
        if notifyWeb {
            Diagnostics.shared.record(.cloudLogout)
            onLogoutWeb()
        }
        return cleared
    }

    private func expireSession() {
        stopTask()
        cancelRelayRefresh()
        session = nil
        pending = nil
        pendingAccount = ""
        pendingPassword = nil
        pendingRemember = false
        devices = []
        listLoaded = false
        loginError = nil
        otpError = nil
        listError = nil
        actionError = nil
        busy = .none
        accountField.text = nil
        passwordField.text = nil
        passwordField.remask()
        otpField.text = nil
        do {
            try store.clear()
            Diagnostics.shared.record(.keychainSessionClear(success: true))
        } catch {
            Diagnostics.shared.record(.keychainSessionClear(success: false))
        }
        openedIdentity = nil
        openedMAC = nil
        fillRememberedForm()
        Diagnostics.shared.record(.cloudSessionExpired)
        notice = "登录已过期，请重新登录。"
        render()
        onLogoutWeb()
    }

    private func rememberChanged() {
        remember = rememberSwitch.isOn
        Diagnostics.shared.record(.cloudRememberOptIn(remember))
        if !remember {
            do {
                try credentialStore.clearCloudCredential()
                remembered = nil
                Diagnostics.shared.record(.keychainCredentialClear(kind: .cloudPassword, success: true))
            } catch {
                remember = true
                rememberSwitch.isOn = true
                Diagnostics.shared.record(.keychainCredentialClear(kind: .cloudPassword, success: false))
                loginError = "无法删除已保存的密码，请稍后重试。"
                render()
            }
        }
    }

    private static func failureKind(_ error: Error) -> DiagnosticFailure {
        guard let cloud = error as? ChinaCloudError else { return .unknown }
        switch cloud {
        case .offline: return .offline
        case .network: return .network
        case .server: return .server
        case .cancelled: return .cancelled
        case .sessionExpired: return .sessionExpired
        case .captcha: return .captcha
        case .rejected(_): return .rejected
        case .invalidRequest: return .invalidRequest
        case .invalidResponse: return .invalidResponse
        case .invalidRelay: return .invalidRelay
        case .crypto: return .crypto
        }
    }

    private func accountEdited() {
        guard let remembered else { return }
        let next = (accountField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if next != remembered.account {
            passwordField.text = nil
        }
    }

    private func stopTask() {
        generation += 1
        task?.cancel()
        task = nil
        busy = .none
    }

    private func finish(_ gen: Int) {
        guard gen == generation else { return }
        task = nil
        busy = .none
        render()
    }

    private static func expired(_ error: Error) -> Bool {
        guard let cloud = error as? ChinaCloudError else { return false }
        return cloud == .sessionExpired
    }

    private enum FailureContext { case login, list, access }

    private static func message(_ error: Error, context: FailureContext = .login) -> String {
        guard let cloud = error as? ChinaCloudError else { return "操作失败，请稍后重试。" }
        switch cloud {
        case .offline: return "网络不可用，请检查网络连接后重试。"
        case .network: return "无法连接国内云，请稍后重试。"
        case .server: return "国内云服务暂时不可用，请稍后重试。"
        case .cancelled: return "请求已取消，请重试。"
        case .sessionExpired: return "登录已过期，请重新登录。"
        case .captcha: return "需要完成图形验证码，请使用网页版（备用）登录。"
        case .rejected(let code):
            switch context {
            case .login:
                return "账号、密码或验证码不正确，请检查后重试。"
            case .list, .access:
                switch code {
                case 10000005: return "设备当前离线（代码 10000005），请检查设备电源和网络。"
                case 10000003: return "没有该设备的访问权限（代码 10000003）。"
                default: return "国内云服务返回错误（代码 \(code)），请稍后重试。"
                }
            }
        case .invalidRequest: return "请检查输入内容后重试。"
        case .invalidResponse: return "国内云返回了无法识别的数据，请稍后重试。"
        case .invalidRelay: return "设备中继地址无效或不受信任，已停止打开。"
        case .crypto: return "登录加密组件不可用，无法发送密码。"
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === accountField {
            passwordField.becomeFirstResponder()
        } else if textField === passwordField {
            submitLogin()
        }
        return false
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        if textField === otpField {
            let current = textField.text ?? ""
            guard let range = Range(range, in: current) else { return false }
            let next = current.replacingCharacters(in: range, with: string)
            return next.count <= 6 && next.allSatisfy({ $0.isASCII && $0.isNumber })
        }
        if textField === accountField, let remembered {
            let current = textField.text ?? ""
            guard let range = Range(range, in: current) else { return true }
            let next = current.replacingCharacters(in: range, with: string)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if next != remembered.account {
                passwordField.text = nil
            }
        }
        return true
    }
}
