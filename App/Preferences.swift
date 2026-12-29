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
    var profile = RemotePreferences()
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

        let scope = profile.key == nil ? "作为新设备的默认设置" : "此设备单独保存设置，横竖屏分别记忆画面和按钮位置。"
        stack.setCustomSpacing(4, after: header)
        stack.addArrangedSubview(textLabel(scope, 13, .regular, ThemePalette.secondaryText))
        var group = UIStackView()
        func section(_ title: String, icon: String) {
            let image = UIImageView(image: UIImage(systemName: icon))
            image.contentMode = .scaleAspectFit
            image.tintColor = ThemePalette.secondaryText
            image.widthAnchor.constraint(equalToConstant: 19).isActive = true
            let caption = UIStackView(arrangedSubviews: [image, textLabel(title, 16, .semibold)])
            caption.spacing = 9
            caption.alignment = .center
            group = UIStackView(arrangedSubviews: [caption])
            group.axis = .vertical
            group.spacing = 12
            group.isLayoutMarginsRelativeArrangement = true
            group.directionalLayoutMargins = .init(top: 16, leading: 15, bottom: 16, trailing: 16)
            group.backgroundColor = ThemePalette.card
            group.layer.cornerRadius = 18
            group.layer.cornerCurve = .continuous
            stack.addArrangedSubview(group)
        }
        if sessionTouch != nil { section("本次会话", icon: "hand.tap") }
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
            group.addArrangedSubview(picker)
            if let reason = sessionTouch.disabledReason {
                group.setCustomSpacing(6, after: picker)
                group.addArrangedSubview(textLabel(reason, 13, .regular, ThemePalette.secondaryText))
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)

        if hardwareTitle != nil || trimTitle != nil { section("外接键鼠与画面", icon: "keyboard") }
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
            group.addArrangedSubview(control)
            group.setCustomSpacing(6, after: control)
            group.addArrangedSubview(textLabel(
                "开启后，外接键鼠和屏幕触摸可以同时使用。",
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
            group.addArrangedSubview(control)
        }
        section("指针与滚动", icon: "cursorarrow.motionlines")
        for (key, title) in [("trackpadSpeed", "指针灵敏度"), ("trackpadScrollSpeed", "滚动速度")] {
            let label = textLabel(title, 16, .medium, ThemePalette.text)
            let slider = UISlider()
            slider.minimumTrackTintColor = mint
            slider.minimumValue = 0.5
            slider.maximumValue = 2.0
            let stored = profile.value(key, fallback: 1)
            slider.value = Float(min(2.0, max(0.5, stored.isFinite ? stored : 1.0)))
            slider.accessibilityLabel = title
            let update: (Float) -> Void = { value in
                label.text = title + "     " + "\(Int((value * 100).rounded()))%"
            }
            update(slider.value)
            slider.addAction(UIAction { [weak self, weak slider] _ in
                guard let self, let slider else { return }
                update(slider.value)
                self.profile.set(Double(slider.value), key)
                self.changed()
            }, for: .valueChanged)
            group.addArrangedSubview(label)
            group.addArrangedSubview(slider)
        }

        let leftToggle = UISwitch()
        leftToggle.onTintColor = mint
        leftToggle.isOn = profile.configuration("trackpadLeftHanded")
        leftToggle.accessibilityIdentifier = "trackpadLeftHanded"
        leftToggle.addAction(UIAction { [weak self, weak leftToggle] _ in
            self?.profile.set(leftToggle?.isOn ?? false, "trackpadLeftHanded")
            self?.changed()
        }, for: .valueChanged)
        group.addArrangedSubview(toggleRow("左手模式（镜像控制条）", leftToggle))

        let loupeToggle = UISwitch()
        loupeToggle.onTintColor = ThemePalette.accent
        loupeToggle.isOn = profile.configuration("trackpadLoupe")
        loupeToggle.accessibilityIdentifier = "trackpadLoupe"
        loupeToggle.addAction(UIAction { [weak self, weak loupeToggle] _ in
            self?.profile.set(loupeToggle?.isOn ?? false, "trackpadLoupe")
            self?.changed()
        }, for: .valueChanged)
        group.addArrangedSubview(toggleRow("长按拖动时显示放大镜", loupeToggle))

        for (key, title) in [("touchProtection","触摸防误触"), ("toolbarAutoFold","工具栏 6 秒后自动收起")] {
            if key == "toolbarAutoFold" { section("悬浮工具栏", icon: "rectangle.righthalf.inset.filled") }
            let toggle = UISwitch()
            toggle.accessibilityIdentifier = key
            toggle.isOn = profile.configuration(key)
            toggle.onTintColor = mint
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                self?.profile.set(toggle?.isOn ?? false, key)
                self?.changed()
            }, for: .valueChanged)
            group.addArrangedSubview(toggleRow(title, toggle))
            if key == "touchProtection" {
                group.addArrangedSubview(textLabel("过滤掌缘大面积接触和多指滑动中的误点，保留正常轻点与双击。", 13, .regular, ThemePalette.secondaryText))
            }
        }
        let customize = UIButton(configuration: .tinted())
        customize.configuration?.title = "自定义悬浮工具栏"
        customize.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let editor = ToolbarEditor(self.profile, onChange: self.changed)
            self.present(UINavigationController(rootViewController: editor), animated: true)
        }, for: .touchUpInside)
        group.addArrangedSubview(customize)
        section("虚拟鼠标", icon: "computermouse")
        let opacityLabel = textLabel("", 16, .medium, ThemePalette.text)
        let opacity = UISlider()
        opacity.minimumValue = 0.3
        opacity.maximumValue = 1
        opacity.value = Float(profile.value("mouseOpacity", fallback: 0.68))
        opacity.accessibilityLabel = "虚拟鼠标不透明度"
        let preview = Trackpad()
        preview.backgroundColor = UIColor(white: 0.26, alpha: 1)
        preview.isUserInteractionEnabled = false
        preview.layer.cornerRadius = 14
        preview.heightAnchor.constraint(equalToConstant: 150).isActive = true
        preview.previewOnly = true
        preview.configureGuide(leftHanded: profile.configuration("trackpadLeftHanded"))
        let reset = UIButton(type: .system)
        reset.setTitle("恢复默认", for: .normal)
        reset.addAction(UIAction { [weak opacity] _ in
            opacity?.value = 0.68
            opacity?.sendActions(for: .valueChanged)
        }, for: .touchUpInside)
        func updatePreview(_ value: Float) {
            opacityLabel.text = "不透明度  \(Int((value * 100).rounded()))%"
            preview.mouseOpacity = CGFloat(value)
        }
        updatePreview(opacity.value)
        opacity.addAction(UIAction { [weak self, weak opacity] _ in
            guard let self, let opacity else { return }
            updatePreview(opacity.value)
            self.profile.set(Double(opacity.value), "mouseOpacity")
            self.changed()
        }, for: .valueChanged)
        group.addArrangedSubview(UIStackView(arrangedSubviews: [opacityLabel, reset]))
        group.addArrangedSubview(preview)
        group.addArrangedSubview(opacity)
        section("应用外观", icon: "circle.lefthalf.filled")
        ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
        themePicker.addAction(UIAction { [weak self, weak themePicker] _ in
            guard let self, let themePicker else { return }
            ThemeManager.apply(AppTheme(segmentIndex: themePicker.selectedSegmentIndex))
            self.changed()
        }, for: .valueChanged)
        group.addArrangedSubview(themePicker)
        let tips = textLabel("应用外观适用于所有设备。远控时可在「更多操作」查看手势帮助。", 13, .regular, ThemePalette.secondaryText)
        group.addArrangedSubview(tips)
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
