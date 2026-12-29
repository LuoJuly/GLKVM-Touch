import UIKit

enum AppTheme: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "白天"
        case .dark: return "黑夜"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    var segmentIndex: Int {
        switch self {
        case .system: return 0
        case .light: return 1
        case .dark: return 2
        }
    }

    init(segmentIndex: Int) {
        switch segmentIndex {
        case 1: self = .light
        case 2: self = .dark
        default: self = .system
        }
    }
}

extension Notification.Name {
    static let appThemeChanged = Notification.Name("GLKVMAppThemeChanged")
}

enum ThemePalette {
    static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor(dynamicProvider: { traits in
            traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
        })
    }

    // GPT style: mist light + ink navy, deep slate dark + brighter blue.
    static let background = dynamic(light: 0xF4F6FA, dark: 0x10141D)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1A202B)
    static let cardSecondary = dynamic(light: 0xFFFFFF, dark: 0x202838)
    static let field = dynamic(light: 0xEEF1F7, dark: 0x252E3F)
    static let text = dynamic(light: 0x172033, dark: 0xF2F5FA)
    static let secondaryText = dynamic(light: 0x667085, dark: 0xAAB4C5)
    static let accent = dynamic(light: 0x506AF0, dark: 0x7D93FF)
    static let accentStrong = dynamic(light: 0x3F59E8, dark: 0x8FA3FF)
    static let accentPale = dynamic(light: 0xE8EEFF, dark: 0x22305A)
    static let border = dynamic(light: 0xE3E7EF, dark: 0x2A3445)
    static let danger = dynamic(light: 0xE5484D, dark: 0xFF6B70)
    static let dangerPale = dynamic(light: 0xFDECEC, dark: 0x3A2027)
    static let success = dynamic(light: 0x0E9F6E, dark: 0x38D39F)
    static let scrim = dynamic(light: 0x0B1220, dark: 0x000000)
    static let overlay = dynamic(light: 0xFFFFFF, dark: 0x1A202B)
    static let floatingButton = overlay.withAlphaComponent(0.62)
    static let floatingButtonPressed = overlay.withAlphaComponent(0.84)
    static let key = dynamic(light: 0xFFFFFF, dark: 0x222B3B)
    static let keyText = dynamic(light: 0x172033, dark: 0xF2F5FA)
}

extension UIColor {
    convenience init(rgb: UInt32) {
        let r = CGFloat((rgb >> 16) & 0xff) / 255
        let g = CGFloat((rgb >> 8) & 0xff) / 255
        let b = CGFloat(rgb & 0xff) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}

@MainActor
enum ThemeManager {
    static let defaultsKey = "appTheme"

    static var current: AppTheme {
        AppTheme(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .system
    }

    static func apply(_ theme: AppTheme) {
        UserDefaults.standard.set(theme.rawValue, forKey: defaultsKey)
        applyCurrent()
        NotificationCenter.default.post(name: .appThemeChanged, object: theme)
    }

    static func applyCurrent() {
        let theme = current
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            if let delegate = scene.delegate as? SceneDelegate, delegate.window != nil {
                delegate.applyTheme(theme)
            } else {
                for window in scene.windows { apply(theme, to: window) }
            }
        }
    }

    static func apply(_ theme: AppTheme, to window: UIWindow?) {
        guard let window else { return }
        window.overrideUserInterfaceStyle = theme.interfaceStyle
        window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }

    static func configureAppearancePicker(_ picker: UISegmentedControl, identifier: String) {
        picker.selectedSegmentIndex = current.segmentIndex
        picker.accessibilityIdentifier = identifier
        picker.accessibilityLabel = "外观主题"
        picker.selectedSegmentTintColor = ThemePalette.accent
        picker.backgroundColor = ThemePalette.field
        picker.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .medium),
                                       .foregroundColor: ThemePalette.text], for: .normal)
        picker.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                                       .foregroundColor: UIColor.white], for: .selected)
    }

    static func resolved(_ color: UIColor, for view: UIView) -> CGColor {
        color.resolvedColor(with: view.traitCollection).cgColor
    }
}
