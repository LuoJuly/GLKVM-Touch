import Foundation
import Security
import UIKit
import WebKit

struct RememberedCredential: Codable, Equatable {
    let account: String
    let password: String
}

enum CredentialStoreError: Error, Equatable {
    case keychain(OSStatus)
}

protocol CredentialStore {
    func loadCloudCredential() throws -> RememberedCredential?
    func saveCloudCredential(account: String, password: String) throws
    func clearCloudCredential() throws
    func loadDevicePassword(key: String) throws -> String?
    func saveDevicePassword(key: String, password: String) throws
    func clearDevicePassword(key: String) throws
    func clearAllCredentials() throws
}

struct KeychainCredentialStore: CredentialStore {
    private let cloudService = "io.github.luojuly.GLKVMTouch.cloud.password"
    private let cloudAccount = "remembered"
    private let deviceService = "io.github.luojuly.GLKVMTouch.device.password"

    func loadCloudCredential() throws -> RememberedCredential? {
        guard let data = try read(service: cloudService, account: cloudAccount) else { return nil }
        guard let value = try? JSONDecoder().decode(RememberedCredential.self, from: data),
              !value.account.isEmpty, !value.password.isEmpty else {
            throw CredentialStoreError.keychain(errSecDecode)
        }
        return value
    }

    func saveCloudCredential(account: String, password: String) throws {
        guard !account.isEmpty, !password.isEmpty else { throw CredentialStoreError.keychain(errSecParam) }
        let data = try JSONEncoder().encode(RememberedCredential(account: account, password: password))
        try write(data, service: cloudService, account: cloudAccount)
    }

    func clearCloudCredential() throws {
        try delete(service: cloudService, account: cloudAccount)
    }

    func loadDevicePassword(key: String) throws -> String? {
        guard !key.isEmpty else { return nil }
        guard let data = try read(service: deviceService, account: key) else { return nil }
        guard let password = String(data: data, encoding: .utf8), !password.isEmpty else {
            throw CredentialStoreError.keychain(errSecDecode)
        }
        return password
    }

    func saveDevicePassword(key: String, password: String) throws {
        guard !key.isEmpty, !password.isEmpty else { throw CredentialStoreError.keychain(errSecParam) }
        try write(Data(password.utf8), service: deviceService, account: key)
    }

    func clearDevicePassword(key: String) throws {
        guard !key.isEmpty else { throw CredentialStoreError.keychain(errSecParam) }
        try delete(service: deviceService, account: key)
    }

    func clearAllCredentials() throws {
        var first: Error?
        do { try delete(service: cloudService, account: nil) } catch { first = error }
        do { try delete(service: deviceService, account: nil) } catch { first = first ?? error }
        if let first { throw first }
    }

    private func baseQuery(service: String, account: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    private func read(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CredentialStoreError.keychain(status)
        }
        return data
    }

    private func write(_ data: Data, service: String, account: String) throws {
        let query = baseQuery(service: service, account: account)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw CredentialStoreError.keychain(update) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrSynchronizable as String] = kCFBooleanFalse
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw CredentialStoreError.keychain(added) }
    }

    private func delete(service: String, account: String?) throws {
        let query = baseQuery(service: service, account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychain(status)
        }
    }
}

struct DeviceCredentialIdentity: Equatable {
    let storageKey: String
    let label: String

    static func cloud(account: String, deviceID: String) -> DeviceCredentialIdentity {
        let normalizedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedDevice = deviceID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return DeviceCredentialIdentity(
            storageKey: "cloud|\(normalizedAccount)|\(normalizedDevice)",
            label: "\(account) · \(deviceID)"
        )
    }

    static func local(url: URL) -> DeviceCredentialIdentity? {
        guard let origin = AdminPasswordFill.originString(url), let host = url.host else { return nil }
        let port = url.port ?? 443
        return DeviceCredentialIdentity(storageKey: "local|\(origin)", label: "\(host):\(port)")
    }
}

final class PasswordRevealButton: UIButton {
    static let preferredSize = CGSize(width: 82, height: 44)
    override var intrinsicContentSize: CGSize { Self.preferredSize }
}

final class SecurePasswordField: UITextField {
    private static let revealColor = ThemePalette.accent
    private let eye = PasswordRevealButton(type: .custom)
    private(set) var revealed = false

    override var placeholder: String? {
        get { super.placeholder }
        set {
            super.placeholder = newValue
            if let newValue {
                super.attributedPlaceholder = NSAttributedString(
                    string: newValue,
                    attributes: [.foregroundColor: ThemePalette.secondaryText])
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isSecureTextEntry = true
        eye.frame = CGRect(origin: .zero, size: PasswordRevealButton.preferredSize)
        eye.accessibilityIdentifier = "passwordEye"
        eye.accessibilityLabel = "显示密码"
        eye.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        eye.titleLabel?.lineBreakMode = .byClipping
        eye.setTitleColor(Self.revealColor, for: .normal)
        eye.setTitleColor(Self.revealColor.withAlphaComponent(0.55), for: .highlighted)
        eye.tintColor = Self.revealColor
        eye.backgroundColor = Self.revealColor.withAlphaComponent(0.09)
        eye.layer.cornerRadius = 10
        eye.layer.cornerCurve = .continuous
        eye.layer.borderWidth = 0.7
        eye.layer.borderColor = Self.revealColor.withAlphaComponent(0.28)
            .resolvedColor(with: traitCollection).cgColor
        eye.contentEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        eye.imageEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 3)
        eye.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: 0)
        eye.addTarget(self, action: #selector(toggleRevealed), for: .touchUpInside)
        rightView = eye
        rightViewMode = .always
        updateEye()
        NotificationCenter.default.addObserver(self, selector: #selector(resignRemask),
            name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        eye.layer.borderColor = Self.revealColor.withAlphaComponent(0.28)
            .resolvedColor(with: traitCollection).cgColor
    }

    private func fieldTextRect(_ bounds: CGRect) -> CGRect {
        let right = rightViewRect(forBounds: bounds)
        let leftInset = leftView?.bounds.width ?? 0
        let rightEdge = max(bounds.minX + leftInset, right.minX - 6)
        return CGRect(x: bounds.minX + leftInset, y: bounds.minY,
                      width: max(0, rightEdge - bounds.minX - leftInset), height: bounds.height)
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect { fieldTextRect(bounds) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { fieldTextRect(bounds) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { fieldTextRect(bounds) }

    override func rightViewRect(forBounds bounds: CGRect) -> CGRect {
        let size = PasswordRevealButton.preferredSize
        let height = min(size.height, max(28, bounds.height - 6))
        return CGRect(x: bounds.maxX - size.width - 4, y: bounds.midY - height / 2,
                      width: size.width, height: height)
    }

    func setRevealed(_ value: Bool) {
        guard value != revealed else { return }
        let range = selectedTextRange
        let offsets = range.map {
            (offset(from: beginningOfDocument, to: $0.start),
             offset(from: beginningOfDocument, to: $0.end))
        }
        let current = text
        revealed = value
        isSecureTextEntry = !value
        if let current { text = current }
        if let offsets,
           let start = position(from: beginningOfDocument, offset: offsets.0),
           let end = position(from: beginningOfDocument, offset: offsets.1) {
            selectedTextRange = textRange(from: start, to: end)
        }
        updateEye()
    }

    func remask() { setRevealed(false) }

    @objc private func toggleRevealed() { setRevealed(!revealed) }
    @objc private func resignRemask() { remask() }

    private func updateEye() {
        eye.setTitle(revealed ? "隐藏" : "显示", for: .normal)
        eye.setImage(UIImage(systemName: revealed ? "eye.slash" : "eye"), for: .normal)
        eye.accessibilityLabel = revealed ? "隐藏密码" : "显示密码"
        eye.accessibilityValue = revealed ? "隐藏" : "显示"
        eye.invalidateIntrinsicContentSize()
    }
}

enum AdminPasswordFill {
    static let originScript = """
    const expected = new URL(expectedOrigin);
    if (location.protocol !== 'https:' || location.protocol !== expected.protocol ||
        location.hostname.toLowerCase() !== expected.hostname.toLowerCase() ||
        (location.port ? Number(location.port) : 443) !== (expected.port ? Number(expected.port) : 443)) {
      return {ok:false, reason:'origin'};
    }
    if (document.hidden || document.visibilityState === 'hidden' || !document.documentElement) {
      return {ok:false, reason:'document'};
    }
    """
    static let domScript = """
    if (document.hidden || document.visibilityState === 'hidden') {
      return {ok:false, reason:'document'};
    }
    const all = Array.from(document.querySelectorAll('input[type="password"]'));
    if (all.length === 0) return {ok:false, reason:'missing'};
    if (all.length !== 1) return {ok:false, reason:'ambiguous'};
    const field = all[0];
    function visible(el) {
      if (!el.isConnected || el.disabled || el.readOnly) return false;
      for (let node = el; node; node = node.parentElement) {
        const style = getComputedStyle(node);
        if (node.hidden || (node.getAttribute && node.getAttribute('aria-hidden') === 'true') ||
            style.display === 'none' || style.visibility === 'hidden' ||
            style.visibility === 'collapse' || parseFloat(style.opacity) <= 0) return false;
      }
      const rect = el.getBoundingClientRect();
      if (rect.width < 8 || rect.height < 8) return false;
      const root = document.documentElement;
      const vw = Math.max(0, root ? root.clientWidth : 0) || window.innerWidth || 0;
      const vh = Math.max(0, root ? root.clientHeight : 0) || window.innerHeight || 0;
      if (vw <= 0 || vh <= 0) return false;
      const left = Math.max(rect.left, 0), top = Math.max(rect.top, 0);
      const right = Math.min(rect.right, vw), bottom = Math.min(rect.bottom, vh);
      return right - left >= 8 && bottom - top >= 8;
    }
    if (!visible(field)) return {ok:false, reason:'missing'};
    if (field.type !== 'password') return {ok:false, reason:'form'};
    const form = field.form;
    if (form) {
      const action = form.getAttribute('action');
      if (action) {
        let targetOrigin;
        if (typeof expectedOrigin !== 'undefined') {
          try { targetOrigin = new URL(expectedOrigin).origin; }
          catch (e) { return {ok:false, reason:'form'}; }
        } else {
          targetOrigin = location.origin;
        }
        try {
          const target = new URL(action, document.baseURI);
          if (target.protocol !== 'https:' || target.origin !== targetOrigin) {
            return {ok:false, reason:'form'};
          }
        } catch (e) {
          return {ok:false, reason:'form'};
        }
      }
      if (Array.from(form.querySelectorAll('input[type="password"]')).length !== 1) {
        return {ok:false, reason:'ambiguous'};
      }
    }
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    setter.call(field, password);
    field.dispatchEvent(new Event('input', {bubbles:true}));
    field.dispatchEvent(new Event('change', {bubbles:true}));
    field.focus({preventScroll:true});
    return {ok:true};
    """
    static var script: String { originScript + "\n" + domScript }

    static func originString(_ url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port ?? 443
        guard port > 0, port <= 65535 else { return nil }
        return "https://\(host):\(port)"
    }

    static func validate(url: URL?, expectedOrigin: String?, practice: Bool,
                         isLoading: Bool, active: Bool) -> String? {
        guard !practice else { return "离线练习不支持填入登录页。" }
        guard active else { return "控制台已关闭。" }
        guard !isLoading else { return "登录页仍在加载，请稍候重试。" }
        guard let expectedOrigin, let url, let origin = originString(url), origin == expectedOrigin else {
            return "当前页面不是受信任的设备 HTTPS 来源，无法填入密码。"
        }
        return nil
    }

    static func outcome(reason: String?) -> ConsoleFillOutcome {
        switch reason {
        case nil: return .success
        case "origin": return .origin
        case "document": return .document
        case "missing": return .missing
        case "ambiguous": return .ambiguous
        case "form": return .form
        default: return .failed
        }
    }

    static func run(web: WKWebView, expectedOrigin: String, password: String,
                    completion: @escaping (String?) -> Void) {
        web.callAsyncJavaScript(script,
            arguments: ["password": password, "expectedOrigin": expectedOrigin],
            in: nil, in: .defaultClient) { result in
            let error: String?
            switch result {
            case .success(let value):
                let body = value as? [String: Any]
                if body?["ok"] as? Bool == true {
                    error = nil
                    Diagnostics.shared.record(.consoleAdminFill(.success))
                } else {
                    let reason = body?["reason"] as? String
                    error = message(reason: reason)
                    Diagnostics.shared.record(.consoleAdminFill(outcome(reason: reason)))
                }
            case .failure:
                error = message(reason: "failed")
                Diagnostics.shared.record(.consoleAdminFill(.failed))
            }
            DispatchQueue.main.async { completion(error) }
        }
    }

    static func message(reason: String?) -> String {
        switch reason {
        case "origin":
            return "页面来源已变化，已停止填入。请确认仍位于受信任的设备 HTTPS 页面。"
        case "document":
            return "页面当前不可见或尚未就绪，请保持控制台在前台后重试。"
        case "missing":
            return "未找到可见且可用的设备登录密码框。"
        case "ambiguous", "form":
            return "页面存在多个或不确定的密码框，已停止填入。请手动输入。"
        default:
            return "无法填入登录页，请确认设备登录页已完全加载后重试。"
        }
    }
}

protocol AdminPasswordFilling {
    func fillAdminPassword(_ password: String, completion: @escaping (String?) -> Void)
}

final class AdminPasswordSheet: UIViewController {
    enum Purpose {
        case fillLoginPage, nativeWebRTC
    }
    let identity: DeviceCredentialIdentity
    let purpose: Purpose
    var onCancel: (() -> Void)?
    var onFallback: (() -> Void)?
    private let store: CredentialStore
    private let filler: AdminPasswordFilling
    private let defaults: UserDefaults
    private let passwordField = SecurePasswordField()
    private let rememberSwitch = UISwitch()
    private let forgetButton = UIButton(type: .system)
    private let fillButton = UIButton(type: .system)
    private let messageLabel = UILabel()
    private let transportPicker = UISegmentedControl(items: ["自动", "H.264", "WebRTC", "WebKit"])
    private let passwordSection = UIStackView()
    private let transportDescriptionLabel = UILabel()
    private let securityLabel = UILabel()
    private var hasSaved = false
    private var pending = false
    private var didLoadSaved = false
    static let webKitDefaultsKey = "adminTransportWebKit"

    init(identity: DeviceCredentialIdentity, store: CredentialStore = KeychainCredentialStore(),
         filler: AdminPasswordFilling, purpose: Purpose = .fillLoginPage,
         defaults: UserDefaults = .standard) {
        self.identity = identity
        self.store = store
        self.filler = filler
        self.purpose = purpose
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let paper = ThemePalette.background
        let dark = ThemePalette.text
        let blue = ThemePalette.accent
        view.backgroundColor = paper
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .onDrag
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])

        let iconWrap = UIView()
        iconWrap.backgroundColor = ThemePalette.accentPale
        iconWrap.layer.cornerRadius = 12
        iconWrap.layer.cornerCurve = .continuous
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: "lock.shield.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)))
        icon.tintColor = blue
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.addSubview(icon)
        NSLayoutConstraint.activate([
            iconWrap.widthAnchor.constraint(equalToConstant: 42),
            iconWrap.heightAnchor.constraint(equalToConstant: 42),
            icon.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor)
        ])
        let titleLabel = textLabel("设备登录", 22, .bold, dark)
        let identityLabel = textLabel(identity.label, 12, .regular, .secondaryLabel)
        let titleColumn = UIStackView(arrangedSubviews: [titleLabel, identityLabel])
        titleColumn.axis = .vertical
        titleColumn.spacing = 2
        let close = action("xmark.circle.fill", "关闭") { [weak self] in self?.cancelTapped() }
        close.configuration?.baseForegroundColor = dark
        close.backgroundColor = ThemePalette.field
        close.layer.cornerRadius = 22
        close.layer.cornerCurve = .circular
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        close.heightAnchor.constraint(equalToConstant: 44).isActive = true
        close.accessibilityIdentifier = "adminClose"
        let header = UIStackView(arrangedSubviews: [iconWrap, titleColumn, UIView(), close])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 10
        stack.addArrangedSubview(header)

        let card = UIView()
        card.backgroundColor = ThemePalette.card
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = ThemePalette.scrim.cgColor
        card.layer.shadowOpacity = 0.06
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
        let inner = UIStackView()
        inner.axis = .vertical
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16)
        ])
        stack.addArrangedSubview(card)

        if purpose == .nativeWebRTC {
            inner.addArrangedSubview(textLabel("视频传输", 14, .semibold, dark))
            let useWebKit = defaults.bool(forKey: Self.webKitDefaultsKey)
            transportPicker.selectedSegmentIndex = useWebKit ? 3 : NativeTransportPreference.load(from: defaults).segmentIndex
            transportPicker.accessibilityIdentifier = "adminTransport"
            transportPicker.accessibilityLabel = "视频传输"
            transportPicker.apportionsSegmentWidthsByContent = false
            transportPicker.heightAnchor.constraint(equalToConstant: 36).isActive = true
            transportPicker.selectedSegmentTintColor = ThemePalette.card
            transportPicker.backgroundColor = ThemePalette.field
            transportPicker.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 11, weight: .medium),
                                                    .foregroundColor: ThemePalette.text], for: .normal)
            transportPicker.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                                                    .foregroundColor: ThemePalette.accent], for: .selected)
            transportPicker.addAction(UIAction { [weak self] _ in self?.transportChanged() },
                                      for: .valueChanged)
            inner.addArrangedSubview(transportPicker)
            transportDescriptionLabel.font = .systemFont(ofSize: 12, weight: .regular)
            transportDescriptionLabel.textColor = ThemePalette.secondaryText
            transportDescriptionLabel.numberOfLines = 0
            inner.addArrangedSubview(transportDescriptionLabel)
        } else {
            transportPicker.isHidden = true
        }
        passwordSection.axis = .vertical
        passwordSection.spacing = 10
        passwordSection.addArrangedSubview(textLabel("设备管理员密码", 14, .semibold, dark))
        passwordField.placeholder = "设备管理员密码（用户 admin）"
        passwordField.textContentType = .password
        passwordField.accessibilityIdentifier = "adminPassword"
        passwordField.backgroundColor = ThemePalette.field
        passwordField.textColor = ThemePalette.text
        passwordField.font = .systemFont(ofSize: 16)
        passwordField.borderStyle = .none
        passwordField.layer.cornerRadius = 12
        passwordField.layer.cornerCurve = .continuous
        passwordField.heightAnchor.constraint(equalToConstant: 50).isActive = true
        passwordField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        passwordField.leftViewMode = .always
        passwordField.autocorrectionType = .no
        passwordField.autocapitalizationType = .none
        passwordField.spellCheckingType = .no
        passwordSection.addArrangedSubview(passwordField)

        rememberSwitch.onTintColor = blue
        rememberSwitch.accessibilityIdentifier = "adminRemember"
        rememberSwitch.addAction(UIAction { [weak self] _ in self?.rememberChanged() }, for: .valueChanged)
        let rememberLabel = textLabel("记住密码", 14, .medium, dark)
        let rememberRow = UIStackView(arrangedSubviews: [rememberLabel, UIView(), rememberSwitch])
        rememberRow.axis = .horizontal
        rememberRow.alignment = .center
        passwordSection.addArrangedSubview(rememberRow)

        forgetButton.setTitle("忘记已保存密码", for: .normal)
        forgetButton.setTitleColor(.systemRed, for: .normal)
        forgetButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        forgetButton.contentHorizontalAlignment = .leading
        forgetButton.accessibilityIdentifier = "adminForget"
        forgetButton.addAction(UIAction { [weak self] _ in self?.forgetSaved() }, for: .touchUpInside)
        passwordSection.addArrangedSubview(forgetButton)
        inner.addArrangedSubview(passwordSection)

        messageLabel.font = .systemFont(ofSize: 13, weight: .medium)
        messageLabel.textColor = ThemePalette.danger
        messageLabel.numberOfLines = 0
        messageLabel.isHidden = true
        messageLabel.accessibilityIdentifier = "adminMessage"
        inner.addArrangedSubview(messageLabel)

        var config = UIButton.Configuration.filled()
        config.title = purpose == .nativeWebRTC ? "连接并登录" : "填入登录页"
        config.baseBackgroundColor = blue
        config.baseForegroundColor = .white
        config.cornerStyle = .large
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var copy = incoming
            copy.font = .systemFont(ofSize: 16, weight: .semibold)
            return copy
        }
        fillButton.configuration = config
        fillButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        fillButton.accessibilityIdentifier = "adminFill"
        fillButton.addAction(UIAction { [weak self] _ in self?.fillTapped() }, for: .touchUpInside)
        inner.setCustomSpacing(12, after: messageLabel)
        inner.addArrangedSubview(fillButton)

        securityLabel.font = .systemFont(ofSize: 12, weight: .regular)
        securityLabel.textColor = ThemePalette.secondaryText
        securityLabel.numberOfLines = 0
        securityLabel.text = purpose == .nativeWebRTC
            ? "仅用于向当前受信任设备（用户 admin）登录并建立原生视频与输入会话；密码只保存在本机钥匙串，离开前台会重新隐藏。"
            : "仅用于显式填入当前设备登录页，不读取网页中的密码；离开前台会重新隐藏。"
        stack.addArrangedSubview(securityLabel)

        NotificationCenter.default.addObserver(self, selector: #selector(remask),
            name: UIApplication.willResignActiveNotification, object: nil)
        if purpose == .nativeWebRTC {
            applyTransportSelection()
        } else {
            loadSaved()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        passwordField.remask()
    }

    @objc private func remask() { passwordField.remask() }

    private func cancelTapped() {
        let callback = onCancel
        dismiss(animated: true) { callback?() }
    }

    private var isWebKitSelected: Bool {
        purpose == .nativeWebRTC && transportPicker.selectedSegmentIndex == 3
    }

    private func fallbackTapped() {
        guard !pending else { return }
        if purpose == .nativeWebRTC { defaults.set(true, forKey: Self.webKitDefaultsKey) }
        passwordField.remask()
        let callback = onFallback
        dismiss(animated: true) { callback?() }
    }

    private func transportChanged() {
        guard purpose == .nativeWebRTC, !pending else { return }
        let index = transportPicker.selectedSegmentIndex
        if index == 3 {
            defaults.set(true, forKey: Self.webKitDefaultsKey)
        } else {
            defaults.set(false, forKey: Self.webKitDefaultsKey)
            NativeTransportPreference(segmentIndex: index)?.save(to: defaults)
        }
        showMessage("")
        applyTransportSelection()
    }

    private func setFillTitle(_ title: String) {
        guard var config = fillButton.configuration else {
            fillButton.setTitle(title, for: .normal)
            return
        }
        config.title = title
        fillButton.configuration = config
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded, purpose == .nativeWebRTC else { return }
        applyTransportSelection()
    }

    private func applyTransportSelection() {
        guard purpose == .nativeWebRTC else { return }
        let web = isWebKitSelected
        if !web && !didLoadSaved { loadSaved() }
        passwordSection.isHidden = web
        passwordSection.isUserInteractionEnabled = !web
        passwordField.isEnabled = !web
        rememberSwitch.isEnabled = !web
        forgetButton.isEnabled = !web && hasSaved
        forgetButton.isHidden = !hasSaved
        passwordField.remask()
        if web {
            view.endEditing(true)
            messageLabel.text = ""
            messageLabel.isHidden = true
            fillButton.isEnabled = !pending
            setFillTitle("打开网页版")
            transportDescriptionLabel.text = "只打开设备网页，不会自动填入或提交管理员密码。"
            securityLabel.text = "只打开设备网页；不会读取或修改钥匙串，也不会提交管理员密码。"
        } else {
            fillButton.isEnabled = !pending
            setFillTitle("连接并登录")
            transportDescriptionLabel.text = "自动优先使用 H.264，失败时尝试 WebRTC。"
            securityLabel.text = "仅用于向当前受信任设备（用户 admin）登录并建立原生视频与输入会话；密码只保存在本机钥匙串，离开前台会重新隐藏。"
        }
    }

    private func showMessage(_ text: String) {
        messageLabel.text = text
        messageLabel.isHidden = text.isEmpty
    }

    private func loadSaved() {
        guard !didLoadSaved else { return }
        didLoadSaved = true
        do {
            if let saved = try store.loadDevicePassword(key: identity.storageKey) {
                passwordField.text = saved
                passwordField.remask()
                rememberSwitch.isOn = true
                hasSaved = true
            } else {
                rememberSwitch.isOn = false
                hasSaved = false
            }
            Diagnostics.shared.record(.keychainCredentialLoad(kind: .devicePassword, success: true))
        } catch {
            rememberSwitch.isOn = false
            hasSaved = false
            Diagnostics.shared.record(.keychainCredentialLoad(kind: .devicePassword, success: false))
            showMessage("无法读取钥匙串中的已保存密码，请重新输入。")
        }
        forgetButton.isEnabled = hasSaved
        forgetButton.isHidden = !hasSaved
    }

    private func rememberChanged() {
        if !rememberSwitch.isOn, hasSaved {
            do {
                try store.clearDevicePassword(key: identity.storageKey)
                hasSaved = false
                forgetButton.isEnabled = false
                forgetButton.isHidden = true
                Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: true))
                showMessage("已关闭记住密码并删除保存的密码。")
            } catch {
                rememberSwitch.isOn = true
                Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: false))
                showMessage("无法删除已保存的密码，请稍后重试。")
            }
        }
    }

    private func forgetSaved() {
        do {
            try store.clearDevicePassword(key: identity.storageKey)
            hasSaved = false
            rememberSwitch.isOn = false
            forgetButton.isEnabled = false
            forgetButton.isHidden = true
            passwordField.text = nil
            passwordField.remask()
            Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: true))
            showMessage("已删除保存的密码。")
        } catch {
            Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: false))
            showMessage("无法删除已保存的密码，请稍后重试。")
        }
    }

    private func fillTapped() {
        guard !pending else { return }
        if purpose == .nativeWebRTC, isWebKitSelected {
            passwordField.remask()
            fallbackTapped()
            return
        }
        if purpose == .nativeWebRTC { transportChanged() }
        let password = passwordField.text ?? ""
        passwordField.remask()
        guard !password.isEmpty else {
            showMessage("请输入设备管理员密码。")
            return
        }
        pending = true
        fillButton.isEnabled = false
        if purpose == .nativeWebRTC { transportPicker.isEnabled = false }
        filler.fillAdminPassword(password) { [weak self] error in
            guard let self else { return }
            DispatchQueue.main.async {
                self.pending = false
                self.fillButton.isEnabled = true
                if self.purpose == .nativeWebRTC { self.transportPicker.isEnabled = true }
                if let error {
                    self.showMessage(error)
                    return
                }
                if self.rememberSwitch.isOn {
                    do {
                        try self.store.saveDevicePassword(key: self.identity.storageKey, password: password)
                        self.hasSaved = true
                        self.forgetButton.isEnabled = true
                        self.forgetButton.isHidden = false
                        Diagnostics.shared.record(.keychainCredentialSave(kind: .devicePassword, success: true))
                    } catch {
                        Diagnostics.shared.record(.keychainCredentialSave(kind: .devicePassword, success: false))
                        self.showMessage("密码已填入登录页，但保存到钥匙串失败，请稍后重试。")
                        return
                    }
                } else if self.hasSaved {
                    do {
                        try self.store.clearDevicePassword(key: self.identity.storageKey)
                        self.hasSaved = false
                        self.forgetButton.isEnabled = false
                        self.forgetButton.isHidden = true
                        Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: true))
                    } catch {
                        Diagnostics.shared.record(.keychainCredentialClear(kind: .devicePassword, success: false))
                        self.showMessage("密码已填入登录页，但删除旧密码失败，请稍后重试。")
                        return
                    }
                }
                self.passwordField.remask()
                self.dismiss(animated: true)
            }
        }
    }
}
