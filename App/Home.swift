import UIKit

@MainActor
final class Home: UIView {
    private let scroll = UIScrollView()
    private let tabs = UIStackView()
    private let stack = UIStackView()
    private let host = UITextField()
    private let alias = UITextField()
    private let themePicker = UISegmentedControl(items: ["跟随系统", "白天", "黑夜"])
    let cloudHome = CloudHome()
    private let blue = ThemePalette.accent
    private let paper = ThemePalette.background
    private let dark = ThemePalette.text
    private var currentTab = 0
    var portal: () -> Void = {}
    var relay: (URL) -> Void = { _ in }
    var practice: () -> Void = {}
    var prefs: () -> Void = {}
    var help: () -> Void = {}
    var logs: () -> Void = {}
    var clear: () -> Void = {}
    var local: (URL) -> Void = { _ in }
    var onLogoutWeb: () -> Void = {}

    init() {
        super.init(frame:.zero)
        backgroundColor = paper
        tabs.distribution = .fillEqually
        tabs.backgroundColor = ThemePalette.card
        tabs.layer.shadowOpacity = 0.06
        tabs.layer.shadowRadius = 5
        tabs.layer.shadowOffset = CGSize(width:0,height:-1)
        let sections = [("云访问","cloud.fill"),("本地连接","arrow.left.arrow.right.circle.fill"),("设置","gearshape.fill")]
        for (index, section) in sections.enumerated() {
            let button = UIButton(type:.custom)
            button.accessibilityLabel = section.0
            let icon = UIImageView(image:UIImage(systemName:section.1))
            icon.contentMode = .scaleAspectFit
            let title = textLabel(section.0,11,.medium,ThemePalette.secondaryText)
            title.textAlignment = .center
            for item in [icon,title] as [UIView] {
                item.translatesAutoresizingMaskIntoConstraints = false
                item.isUserInteractionEnabled = false
                button.addSubview(item)
            }
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant:22),icon.heightAnchor.constraint(equalToConstant:22),
                icon.centerXAnchor.constraint(equalTo:button.centerXAnchor),
                icon.topAnchor.constraint(equalTo:button.topAnchor,constant:8),
                title.topAnchor.constraint(equalTo:icon.bottomAnchor,constant:5),
                title.centerXAnchor.constraint(equalTo:button.centerXAnchor)
            ])
            button.addAction(UIAction { [weak self] _ in self?.render(index) },for:.touchUpInside)
            tabs.addArrangedSubview(button)
        }
        addSubview(scroll); addSubview(tabs)
        stack.axis = .vertical; stack.spacing = 14
        scroll.keyboardDismissMode = .onDrag
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.addSubview(stack)
        [scroll, tabs, stack].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        let guide = scroll.contentLayoutGuide
        let idealWidth = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -28)
        idealWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo:leadingAnchor),tabs.trailingAnchor.constraint(equalTo:trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo:bottomAnchor),tabs.heightAnchor.constraint(equalToConstant:58),
            scroll.topAnchor.constraint(equalTo:topAnchor),scroll.bottomAnchor.constraint(equalTo:tabs.topAnchor),
            scroll.leadingAnchor.constraint(equalTo:leadingAnchor),scroll.trailingAnchor.constraint(equalTo:trailingAnchor),
            stack.topAnchor.constraint(equalTo:guide.topAnchor,constant:16),
            stack.centerXAnchor.constraint(equalTo:scroll.frameLayoutGuide.centerXAnchor),
            guide.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant:620),
            stack.bottomAnchor.constraint(equalTo:guide.bottomAnchor,constant:-30),
            idealWidth, stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -28)
        ])
        cloudHome.onPortal = { [weak self] in self?.portal() }
        cloudHome.onRelay = { [weak self] url in self?.relay(url) }
        cloudHome.onLogoutWeb = { [weak self] in self?.onLogoutWeb() }
        NotificationCenter.default.addObserver(self, selector:#selector(keyboard(_:)),
            name:UIResponder.keyboardWillChangeFrameNotification, object:nil)
        ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
        themePicker.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let selected = AppTheme(segmentIndex: self.themePicker.selectedSegmentIndex)
            DispatchQueue.main.async { ThemeManager.apply(selected) }
        }, for: .valueChanged)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
            name:.appThemeChanged, object:nil)
        render(0)
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func themeChanged(_ notification: Notification) {
        backgroundColor = ThemePalette.background
        tabs.backgroundColor = ThemePalette.card
        ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
        setNeedsLayout()
        setNeedsDisplay()
    }


    func configure(store: CloudSessionStore? = nil, client: ChinaCloudClient? = nil,
                   credentials: CredentialStore? = nil) {
        cloudHome.configure(store: store, client: client, credentials: credentials)
    }

    @objc private func keyboard(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frame = convert(end, from:nil)
        let overlap = max(0, scroll.frame.maxY - frame.minY)
        let inset = overlap > 0 ? overlap + 12 : 0
        scroll.contentInset.bottom = inset
        scroll.verticalScrollIndicatorInsets.bottom = inset
        if inset > 0 {
            DispatchQueue.main.async { [weak self] in
                guard let self, let focused = self.focusedField(in:self) else { return }
                let rect = focused.convert(focused.bounds, to:self.scroll).insetBy(dx:0,dy:-20)
                self.scroll.scrollRectToVisible(rect, animated:true)
            }
        }
    }

    private func focusedField(in view:UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for item in view.subviews {
            if let found = focusedField(in:item) { return found }
        }
        return nil
    }
    private func card(_ title:String, _ subtitle:String, _ symbol:String, _ handler:@escaping ()->Void) {
        var style = UIButton.Configuration.filled()
        style.baseBackgroundColor = ThemePalette.card
        style.cornerStyle = .large
        style.title = title
        style.subtitle = subtitle
        style.titlePadding = 6
        style.image = UIImage(systemName:symbol, withConfiguration:UIImage.SymbolConfiguration(pointSize:26))?.withTintColor(blue,renderingMode:.alwaysOriginal)
        style.baseForegroundColor = ThemePalette.text
        style.imagePadding = 18
        style.contentInsets = NSDirectionalEdgeInsets(top:14,leading:18,bottom:14,trailing:14)
        style.titleAlignment = .leading
        style.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input; output.foregroundColor = ThemePalette.secondaryText
            output.font = UIFont.systemFont(ofSize:13)
            return output
        }
        let item = UIButton(configuration:style,primaryAction:UIAction { _ in handler() })
        item.contentHorizontalAlignment = .leading
        item.heightAnchor.constraint(greaterThanOrEqualToConstant:76).isActive = true
        stack.addArrangedSubview(item)
    }
    private func render(_ tab:Int) {
        currentTab = tab
        endEditing(true)
        cloudHome.setActive(tab == 0)
        for (index,item) in tabs.arrangedSubviews.enumerated() {
            let color = index == tab ? blue : ThemePalette.secondaryText
            item.tintColor = color
            item.accessibilityTraits = index == tab ? [.button,.selected] : .button
            item.subviews.compactMap { $0 as? UILabel }.forEach { $0.textColor = color }
        }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let title = textLabel(["云访问","本地连接","设置"][tab],22,.bold,ThemePalette.text)
        stack.addArrangedSubview(title); stack.setCustomSpacing(24,after:title)
        if tab == 0 {
            stack.addArrangedSubview(cloudHome)
            card("其他登录方式", "在系统浏览器中使用官方云支持的账号", "person.crop.circle.badge.checkmark") { [weak self] in self?.manageCloud(invitation: false) }
            card("设备邀请与绑定", "在官方云确认后刷新设备列表", "person.2") { [weak self] in self?.manageCloud(invitation: true) }
            hint("GLKVM Touch   ·   非官方客户端")
        } else if tab == 1 {
            let icon = UIImageView(image:UIImage(systemName:"server.rack",withConfiguration:UIImage.SymbolConfiguration(pointSize:56)))
            icon.contentMode = .center; icon.tintColor = blue
            icon.heightAnchor.constraint(equalToConstant:112).isActive = true
            stack.addArrangedSubview(icon)
            card("查找局域网设备", "Bonjour · 选择后核对地址", "wifi") { [weak self] in
                guard let self, let root = self.window?.rootViewController else { return }
                let browser = LocalBrowser(style: .insetGrouped)
                browser.selected = { [weak self] url, name in
                    self?.alias.text = name
                    self?.host.text = url.absoluteString
                }
                root.present(UINavigationController(rootViewController: browser), animated: true)
            }
            for (field, placeholder) in [(alias,"为设备命名，例如：办公室 KVM"),(host,"输入局域网 IP 或 .local 主机名")] {
                field.borderStyle = .none
                field.backgroundColor = ThemePalette.field
                field.textColor = ThemePalette.text; field.placeholder = placeholder
                field.leftView = UIView(frame:CGRect(x:0,y:0,width:12,height:1))
                field.leftViewMode = .always
                field.autocorrectionType = .no; field.autocapitalizationType = .none
                field.layer.cornerRadius = 10
                if !field.constraints.contains(where: { $0.firstAttribute == .height }) {
                    field.heightAnchor.constraint(equalToConstant:48).isActive = true
                }
                stack.addArrangedSubview(field)
            }
            host.keyboardType = .URL
            host.text = UserDefaults.standard.string(forKey:"localHost")
            alias.text = UserDefaults.standard.string(forKey:"localAlias")
            let notice = textLabel("同一网络内，通过 HTTPS 连接有可信证书的 KVM。地址仅保存在本机。",14,.regular,.secondaryLabel)
            stack.addArrangedSubview(notice)
            card("连接设备","HTTPS","arrow.right.circle.fill") { [weak self, weak notice] in
                guard let self else { return }
                self.endEditing(true)
                guard let url = Cloud.localURL(self.host.text ?? "") else {
                    Diagnostics.shared.record(.localConnectionValid(false))
                    notice?.text = "请填写内网 IPv4 或以 .local 结尾的主机名，可带端口。"
                    notice?.textColor = .systemRed
                    return
                }
                Diagnostics.shared.record(.localConnectionValid(true))
                LocalSession.save(url, name: self.alias.text ?? "")
                self.local(url)
            }
            for entry in LocalSession.list() {
                guard let url = Cloud.localURL(entry.address) else { continue }
                card(entry.name.isEmpty ? entry.address : entry.name, entry.address, "server.rack") { [weak self] in
                    guard let self, let root = self.window?.rootViewController else { return }
                    let alert = UIAlertController(title: "本地会话", message: entry.address, preferredStyle: .alert)
                    alert.addTextField { $0.placeholder = "设备名称"; $0.text = entry.name }
                    alert.addAction(UIAlertAction(title: "连接", style: .default) { [weak self] _ in self?.local(url) })
                    alert.addAction(UIAlertAction(title: "保存名称", style: .default) { [weak self, weak alert] _ in
                        LocalSession.save(url, name: alert?.textFields?.first?.text ?? "")
                        self?.render(1)
                    })
                    alert.addAction(UIAlertAction(title: "移除本地记录", style: .destructive) { [weak self] _ in
                        LocalSession.save(url, name: nil)
                        self?.render(1)
                    })
                    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                    root.present(alert, animated: true)
                }
            }
        } else {
            stack.addArrangedSubview(textLabel("外观", 18, .semibold, ThemePalette.accent))
            ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
            if themePicker.superview != nil { themePicker.removeFromSuperview() }
            stack.addArrangedSubview(themePicker)
            stack.setCustomSpacing(18, after: themePicker)
            card("离线练习","体验相对触控板、拖放和滚动","cursorarrow.motionlines") { [weak self] in self?.practice() }
            card("触控板设置","灵敏度、左手模式、放大镜","hand.tap.fill") { [weak self] in self?.prefs() }
            card("手势帮助","常规操作与锁定显示的手势图解","hand.draw.fill") { [weak self] in self?.help() }
            card("运行日志","本机脱敏诊断日志，可导出或清空","doc.text.magnifyingglass") { [weak self] in self?.logs() }
            card("清除本机云登录数据","退出原生登录并清除网页缓存和登录凭据","trash") { [weak self] in self?.clear() }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            hint("GLKVM Touch  v\(version)\n原生登录保存账号和会话令牌；云密码与设备管理员密码独立保存在本机钥匙串，均默认关闭并可选「记住密码」。")
        }
        scroll.setContentOffset(.zero,animated:false)
    }
    private func hint(_ s:String) { stack.addArrangedSubview(textLabel(s,13,.regular,.secondaryLabel)) }
}
