import UIKit

final class Preferences: UIViewController {
    var changed: () -> Void = {}
    var tools: [(String, () -> Void)] = []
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
        let header = UIStackView(arrangedSubviews: [textLabel("触控板与指针", 24, .bold, ThemePalette.text), done])
        header.axis = .horizontal
        header.alignment = .center
        stack.addArrangedSubview(header)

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
        if !tools.isEmpty {
            let bar = UIStackView()
            bar.spacing = 4
            bar.distribution = .fillEqually
            for (name, handler) in tools {
                let b = UIButton(type: .system)
                b.setTitle(name, for: .normal)
                b.tintColor = mint
                b.titleLabel?.font = .systemFont(ofSize: 13)
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.addAction(UIAction { [weak self] _ in
                    self?.dismiss(animated: true, completion: handler)
                }, for: .touchUpInside)
                bar.addArrangedSubview(b)
            }
            bar.heightAnchor.constraint(equalToConstant: 44).isActive = true
            stack.addArrangedSubview(bar)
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
            "触控板：单指滑动移动指针，轻点左击，双击两次左击；短按后移动为左键拖动，长按停留后松开为右击。点鼠标图标打开紧凑虚拟鼠标，点箭头展开 L/R 和滚轮，拖动九点区移动指针，点 × 收回。\n手势：双指轻点右击，双指平行滑动滚动，双指捏合缩放本地视图，三指拖动平移。画面超出屏幕时，点左上角「恢复」可完整显示桌面。\n锁和鼠标图标可分别自由拖动，松手后吸附回右侧并自动避让，位置仅本次会话有效。右下角悬浮栏固定，可在「更多操作」中切换触控板或直接触摸，并开关外接键鼠；开启外接键鼠时触控仍可使用，实体键鼠与触控可同时操作。其他操作请看「手势帮助」。\n外观可选跟随系统、白天或黑夜；画质、分辨率与 EDID 可在原生桌面的「右侧悬浮栏 → 会话设置」中调整。设置仅保存在本机，指针大小固定。",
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
