import UIKit

final class Preferences: UIViewController {
    struct SessionTouch {
        let direct: Bool
        let disabledReason: String?
        let select: (Bool) -> Bool
    }

    var sessionTouch: SessionTouch?
    var changed: () -> Void = {}
    var hardwareTitle: String?
    var hardwareAction: (() -> Void)?
    var trimTitle: String?
    var trimAction: (() -> Void)?
    private let prefs = UserDefaults.standard
    private let themePicker = UISegmentedControl(items: ["跟随系统", "白天", "黑夜"])
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        let scroll = UIScrollView()
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -30)
        ])
        let done = action("xmark.circle.fill", "完成") { [weak self] in self?.dismiss(animated: true) }
        done.widthAnchor.constraint(equalToConstant: 44).isActive = true
        done.heightAnchor.constraint(equalToConstant: 44).isActive = true
        done.configuration?.baseForegroundColor = ThemePalette.accent
        let title = sessionTouch == nil ? "触控板与指针" : "触控设置"
        let header = UIStackView(arrangedSubviews: [textLabel(title, 24, .bold, ThemePalette.text), done])
        header.axis = .horizontal
        header.alignment = .center
        stack.addArrangedSubview(header)

        if let sessionTouch {
            let picker = UISegmentedControl(items: ["直接触摸", "触控板"])
            picker.accessibilityIdentifier = "sessionTouchMode"
            picker.accessibilityLabel = "手指操作"
            picker.selectedSegmentTintColor = ThemePalette.accent
            picker.backgroundColor = ThemePalette.field
            picker.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
            picker.heightAnchor.constraint(equalToConstant: 40).isActive = true
            var selected = sessionTouch.direct ? 0 : 1
            picker.selectedSegmentIndex = selected
            picker.isEnabled = sessionTouch.disabledReason == nil
            picker.addAction(UIAction { [weak picker] _ in
                guard let picker else { return }
                guard picker.isEnabled, sessionTouch.select(picker.selectedSegmentIndex == 0) else {
                    picker.selectedSegmentIndex = selected
                    return
                }
                selected = picker.selectedSegmentIndex
            }, for: .valueChanged)
            stack.addArrangedSubview(picker)
            if let reason = sessionTouch.disabledReason {
                stack.setCustomSpacing(6, after: picker)
                stack.addArrangedSubview(textLabel(reason, 13, .regular, ThemePalette.secondaryText))
            }
        }

        stack.addArrangedSubview(textLabel("外观", 18, .semibold, ThemePalette.accent))
        ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
        themePicker.addAction(UIAction { [weak self, weak themePicker] _ in
            guard let self, let themePicker else { return }
            ThemeManager.apply(AppTheme(segmentIndex: themePicker.selectedSegmentIndex))
            self.changed()
        }, for: .valueChanged)
        stack.addArrangedSubview(themePicker)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)

        if let hardwareTitle {
            var config = UIButton.Configuration.tinted()
            config.title = hardwareTitle
            config.baseForegroundColor = mint
            config.image = UIImage(systemName: "keyboard")
            config.imagePadding = 10
            let control = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.dismiss(animated: true, completion: self.hardwareAction)
            })
            stack.addArrangedSubview(control)
            stack.setCustomSpacing(6, after: control)
            stack.addArrangedSubview(textLabel(
                "将连接到本机的实体键盘和鼠标输入发送到远程电脑。开启后仍可使用触控，实体键鼠与触控可同时操作；退出后恢复仅触控。",
                13, .regular, ThemePalette.secondaryText))
        }
        if let trimTitle {
            var config = UIButton.Configuration.tinted()
            config.title = trimTitle
            config.baseForegroundColor = mint
            config.image = UIImage(systemName: "viewfinder")
            config.imagePadding = 10
            let control = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.dismiss(animated: true, completion: self.trimAction)
            })
            stack.addArrangedSubview(control)
        }
        for (key, title) in [("trackpadSpeed", "指针灵敏度"), ("trackpadScrollSpeed", "滚动速度")] {
            let label = textLabel(title, 16, .medium, ThemePalette.text)
            let slider = UISlider()
            slider.minimumTrackTintColor = mint
            slider.minimumValue = 0.5
            slider.maximumValue = 2.0
            let stored = prefs.object(forKey: key) == nil ? 1.0 : prefs.double(forKey: key)
            slider.value = Float(min(2.0, max(0.5, stored.isFinite ? stored : 1.0)))
            slider.accessibilityLabel = title
            let update: (Float) -> Void = { value in
                label.text = title + "     " + "\(Int((value * 100).rounded()))%"
            }
            update(slider.value)
            slider.addAction(UIAction { [weak self, weak slider] _ in
                guard let self, let slider else { return }
                update(slider.value)
                self.prefs.set(Double(slider.value), forKey: key)
                self.changed()
            }, for: .valueChanged)
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(slider)
        }

        let leftToggle = UISwitch()
        leftToggle.onTintColor = mint
        leftToggle.isOn = prefs.bool(forKey: "trackpadLeftHanded")
        leftToggle.accessibilityIdentifier = "trackpadLeftHanded"
        leftToggle.addAction(UIAction { [weak self, weak leftToggle] _ in
            self?.prefs.set(leftToggle?.isOn ?? false, forKey: "trackpadLeftHanded")
            self?.changed()
        }, for: .valueChanged)
        stack.addArrangedSubview(toggleRow("左手模式（镜像控制条）", leftToggle))

        let loupeToggle = UISwitch()
        loupeToggle.onTintColor = ThemePalette.accent
        loupeToggle.isOn = prefs.object(forKey: "trackpadLoupe") == nil ? true : prefs.bool(forKey: "trackpadLoupe")
        loupeToggle.accessibilityIdentifier = "trackpadLoupe"
        loupeToggle.addAction(UIAction { [weak self, weak loupeToggle] _ in
            self?.prefs.set(loupeToggle?.isOn ?? false, forKey: "trackpadLoupe")
            self?.changed()
        }, for: .valueChanged)
        stack.addArrangedSubview(toggleRow("长按拖动时显示放大镜", loupeToggle))

        stack.addArrangedSubview(textLabel("操作提示", 18, .semibold, ThemePalette.accent))
        let tips = textLabel(
            """
            每次连接默认直接触摸，点哪里就点击哪里。在「更多操作 → 触控设置」可切换到触控板，仅本次会话生效。开启外接键鼠后仍可触摸。

            使用触控板时，单指滑动移动指针，轻点左击，轻点两次双击。短按后移动可拖动，长按后松开可右击。

            点鼠标图标打开虚拟鼠标，拖动九点区移动指针，点箭头展开左右键和滚轮。点 × 收回并恢复之前的操作模式。

            双指轻点右击，双指平行滑动滚动，双指捏合缩放画面，三指拖动平移。点左上角「恢复」可完整显示桌面。更多手势见「手势帮助」。

            锁和鼠标图标松手后吸附到右侧，位置仅本次会话有效。右下角悬浮栏固定。原生桌面的画质、分辨率与 EDID 可在「会话设置」中调整。
            """,
            14, .regular, ThemePalette.secondaryText)
        stack.addArrangedSubview(tips)
    }

    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func themeChanged(_ notification: Notification) {
        themePicker.selectedSegmentIndex = ThemeManager.current.segmentIndex
    }
    private func toggleRow(_ title: String, _ toggle: UISwitch) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [textLabel(title, 16, .medium, ThemePalette.text), UIView(), toggle])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }
}
