import UIKit

final class Preferences: UIViewController {
    var changed: () -> Void = {}
    var tools: [(String, () -> Void)] = []
    var hardwareTitle: String?
    var hardwareAction: (() -> Void)?
    var trimTitle: String?
    var trimAction: (() -> Void)?
    private let prefs = UserDefaults.standard
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ink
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
        let header = UIStackView(arrangedSubviews: [textLabel("触控板与指针", 24, .bold), done])
        header.axis = .horizontal
        header.alignment = .center
        stack.addArrangedSubview(header)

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
            let label = textLabel(title, 16, .medium)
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
        loupeToggle.onTintColor = mint
        loupeToggle.isOn = prefs.object(forKey: "trackpadLoupe") == nil ? true : prefs.bool(forKey: "trackpadLoupe")
        loupeToggle.accessibilityIdentifier = "trackpadLoupe"
        loupeToggle.addAction(UIAction { [weak self, weak loupeToggle] _ in
            self?.prefs.set(loupeToggle?.isOn ?? false, forKey: "trackpadLoupe")
            self?.changed()
        }, for: .valueChanged)
        stack.addArrangedSubview(toggleRow("长按拖动时显示放大镜", loupeToggle))

        stack.addArrangedSubview(textLabel("操作提示", 18, .semibold, mint))
        let tips = textLabel(
            "实时桌面默认使用触控板：单指在画面上或底部触控区滑动移动指针，慢速精细微调，快速滑动自动加速；松手立即停止，无惯性。\n轻点点击当前指针位置，连续轻点两次双击；长按后拖动相当于按住左键拖动，松手或取消时自动释放左键。\n右侧小手柄可展开紧凑控制条（约 40% 宽度、4 秒无操作自动收起），玻璃 L / R 按住后拖动可拖放或框选；右侧 ↕ 按住后上下移动可变速滚动，拉回起点减速停止，越过起点反向。\n竖屏且画面下方留有大块黑边时，底部会自动显示独立的石墨色点阵触控板，宽 L / R 在下方、细滚动条在右侧，不会覆盖真实画面。\n双指轻点打开菜单，双指拖动平移，双指捏合缩放；通过悬浮鼠标按钮或菜单可切换到“直接触摸”，轻点画面绝对定位并只点击一次。\n长按拖动放大镜只显示真实渲染画面像素并自动限制在可见桌面内，离开或松开即清除；WebRTC 画面暂不提供实时像素捕获时不会显示占位图。\n设置会保存在本机；指针大小固定为小型桌面箭头，不随控制条缩放。",
            14, .regular, .lightGray)
        stack.addArrangedSubview(tips)
    }

    private func toggleRow(_ title: String, _ toggle: UISwitch) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [textLabel(title, 16, .medium), UIView(), toggle])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }
}
