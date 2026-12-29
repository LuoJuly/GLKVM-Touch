import UIKit
import LocalAuthentication

/// Automatic authentication happens once per foreground entry. A cancelled system
/// prompt also reactivates the scene, so only an explicit retry may start another.
enum AppAccessState: Equatable {
    case open, locked, checking, retry

    init(enabled: Bool) { self = enabled ? .locked : .open }

    mutating func begin(manual: Bool) -> Bool {
        guard self == .locked || (self == .retry && manual) else { return false }
        self = .checking
        return true
    }

    mutating func finish(success: Bool) {
        guard self == .checking else { return }
        self = success ? .open : .retry
    }
}

@MainActor
final class AppAccess {
    private static let preference = "requireDeviceOwnerAuthentication"
    private static weak var foreground: AppAccess?
    private static var backgroundCount = 0
    private weak var window: UIWindow?
    private var desktop: Desktop? { window?.rootViewController as? Desktop }
    private var cover: UIWindow?
    private var context: LAContext?
    private var state = AppAccessState(enabled: false)
    private var notice: String?
    private var enabled: Bool { UserDefaults.standard.bool(forKey: Self.preference) }
    private var active: Bool { window?.windowScene?.activationState == .foregroundActive }

    func attach(_ window: UIWindow) {
        self.window = window
        desktop?.configureLock = { [weak self] in self?.configure() }
        lockIfNeeded()
    }

    func lockIfNeeded() {
        if Self.foreground === self {
            Self.foreground = nil
            Self.backgroundCount += 1
        }
        context?.invalidate()
        context = nil
        notice = nil
        state = AppAccessState(enabled: enabled)
        guard enabled, let window, let scene = window.windowScene else { return }
        window.endEditing(true)
        // Cover the whole scene, including any sheets above Desktop. Hide the
        // original window from touch, keyboard and accessibility while locked.
        if cover == nil {
            let screen = AppLockScreen()
            screen.retry = { [weak self] in self?.unlock(manual: true) }
            let shield = UIWindow(windowScene: scene)
            shield.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
            shield.overrideUserInterfaceStyle = window.overrideUserInterfaceStyle
            shield.rootViewController = screen
            shield.backgroundColor = ThemePalette.background
            cover = shield
            shield.makeKeyAndVisible()
        }
        window.isUserInteractionEnabled = false
        window.accessibilityElementsHidden = true
        window.alpha = 0
        updateCover("请验证身份以继续")
    }

    func activate() {
        guard active else { return }
        Self.foreground = self
        guard context == nil else { return }
        if state != .open { unlock(manual: false); return }
        if let cover {
            window?.alpha = 1
            window?.isUserInteractionEnabled = true
            window?.accessibilityElementsHidden = false
            cover.isHidden = true
            self.cover = nil
            window?.makeKey()
        }
        desktop?.sceneActive()
        if let notice, let desktop, desktop.presentedViewController == nil {
            self.notice = nil
            let alert = UIAlertController(title: notice, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            desktop.present(alert, animated: true)
        }
    }

    private func updateCover(_ text: String) {
        (cover?.rootViewController as? AppLockScreen)?.update(text, checking: state == .checking)
    }

    private func unlock(manual: Bool) {
        guard active, context == nil, state.begin(manual: manual) else { return }
        updateCover("正在验证身份…")
        verify(reason: "验证身份以查看设备和远程画面") { [weak self] success, message in
            guard let self else { return }
            self.state.finish(success: success)
            if success { self.activate() } else { self.updateCover(message) }
        }
    }

    private func configure() {
        guard active, state == .open, context == nil, let desktop, desktop.presentedViewController == nil else { return }
        let turnOn = !enabled
        let action = turnOn ? "开启应用锁" : "关闭应用锁"
        let alert = UIAlertController(title: enabled ? "应用锁已开启" : "应用锁已关闭",
            message: "开启后，每次启动或从后台返回，都需使用面容 ID、触控 ID 或设备密码验证身份。更改此设置也需验证。",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: turnOn ? .default : .destructive) { [weak self] _ in
            guard let self, self.active, self.state == .open, self.context == nil else { return }
            self.verify(reason: "验证身份以" + action) { [weak self] success, message in
                guard let self else { return }
                if success { UserDefaults.standard.set(turnOn, forKey: Self.preference) }
                self.notice = success ? (turnOn ? "应用锁已开启" : "应用锁已关闭") : message
                self.activate()
            }
        })
        desktop.present(alert, animated: true)
    }

    private func verify(reason: String, completion: @escaping (Bool, String) -> Void) {
        let attempt = LAContext()
        attempt.localizedCancelTitle = "取消"
        context = attempt
        Task { [weak self] in
            var error: NSError?
            let available = attempt.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
            var verified = false
            if available {
                verified = (try? await attempt.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
            }
            // Backgrounding invalidates the attempt. A late result must never
            // unlock a new foreground session or change the persisted setting.
            guard let self, self.context === attempt else { return }
            self.context = nil
            attempt.invalidate()
            let message = error?.code == LAError.Code.passcodeNotSet.rawValue
                ? "请先在系统设置中设置设备密码。"
                : "未通过身份验证，请重试。"
            completion(verified, message)
        }
    }

    /// A foreground intent can arrive before UIKit connects a scene or while
    /// Local Authentication is presenting its prompt. Never persist a pending action.
    static func openDevice(id: String) async throws {
        let start = backgroundCount
        for _ in 0..<250 {
            try Task.checkCancellation()
            guard backgroundCount == start else { throw DeviceShortcutError.locked }
            if let access = foreground {
                if access.state == .retry { throw DeviceShortcutError.locked }
                if access.active, access.state == .open, access.context == nil, access.cover == nil,
                   UIApplication.shared.isProtectedDataAvailable, let desktop = access.desktop {
                    guard let url = SavedKVMDevice.resolve(id) else { throw DeviceShortcutError.missing }
                    guard desktop.openSavedDevice(url) else { throw DeviceShortcutError.busy }
                    return
                }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw DeviceShortcutError.locked
    }
}

private final class AppLockScreen: UIViewController {
    var retry: (() -> Void)?
    private let status = UILabel()
    private let unlock = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        view.accessibilityViewIsModal = true
        let icon = UIImageView(image: UIImage(systemName: "lock.shield.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .medium)))
        icon.tintColor = ThemePalette.accent
        let title = textLabel("GLKVM Touch 已锁定", 22, .semibold)
        title.textAlignment = .center
        status.textAlignment = .center
        status.textColor = ThemePalette.secondaryText
        status.font = .preferredFont(forTextStyle: .subheadline)
        status.numberOfLines = 0
        unlock.configuration = .filled()
        unlock.configuration?.title = "解锁"
        unlock.configuration?.baseBackgroundColor = ThemePalette.accent
        unlock.addAction(UIAction { [weak self] _ in self?.retry?() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [icon, title, status, unlock])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, constant: -40),
            unlock.widthAnchor.constraint(equalToConstant: 144),
            unlock.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ])
    }

    func update(_ message: String, checking: Bool) {
        status.text = message
        unlock.isEnabled = !checking
    }
}
