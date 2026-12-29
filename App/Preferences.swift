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
            "实时桌面默认使用触控板：单指在画面上或底部触控区滑动移动指针，慢速精细微调，快速滑动自动加速；松手立即停止，无惯性。\n轻点一次左击，快速双击发送恰好两次左击（单击会等待双击失败）；长按约 0.38 秒后拖动相当于按住左键拖动，松开、取消、中断或移出画面时自动释放左键。\n触控板与直接触摸均支持：双指轻点右击一次（不再打开菜单）；双指平行滑动按主轴消歧滚动横向/纵向滚轮（按速度缩放、无惯性）；双指捏合以焦点缩放本地视图且不发出滚轮；三指拖动平移已缩放视图。控制器触摸、键盘与黑边区域不会触发点击或滚动。\n右侧小手柄可展开紧凑控制条（约 40% 宽度、4 秒无操作自动收起），玻璃 L / R 按住后拖动可拖放或框选；右侧 ↕ 按住后上下移动可变速滚动，拉回起点减速停止，越过起点反向。\n竖屏且画面下方留有大块黑边时，底部会自动显示独立的石墨色点阵触控板，宽 L / R 在下方、细滚动条在右侧，不会覆盖真实画面；在可见桌面上轻点仍会在该位置直接点击。\n通过悬浮鼠标按钮或菜单可切换到“直接触摸”：绝对定位，点按、双击、双指右击、长按拖动、双指滚动、捏合缩放与三指平移手势与触控板一致，并保持缩放/平移/裁剪映射。\n“锁定显示模式”（仅当前会话、默认关闭，可从悬浮菜单开启与退出）：冻结本地缩放/平移并改用绝对触控；单指点击左键，单指静止长按抬起右键，长按后移动左键拖动，单指或双指平行滑动滚动应用内容，双指捏合通过成对 Ctrl+滚轮（keyDown 224、wheel、keyUp）缩放远端应用内容，三指上推 Win+Tab、三指下推 Win+D、四指左右滑动 Win+Ctrl+左/右方向键。退出后恢复之前的触控板或直接触摸模式，关闭/切换会话时复位。Windows 是否响应取决于系统与应用支持，建议横屏；悬浮菜单或首页“设置 > 手势帮助”可打开带矢量示意图的手势帮助（常规操作 / 锁定显示）。普通模式与锁定模式不同：普通模式的捏合/三指拖动只改变本地视图，不会发送 Windows 组合键。\n紧凑/完整屏幕键盘按下时高亮并轻微缩小（遵循减弱动态效果），每次真实按下有一次轻触感反馈，仅在抬起于按键内时发送按键。\n长按拖动放大镜只显示真实渲染画面像素并自动限制在可见桌面内，离开或松开即清除；WebRTC 画面暂不提供实时像素捕获时不会显示占位图。\n设置会保存在本机；指针大小固定为小型桌面箭头，不随控制条缩放。",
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
