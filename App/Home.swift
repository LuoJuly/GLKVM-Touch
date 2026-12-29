import UIKit

@MainActor
final class Home: UIView {
    private let scroll = UIScrollView()
    private lazy var columnWidth = stack.widthAnchor.constraint(equalToConstant: 360)

    override func layoutSubviews() {
        if bounds.width > 28 {
            columnWidth.constant = min(620, bounds.width - 28)
        }
        super.layoutSubviews()
    }
    private let tabs = UIStackView()
    private let stack = UIStackView()
    private let localDefaults: UserDefaults
    private let history = UIStackView()
    private var checks: Task<Void, Never>?
    private var statuses: [String: SavedDeviceStatus] = [:]
    private var showsAllDevices = false
    private let host = UITextField()
    private let alias = UITextField()
    private let localHint = textLabel("", 13, .regular, ThemePalette.secondaryText)
    private let themePicker = UISegmentedControl(items: ["跟随系统", "白天", "黑夜"])
    let cloudHome: CloudHome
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
    var coffee: () -> Void = {}
    var clear: () -> Void = {}
    var configureLock: () -> Void = {}
    var local: (URL) -> Void = { _ in }
    var onLogoutWeb: () -> Void = {}

    init(localDefaults: UserDefaults = .standard) {
        self.localDefaults = localDefaults
        self.cloudHome = CloudHome(homeDefaults: localDefaults)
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
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo:leadingAnchor),tabs.trailingAnchor.constraint(equalTo:trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo:bottomAnchor),tabs.heightAnchor.constraint(equalToConstant:58),
            scroll.topAnchor.constraint(equalTo:topAnchor),scroll.bottomAnchor.constraint(equalTo:tabs.topAnchor),
            scroll.leadingAnchor.constraint(equalTo:leadingAnchor),scroll.trailingAnchor.constraint(equalTo:trailingAnchor),
            stack.topAnchor.constraint(equalTo:guide.topAnchor,constant:16),
            stack.centerXAnchor.constraint(equalTo:scroll.frameLayoutGuide.centerXAnchor),
            guide.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor),
            columnWidth,
            stack.bottomAnchor.constraint(equalTo:guide.bottomAnchor,constant:-30)
        ])
        cloudHome.openCloudAction = { [weak self] invitation in self?.manageCloud(invitation: invitation) }
        cloudHome.onPortal = { [weak self] in self?.portal() }
        cloudHome.onRelay = { [weak self] url in self?.relay(url) }
        cloudHome.onLogoutWeb = { [weak self] in self?.onLogoutWeb() }
        NotificationCenter.default.addObserver(self, selector:#selector(keyboard(_:)),
            name:UIResponder.keyboardWillChangeFrameNotification, object:nil)
        NotificationCenter.default.addObserver(self, selector: #selector(inactive(_:)),
            name: UIApplication.willResignActiveNotification, object: nil)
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
    deinit {
        checks?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override var isHidden: Bool {
        didSet { if isHidden { stopChecking() } }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopChecking() }
    }

    /// Called after the first frame, never when an attempt merely starts.
    func didConnect(_ identity: DeviceCredentialIdentity) {
        if identity == cloudHome.openedIdentity {
            cloudHome.recordConnection(identity)
            return
        }
        guard LocalSession.list(in: localDefaults).contains(where: { entry in
            guard let url = Cloud.localURL(entry.address) else { return false }
            return DeviceCredentialIdentity.local(url: url)?.storageKey == identity.storageKey
        }) else { return }
        RemotePreferences(identity, defaults: localDefaults).recordConnection()
        if currentTab == 1 { refreshHistory() }
    }

    @discardableResult
    func openSavedDevice(_ url: URL) -> Bool {
        guard let validated = Cloud.localURL(url.absoluteString), let name = savedName(for: validated),
              !isHidden, window?.rootViewController?.presentedViewController == nil else { return false }
        if currentTab != 1 { render(1) }
        connectLocal(validated, name: name)
        return true
    }

    @objc private func inactive(_ notification: Notification) { stopChecking() }
    private func stopChecking() {
        guard checks != nil || !statuses.isEmpty else { return }
        checks?.cancel()
        checks = nil
        statuses.removeAll()
        if currentTab == 1 { refreshHistory() }
    }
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
        // SF Symbols with the same point size have different intrinsic widths.
        let iconSide: CGFloat = 26
        let leading: CGFloat = 18
        style.baseForegroundColor = ThemePalette.text
        style.contentInsets = NSDirectionalEdgeInsets(top:14,leading:leading + iconSide + 18,bottom:14,trailing:14)
        style.titleAlignment = .leading
        style.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input; output.foregroundColor = ThemePalette.secondaryText
            output.font = UIFont.systemFont(ofSize:13)
            return output
        }
        let item = UIButton(configuration:style,primaryAction:UIAction { _ in handler() })
        item.contentHorizontalAlignment = .leading
        let configuration = UIImage.SymbolConfiguration(pointSize: iconSide)
        let image = UIImage(systemName: symbol, withConfiguration: configuration)
        let icon = UIImageView(image: image?.withAlignmentRectInsets(.zero))
        icon.accessibilityIdentifier = "settingsCardIcon"
        icon.isAccessibilityElement = false
        icon.contentMode = .scaleAspectFit
        icon.tintColor = blue
        icon.translatesAutoresizingMaskIntoConstraints = false
        item.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: item.leadingAnchor, constant: leading),
            icon.centerYAnchor.constraint(equalTo: item.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: iconSide),
            icon.heightAnchor.constraint(equalToConstant: iconSide),
            item.heightAnchor.constraint(greaterThanOrEqualToConstant: 76)
        ])
        stack.addArrangedSubview(item)
    }
    private func render(_ tab:Int) {
        stopChecking()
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
        if tab != 1 {
            stack.addArrangedSubview(title); stack.setCustomSpacing(24,after:title)
        }
        if tab == 0 {
            stack.addArrangedSubview(cloudHome)
            hint("GLKVM Touch   ·   非官方客户端")
        } else if tab == 1 {
            renderLocal(title)
        } else {
            stack.addArrangedSubview(textLabel("外观", 18, .semibold, ThemePalette.accent))
            ThemeManager.configureAppearancePicker(themePicker, identifier: "appTheme")
            if themePicker.superview != nil { themePicker.removeFromSuperview() }
            stack.addArrangedSubview(themePicker)
            stack.setCustomSpacing(18, after: themePicker)
            card("应用锁","管理打开应用时的身份验证","lock.shield") { [weak self] in self?.configureLock() }
            card("离线练习","体验触控板、拖放和滚动","cursorarrow.motionlines") { [weak self] in self?.practice() }
            card("触控板设置","灵敏度、左手模式、放大镜","hand.tap.fill") { [weak self] in self?.prefs() }
            card("手势帮助","常规操作与锁定显示的手势图解","hand.draw.fill") { [weak self] in self?.help() }
            card("运行日志","本机脱敏诊断日志，可导出或清空","doc.text.magnifyingglass") { [weak self] in self?.logs() }
            card("请我喝杯咖啡","自愿支持 LuoJuly 维护 GLKVM Touch","cup.and.saucer.fill") { [weak self] in self?.coffee() }
            card("清除本机云登录数据","退出原生登录并清除网页缓存和登录凭据","trash") { [weak self] in self?.clear() }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            hint("GLKVM Touch  v\(version)\n原生登录保存账号和会话令牌；云密码与设备管理员密码独立保存在本机钥匙串，均默认关闭并可选「记住密码」。")
        }
        scroll.setContentOffset(.zero,animated:false)
    }
    private func hint(_ s:String) { stack.addArrangedSubview(textLabel(s,13,.regular,.secondaryLabel)) }
}

private extension Home {
    func renderLocal(_ title: UILabel) {
        let discover = UIButton(type: .system)
        discover.setTitle("查找设备", for: .normal)
        discover.tintColor = blue
        discover.accessibilityIdentifier = "localDiscover"
        discover.addAction(UIAction { [weak self] _ in self?.discoverLocal() }, for: .touchUpInside)
        let add = UIButton(type: .system)
        add.setImage(UIImage(systemName: "plus.circle.fill"), for: .normal)
        add.tintColor = blue
        add.accessibilityIdentifier = "localAdd"
        add.accessibilityLabel = "手动添加设备"
        add.widthAnchor.constraint(equalToConstant: 44).isActive = true
        add.heightAnchor.constraint(equalToConstant: 44).isActive = true
        add.addAction(UIAction { [weak self] _ in self?.showForm(focus: true) }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [title, UIView(), discover, add])
        stack.addArrangedSubview(header)

        history.axis = .vertical
        history.spacing = 8
        showsAllDevices = false
        stack.addArrangedSubview(history)
        refreshHistory()
        stack.addArrangedSubview(textLabel("手动添加", 16, .semibold, dark))
        for (field, placeholder) in [(host, "局域网 IP 或 .local 主机名"), (alias, "设备名称（选填）")] {
            field.accessibilityIdentifier = field === host ? "localHost" : "localAlias"
            field.accessibilityLabel = placeholder
            field.backgroundColor = ThemePalette.field
            field.textColor = dark
            field.placeholder = placeholder
            field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
            field.leftViewMode = .always
            field.clearButtonMode = .whileEditing
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.layer.cornerRadius = 10
            if !field.constraints.contains(where: { $0.firstAttribute == .height }) {
                field.heightAnchor.constraint(equalToConstant: 48).isActive = true
            }
            stack.addArrangedSubview(field)
        }
        host.keyboardType = .URL
        resetLocalHint()
        stack.addArrangedSubview(localHint)
        var style = UIButton.Configuration.filled()
        style.title = "保存并连接"
        style.baseBackgroundColor = ThemePalette.text
        style.baseForegroundColor = ThemePalette.card
        style.cornerStyle = .large
        let connect = UIButton(configuration: style)
        connect.accessibilityIdentifier = "localConnect"
        connect.heightAnchor.constraint(equalToConstant: 48).isActive = true
        connect.addAction(UIAction { [weak self] _ in self?.connectForm() }, for: .touchUpInside)
        stack.addArrangedSubview(connect)
    }

    func checkLocalDevices() {
        guard currentTab == 1, !isHidden, checks == nil else { stopChecking(); return }
        let records = LocalSession.list(in: localDefaults)
        guard !records.isEmpty else { return }
        statuses.removeAll()
        checks = Task { [weak self] in
            let results = await SavedDeviceProbe.check(records)
            guard !Task.isCancelled, let self, self.currentTab == 1, !self.isHidden else { return }
            self.checks = nil
            self.statuses = results
            self.refreshHistory()
        }
        refreshHistory()
    }

    func refreshHistory() {
        let entries = LocalSession.displayed(in: localDefaults)
        history.arrangedSubviews.forEach { $0.removeFromSuperview() }
        history.isHidden = entries.isEmpty
        guard !entries.isEmpty else { return }
        let check = UIButton(type: .system)
        check.setTitle(checks == nil ? "检测连接" : "停止检测", for: .normal)
        check.accessibilityIdentifier = "localReachability"
        check.accessibilityHint = "仅请求已保存的本地 HTTPS 地址，不会自动登录"
        check.heightAnchor.constraint(equalToConstant: 44).isActive = true
        check.addAction(UIAction { [weak self] _ in self?.checkLocalDevices() }, for: .touchUpInside)
        history.addArrangedSubview(UIStackView(arrangedSubviews: [textLabel("已保存设备", 16, .semibold, dark), UIView(), check]))
        for entry in entries.prefix(showsAllDevices ? entries.count : 3) {
            guard let url = Cloud.localURL(entry.address) else { continue }
            history.addArrangedSubview(deviceRow(entry, url: url))
        }
        if entries.count > 3 {
            let more = UIButton(type: .system)
            more.setTitle(showsAllDevices ? "收起列表" : "查看全部 \(entries.count) 台设备", for: .normal)
            more.accessibilityIdentifier = "localHistoryToggle"
            more.tintColor = blue
            more.heightAnchor.constraint(equalToConstant: 44).isActive = true
            more.addAction(UIAction { [weak self] _ in
                self?.showsAllDevices.toggle()
                self?.refreshHistory()
            }, for: .touchUpInside)
            history.addArrangedSubview(more)
        }
    }

    func deviceRow(_ entry: LocalSession, url: URL) -> UIView {
        let address = LocalSession.endpoint(url)
        let name = entry.name.isEmpty ? address : entry.name
        let preferences = RemotePreferences(.local(url: url), defaults: localDefaults)
        let pin = preferences.pinButton(name: name, identifier: "localPin") { [weak self] in self?.refreshHistory() }
        let status = checks == nil ? (statuses[address]?.rawValue ?? "未检测") : "检测中…"
        let detail = [status, preferences.lastConnectionText].compactMap { $0 }.joined(separator: " · ")
        var style = UIButton.Configuration.plain()
        style.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 2, bottom: 11, trailing: 2)
        style.baseForegroundColor = blue
        style.title = name
        style.subtitle = entry.name.isEmpty ? detail : address + "\n" + detail
        style.titleAlignment = .leading
        style.titlePadding = 3
        style.titleLineBreakMode = .byTruncatingMiddle
        style.subtitleLineBreakMode = .byWordWrapping
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var result = input
            result.foregroundColor = ThemePalette.text
            result.font = .systemFont(ofSize: 16, weight: .semibold)
            return result
        }
        style.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var result = input
            result.foregroundColor = ThemePalette.secondaryText
            result.font = .systemFont(ofSize: 12)
            return result
        }
        let connect = UIButton(configuration: style)
        connect.accessibilityIdentifier = "localSavedConnect"
        connect.accessibilityHint = "连接此设备"
        connect.contentHorizontalAlignment = .leading
        connect.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        connect.addAction(UIAction { [weak self] _ in self?.connectLocal(url, name: entry.name) }, for: .touchUpInside)
        let menu = UIButton(type: .system)
        menu.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        menu.tintColor = blue
        menu.widthAnchor.constraint(equalToConstant: 48).isActive = true
        menu.accessibilityIdentifier = "localSavedMenu"
        menu.accessibilityLabel = "管理\(name)"
        menu.showsMenuAsPrimaryAction = true
        menu.menu = UIMenu(title: address, children: [
            UIAction(title: "重命名", image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.editLocal(entry, url: url, remove: false)
            },
            UIAction(title: "移除本地记录", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.editLocal(entry, url: url, remove: true)
            }
        ])
        let row = UIStackView(arrangedSubviews: [pin, connect, menu])
        row.backgroundColor = ThemePalette.card
        row.layer.cornerRadius = 14
        row.layer.cornerCurve = .continuous
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        return row
    }

    func editLocal(_ entry: LocalSession, url: URL, remove: Bool) {
        guard let root = window?.rootViewController, root.presentedViewController == nil else { return }
        stopChecking()
        endEditing(true)
        let title = remove ? "移除本地记录？" : "重命名设备"
        let message = entry.address + (remove ? "\n仅移除此设备的本地记录，保留钥匙串中的密码。" : "")
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if !remove {
            alert.addTextField { $0.placeholder = "设备名称（选填）"; $0.text = entry.name }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: remove ? "移除" : "保存", style: remove ? .destructive : .default) {
            [weak self, weak alert] _ in
            guard let self else { return }
            let name = remove ? nil : (alert?.textFields?.first?.text ?? "")
            LocalSession.save(url, name: name, in: self.localDefaults, renameOnly: !remove)
            self.refreshHistory()
        })
        root.present(alert, animated: true)
    }

    func resetLocalHint() {
        localHint.text = "请与设备连接同一网络，并使用受信任的 HTTPS 证书。地址仅保存在本机。"
        localHint.textColor = ThemePalette.secondaryText
    }

    func showForm(focus: Bool) {
        if showsAllDevices { showsAllDevices = false; refreshHistory() }
        layoutIfNeeded()
        if focus { host.becomeFirstResponder() }
        scroll.scrollRectToVisible(host.convert(host.bounds, to: scroll).insetBy(dx: 0, dy: -40), animated: true)
    }

    func savedName(for url: URL) -> String? {
        LocalSession.list(in: localDefaults).first {
            Cloud.localURL($0.address).map(LocalSession.endpoint) == LocalSession.endpoint(url)
        }?.name
    }

    func discoverLocal() {
        guard let root = window?.rootViewController, root.presentedViewController == nil else { return }
        stopChecking()
        endEditing(true)
        let browser = LocalBrowser(style: .insetGrouped)
        browser.selected = { [weak self] url, name in
            guard let self else { return }
            self.alias.text = self.savedName(for: url) ?? name
            self.host.text = LocalSession.endpoint(url)
            self.resetLocalHint()
            self.showForm(focus: false)
        }
        root.present(UINavigationController(rootViewController: browser), animated: true)
    }

    func connectForm() {
        endEditing(true)
        guard let url = Cloud.localURL(host.text ?? "") else {
            Diagnostics.shared.record(.localConnectionValid(false))
            localHint.text = "请填写内网 IPv4 或以 .local 结尾的主机名，可带端口。"
            localHint.textColor = ThemePalette.danger
            return
        }
        let name = (alias.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        host.text = nil
        alias.text = nil
        resetLocalHint()
        connectLocal(url, name: name.isEmpty ? (savedName(for: url) ?? "") : name)
    }

    func connectLocal(_ url: URL, name: String) {
        stopChecking()
        endEditing(true)
        Diagnostics.shared.record(.localConnectionValid(true))
        LocalSession.save(url, name: name, in: localDefaults)
        showsAllDevices = false
        refreshHistory()
        scroll.setContentOffset(.zero, animated: false)
        local(url)
    }
}
