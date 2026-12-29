import UIKit

final class KeyboardPressButton: UIButton {
    var onFeedback: (() -> Void)?
    private var baseColor: UIColor = .clear
    private var manualPressed = false
    private enum Press { case idle, down, alternate, cancelled }
    private var press = Press.idle
    private var hold: Task<Void, Never>?
    private var alternate: (primary: String, legend: UILabel)?

    func configureAlternate(primary: String, legend: UILabel) {
        alternate = (primary, legend)
        addAction(UIAction { [weak self] _ in self?.cancelAlternate() }, for: .touchDragExit)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    func configureBaseColor(_ color: UIColor) {
        baseColor = color
        applyPressStyle()
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setTitleColor(ThemePalette.keyText, for: .normal)
        applyPressStyle()
    }

    private var isPressedDown: Bool { manualPressed }

    private func applyPressStyle() {
        backgroundColor = isPressedDown
            ? UIColor(red: 0.16, green: 0.48, blue: 1.0, alpha: 1)
            : baseColor
        layer.borderWidth = 0.7
        layer.borderColor = (isPressedDown ? ThemePalette.accent : ThemePalette.border)
            .resolvedColor(with: traitCollection).cgColor
        if isPressedDown, !UIAccessibility.isReduceMotionEnabled {
            transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        } else {
            transform = .identity
        }
    }

    func setManualPressed(_ value: Bool) {
        guard manualPressed != value else { return }
        manualPressed = value
        applyPressStyle()
    }

    override var isHighlighted: Bool {
        didSet {
            setManualPressed(isHighlighted && press != .cancelled)
        }
    }

    func simulatePressDown() {
        guard press != .down, press != .alternate else { return }
        press = .down
        setManualPressed(true)
        onFeedback?()
        guard alternate != nil else { return }
        hold = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 380_000_000) } catch { return }
            guard !Task.isCancelled, let self, self.press == .down,
                  let legend = self.alternate?.legend, let symbol = legend.text else { return }
            self.press = .alternate
            legend.alpha = 0
            self.setTitle(symbol, for: .normal)
            self.onFeedback?()
        }
    }
    func simulatePressMove(inside: Bool) { setManualPressed(inside) }
    func simulatePressEnd() {
        hold?.cancel()
        hold = nil
        if press == .alternate, let alternate {
            setTitle(alternate.primary, for: .normal)
            alternate.legend.alpha = 1
        }
        press = .idle
        setManualPressed(false)
    }

    func cancelAlternate() {
        guard alternate != nil, press == .down || press == .alternate else { return }
        simulatePressEnd()
        press = .cancelled
    }

    // Only release sends a keystroke. A cancelled drag must never fall back to a tap.
    func finishPress() -> Bool? {
        defer { simulatePressEnd() }
        guard press != .cancelled else { return nil }
        return press == .alternate
    }
}

private final class KeyPager: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIControl || super.touchesShouldCancel(in: view)
    }
}

final class Keys: UIViewController, UIScrollViewDelegate {
    var send: ([String]) -> Void = { _ in }
    var closed: (Int) -> Void = { _ in }
    var closeRequested: (() -> Void)?
    var systemModeChanged: ((Bool) -> Void)?
    var localEditingChanged: (() -> Void)?
    var showNotice: ((String) -> Void)?
    private enum Tab: Int, CaseIterable {
        case pc, shortcuts, system, numbers
        var title: String { ["PC", "快捷键", "系统", "数字"][rawValue] }
    }
    private var activeTab = Tab.pc
    var usesSystemInput: Bool { activeTab == .system }
    var blocksHardwareInput: Bool { usesSystemInput || localSheet != nil }
    private weak var localSheet: UIViewController?
    static let barHeight: CGFloat = 44
    private let compact: Bool
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var sent = 0
    private var didNotifyClosed = false
    private var modifiers: [String] = []
    private var modifierButtons: [(KeyboardPressButton, String)] = []
    private let bar = UIView()
    private let tabs = UIStackView()
    private let underline = UIView()
    private let close = UIButton(type: .system)
    private let manage = UIButton(type: .system)
    private let pager = KeyPager()
    private var pages: [UIView] = []
    private var verticalStacks: [UIStackView] = []
    private var functionBlockHeight: NSLayoutConstraint?
    private var digitHints: [UILabel] = []
    private var alternateButtons: [KeyboardPressButton] = []
    private var page = 0
    private let indicators = UIStackView()
    private var pills: [UIView] = []
    private let shortcuts = KeyPager()
    private var shortcutButtons: [KeyboardPressButton] = []
    private var shelf = KeyboardShelf()
    private var keypad = UIView()
    private let input = SystemKeyField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    init(compact: Bool = false) {
        self.compact = compact
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    static func compactPanelHeight(for size: CGSize) -> CGFloat {
        let portrait = size.width <= size.height
        return max(180, (size.height * (portrait ? 0.35 : 0.55)).rounded())
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        haptic.prepare()
        view.backgroundColor = ThemePalette.dynamic(light: 0xE8EBF1, dark: 0x1F1F21)
        makeBar()
        pager.isPagingEnabled = true
        pager.delaysContentTouches = false
        pager.canCancelContentTouches = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        pager.accessibilityIdentifier = "pcKeyPager"
        view.addSubview(pager)
        let numbers = stack(KeyboardInput.digits.map { digit, shifted in
            key(String(digit), hint: String(shifted))
        })
        pages = [letterPage(numbers: numbers), functionPage()]
        for page in pages { pager.addSubview(page) }
        makeIndicators()
        makeShortcuts()
        keypad = makeKeypad()
        view.addSubview(keypad)
        view.addSubview(input)
        input.onKeys = { [weak self] codes in self?.emit(codes) }
        input.onUnsupported = { [weak self] in self?.unsupportedText() }
        updateTab()
    }

    private func makeBar() {
        bar.backgroundColor = ThemePalette.dynamic(light: 0xF5F6FA, dark: 0x262628)
        view.addSubview(bar)
        tabs.distribution = .fillEqually
        tabs.accessibilityIdentifier = compact ? "compactKeyboardPage" : "keyboardPage"
        bar.addSubview(tabs)
        for item in Tab.allCases {
            let button = UIButton(type: .custom)
            button.setTitle(item.title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.setTitleColor(ThemePalette.secondaryText, for: .normal)
            button.setTitleColor(ThemePalette.text, for: .selected)
            button.accessibilityIdentifier = "keyboardTab-\(item.rawValue)"
            button.addAction(UIAction { [weak self] _ in self?.select(item) }, for: .touchUpInside)
            tabs.addArrangedSubview(button)
        }
        underline.backgroundColor = ThemePalette.accent
        underline.layer.cornerRadius = 1
        underline.isUserInteractionEnabled = false
        bar.addSubview(underline)
        close.setImage(UIImage(systemName: "xmark"), for: .normal)
        close.tintColor = ThemePalette.text
        close.accessibilityLabel = "关闭键盘"
        close.accessibilityIdentifier = compact ? "compactKeyboardClose" : "keyboardClose"
        close.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.input.endInput()
            if self.compact { self.closeRequested?() } else { self.dismiss(animated: true) }
        }, for: .touchUpInside)
        bar.addSubview(close)
        manage.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        manage.tintColor = ThemePalette.accentStrong
        manage.accessibilityIdentifier = "keyboardManage"
        manage.accessibilityLabel = "编辑快捷键与常用文本"
        manage.addAction(UIAction { [weak self] _ in self?.manageShortcuts() }, for: .touchUpInside)
        bar.addSubview(manage)
    }

    private func makeShortcuts() {
        shortcuts.accessibilityIdentifier = "keyboardShortcuts"
        shortcuts.contentInsetAdjustmentBehavior = .never
        shortcuts.delaysContentTouches = false
        shortcuts.canCancelContentTouches = true
        shortcuts.showsHorizontalScrollIndicator = false
        view.addSubview(shortcuts)
        renderShortcuts()
    }

    private func renderShortcuts() {
        for button in shortcutButtons { button.removeFromSuperview() }
        shortcutButtons.removeAll()
        for (index, entry) in shelf.entries.enumerated() {
            let label = entry.purpose ?? (entry.isPhrase ? "常用文本" : "自定义组合键")
            let button = key(entry.title, shortcut: label, action: { [weak self] in self?.performShortcut(entry) })
            if entry.isPhrase {
                button.accessibilityIdentifier = "keyboardPhrase-\(index)"
                button.configureBaseColor(ThemePalette.accentPale)
            }
            if index < shelf.favorites.count {
                button.accessibilityLabel = "收藏，\(label)，\(entry.title)"
                let star = UIImageView(image: UIImage(systemName: "star.fill"))
                star.frame = CGRect(x: 4, y: 3, width: 9, height: 9)
                star.tintColor = ThemePalette.accentStrong
                button.addSubview(star)
            }
            shortcutButtons.append(button)
            shortcuts.addSubview(button)
        }
        shortcuts.contentOffset = .zero
        view.setNeedsLayout()
    }

    private func manageShortcuts() {
        guard activeTab == .shortcuts, !didNotifyClosed, localSheet == nil, presentedViewController == nil else { return }
        let editor = KeyboardShelfEditor(shelf: shelf)
        let nav = UINavigationController(rootViewController: editor)
        nav.isModalInPresentation = true
        editor.onClose = { [weak self, weak nav] saved in
            guard let self, let nav, self.localSheet === nav else { return }
            if let saved {
                self.shelf = saved
                self.renderShortcuts()
            }
            nav.dismiss(animated: true) { [weak self] in
                self?.localSheet = nil
                self?.localEditingChanged?()
            }
        }
        localSheet = nav
        localEditingChanged?()
        present(nav, animated: true)
    }

    private func performShortcut(_ entry: KeyboardShelf.Entry) {
        guard activeTab == .shortcuts, !didNotifyClosed, localSheet == nil, presentedViewController == nil,
              !shortcuts.isDragging, !shortcuts.isDecelerating, shelf.entries.contains(entry) else { return }
        switch entry {
        case .chord(let label):
            emit(KeyboardInput.chord(label))
        case .phrase(let name, let text):
            guard let chords = KeyboardInput.phraseChords(text) else { return }
            let alert = UIAlertController(title: "键入「\(name)」？",
                message: "\(text)\n\n请确认电脑已选中输入框，切到美式英文键盘并关闭大写锁定。不会自动按回车。",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "键入", style: .default) { [weak self] _ in
                guard let self, self.activeTab == .shortcuts, !self.didNotifyClosed,
                      self.view.window?.windowScene?.activationState == .foregroundActive else { return }
                for chord in chords { self.emit(chord) }
            })
            present(alert, animated: true)
        }
    }

    private func makeKeypad() -> UIView {
        let rows = KeyboardInput.keypadRows.map { labels in
            let buttons = labels.map { label in
                let button = key(label, action: { [weak self] in
                    guard let self, self.activeTab == .numbers, let code = KeyboardInput.keypadCode(label) else { return }
                    self.emit([code])
                })
                button.accessibilityIdentifier = "keyboardNumpad-\(label)"
                button.accessibilityLabel = label == "Num" ? "数字锁定" : "数字小键盘 \(label)"
                return button
            }
            let row = stack(buttons)
            if labels.first == "0" {
                row.distribution = .fill
                buttons[0].widthAnchor.constraint(equalTo: buttons[1].widthAnchor, multiplier: 2, constant: 4).isActive = true
                buttons[2].widthAnchor.constraint(equalTo: buttons[1].widthAnchor).isActive = true
            }
            return row
        }
        return stack(rows, axis: .vertical)
    }

    private func layoutShortcuts(in frame: CGRect) {
        guard frame.width > 0, !shortcutButtons.isEmpty else { return }
        shortcuts.frame = frame
        let columns = frame.width >= 588 ? 6 : (frame.width >= 288 ? 3 : 2)
        let rows = (shortcutButtons.count + columns - 1) / columns
        let gap: CGFloat = 4
        let width = (frame.width + gap) / CGFloat(columns) - gap
        // Fit whole rows at the top of the list, keeping a 44 pt touch target.
        let visibleRows = max(1, min(rows, Int((frame.height + gap) / (44 + gap))))
        let height = min(64, max(44, (frame.height + gap) / CGFloat(visibleRows) - gap))
        for (index, button) in shortcutButtons.enumerated() {
            button.bounds.size = CGSize(width: width, height: height)
            button.center = CGPoint(x: CGFloat(index % columns) * (width + gap) + width / 2,
                                    y: CGFloat(index / columns) * (height + gap) + height / 2)
        }
        shortcuts.contentSize = CGSize(width: frame.width, height: CGFloat(rows) * (height + gap) - gap)
    }

    private func makeIndicators() {
        indicators.distribution = .fillEqually
        view.addSubview(indicators)
        for index in pages.indices {
            let button = UIButton(type: .custom)
            button.accessibilityLabel = index == 0 ? "字母与数字" : "功能键"
            button.accessibilityIdentifier = "keyboardPage-\(index)"
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let x = self.pager.bounds.width * CGFloat(index)
                self.pager.setContentOffset(CGPoint(x: x, y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
            }, for: .touchUpInside)
            let pill = UIView()
            pill.layer.cornerRadius = 2
            pill.isUserInteractionEnabled = false
            pill.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(pill)
            NSLayoutConstraint.activate([
                pill.widthAnchor.constraint(equalToConstant: 30), pill.heightAnchor.constraint(equalToConstant: 4),
                pill.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                pill.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: compact ? 3 : 0)
            ])
            pills.append(pill)
            indicators.addArrangedSubview(button)
        }
        updateIndicators()
    }

    private func updateIndicators() {
        for (index, pill) in pills.enumerated() {
            pill.backgroundColor = ThemePalette.text.withAlphaComponent(index == page ? 1 : 0.35)
            indicators.arrangedSubviews[index].accessibilityTraits = index == page ? [.button, .selected] : .button
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.bounds.width > 0 else { return }
        let next = scrollView.contentOffset.x >= scrollView.bounds.width / 2 ? 1 : 0
        if next != page { cancelAlternates(); page = next; updateIndicators() }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { cancelAlternates() }

    private func cancelAlternates() {
        for button in alternateButtons { button.cancelAlternate() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let header: CGFloat = safe.height < 245 && !usesSystemInput ? 32 : Self.barHeight
        bar.frame = CGRect(x: 0, y: safe.minY, width: view.bounds.width, height: header)
        close.frame = CGRect(x: safe.maxX - 44, y: 0, width: 44, height: header)
        manage.frame = CGRect(x: safe.maxX - 88, y: 0, width: 44, height: header)
        tabs.frame = CGRect(x: safe.minX, y: 0, width: max(0, safe.width - (manage.isHidden ? 44 : 88)), height: header)
        let width = tabs.bounds.width / CGFloat(Tab.allCases.count)
        let center = tabs.frame.minX + (CGFloat(activeTab.rawValue) + 0.5) * width
        let lineWidth = max(0, min(64, width - 8))
        underline.frame = CGRect(x: center - lineWidth / 2, y: header - 7, width: lineWidth, height: 2)
        guard !usesSystemInput else { return }
        let y = bar.frame.maxY + 4
        let shortcutBottom = compact ? view.bounds.maxY - min(14, max(2, view.safeAreaInsets.bottom)) : safe.maxY - 2
        layoutShortcuts(in: CGRect(x: safe.minX + 6, y: y, width: max(0, safe.width - 12),
                                   height: max(0, shortcutBottom - y)))
        let padWidth = max(0, min(440, safe.width - 12))
        keypad.frame = CGRect(x: safe.midX - padWidth / 2, y: y, width: padWidth, height: max(0, shortcutBottom - y))
        // The PC page strip includes its own bottom spacing. The 4 pt marks end 3 pt above the edge.
        let bottom = compact ? view.bounds.maxY : safe.maxY - 2
        let indicatorHeight: CGFloat = compact ? 16 : (safe.height < 245 ? 14 : 22)
        indicators.frame = CGRect(x: safe.midX - 44, y: bottom - indicatorHeight, width: 88, height: indicatorHeight)
        let target = CGRect(x: safe.minX, y: y, width: safe.width, height: max(0, indicators.frame.minY - y))
        guard pager.frame != target else { return }
        cancelAlternates()
        let selected = page
        if compact {
            let gap: CGFloat = target.height < 180 ? 2 : 4
            for group in verticalStacks { group.spacing = gap }
            functionBlockHeight?.constant = 3 * gap
            // Keep Shift legends clear of the digit on small landscape keyboards.
            let showHints = (target.height >= 180 && target.width >= 340) || target.width >= 420
            for hint in digitHints { hint.isHidden = !showHints }
        }
        pager.frame = target
        pager.contentSize = CGSize(width: target.width * 2, height: target.height)
        for (index, keys) in pages.enumerated() {
            keys.frame = CGRect(x: CGFloat(index) * target.width + 6, y: 0,
                                width: max(0, target.width - 12), height: target.height)
        }
        pager.contentOffset = CGPoint(x: CGFloat(selected) * target.width, y: 0)
    }

    private func select(_ item: Tab) {
        guard !didNotifyClosed else { return }
        if item != activeTab {
            cancelAlternates()
            let wasSystem = usesSystemInput
            activeTab = item
            modifiers.removeAll()
            updateModifiers()
            if wasSystem { input.endInput() }
            updateTab()
            if wasSystem != usesSystemInput { systemModeChanged?(usesSystemInput) }
        }
        if usesSystemInput && !input.beginInput() { select(.pc) }
    }

    private func updateTab() {
        for (index, button) in tabs.arrangedSubviews.enumerated() {
            (button as? UIButton)?.isSelected = index == activeTab.rawValue
        }
        pager.isHidden = activeTab != .pc
        indicators.isHidden = activeTab != .pc
        shortcuts.isHidden = activeTab != .shortcuts
        manage.isHidden = activeTab != .shortcuts
        keypad.isHidden = activeTab != .numbers
        input.isHidden = !usesSystemInput
        view.setNeedsLayout()
        if activeTab == .shortcuts {
            // A locked keychain must never be overwritten with an empty editor.
            if let saved = try? KeyboardShelfStore.read() {
                manage.isEnabled = true
                if saved != shelf { shelf = saved; renderShortcuts() }
            } else {
                manage.isEnabled = false
                if shelf != KeyboardShelf() { shelf = KeyboardShelf(); renderShortcuts() }
                showNotice?("无法读取钥匙串，暂时只显示内置快捷键")
            }
            shortcuts.flashScrollIndicators()
        }
    }

    private func unsupportedText() {
        let hint = "这段文字未发送。输入中文请在电脑端开启拼音，在手机上切到英文键盘输入拼音。"
        if let showNotice { showNotice(hint) }
        else {
            let alert = UIAlertController(title: "远端仅接收键盘按键", message: hint, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "知道了", style: .default))
            present(alert, animated: true)
        }
    }

    func notifyClosed() {
        guard !didNotifyClosed else { return }
        didNotifyClosed = true
        localSheet?.dismiss(animated: false)
        localSheet = nil
        cancelAlternates()
        input.endInput()
        closed(sent)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || (parent == nil && presentingViewController == nil) { notifyClosed() }
    }

    private func emit(_ codes: [String]) {
        guard !didNotifyClosed else { return }
        sent += 1
        send(codes)
    }

    private func press(_ label: String, shifted: Bool) {
        guard !didNotifyClosed, activeTab == .pc,
              !pager.isDragging, !pager.isDecelerating else { return }
        if let code = KeyboardInput.modifiers[label] {
            if let i = modifiers.firstIndex(of: code) { modifiers.remove(at: i) }
            else { modifiers.append(code) }
        } else {
            // Shift the physical key. Looking up "+" or "*" directly would select the numpad.
            var chord = modifiers
            if shifted && !chord.contains("ShiftLeft") { chord.append("ShiftLeft") }
            emit(chord + KeyboardInput.chord(label).filter { !chord.contains($0) })
            guard !modifiers.isEmpty else { return }
            modifiers.removeAll()
        }
        updateModifiers()
    }

    private func updateModifiers() {
        for (button, code) in modifierButtons {
            let active = modifiers.contains(code)
            button.configureBaseColor(active ? ThemePalette.accentPale : ThemePalette.key)
            button.accessibilityTraits = active ? [.button, .selected] : .button
        }
    }

    private func stack(_ views: [UIView], axis: NSLayoutConstraint.Axis = .horizontal) -> UIStackView {
        let group = UIStackView(arrangedSubviews: views)
        group.axis = axis
        group.spacing = 4
        group.distribution = .fillEqually
        if axis == .vertical { verticalStacks.append(group) }
        return group
    }

    private func row(_ labels: [String], raised: Bool = false) -> UIStackView {
        stack(labels.map { key($0, raised: raised) })
    }

    private func letterPage(numbers: UIView) -> UIView {
        let top = row("qwertyuiop".map { String($0) })
        let page = stack([modifierRow(), numbers, top], axis: .vertical)
        for letters in ["asdfghjkl", "zxcvbnm"] {
            // Align actual button bounds, including hit regions, to the ten-key row.
            let container = UIView()
            let keys = row(letters.map { String($0) })
            keys.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(keys)
            page.addArrangedSubview(container)
            NSLayoutConstraint.activate([
                keys.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                keys.topAnchor.constraint(equalTo: container.topAnchor),
                keys.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                keys.arrangedSubviews[0].widthAnchor.constraint(equalTo: top.arrangedSubviews[0].widthAnchor)
            ])
        }
        page.addArrangedSubview(bottomRow())
        return page
    }

    private func modifierRow() -> UIStackView {
        row(["Esc","Ctrl","Shift","Alt","Win","退格"])
    }

    private func bottomRow() -> UIStackView {
        guard compact else { return row(["Tab","Caps","空格","菜单","回车"]) }
        let tab = key("Tab"), caps = key("Caps"), space = key("空格")
        let menu = key("菜单"), enter = key("回车")
        let group = stack([tab, caps, space, menu, enter])
        group.distribution = .fill
        NSLayoutConstraint.activate([
            caps.widthAnchor.constraint(equalTo: tab.widthAnchor),
            menu.widthAnchor.constraint(equalTo: tab.widthAnchor),
            space.widthAnchor.constraint(equalTo: tab.widthAnchor, multiplier: 2.5),
            enter.widthAnchor.constraint(equalTo: tab.widthAnchor, multiplier: 1.5)
        ])
        return group
    }

    private func functionPage() -> UIView {
        let common = modifierRow()
        let symbols = stack(KeyboardInput.symbols.map { key($0.0, hint: $0.1) })
        let num = row(["Num","÷","*","−","Prt","Scr","Pau"])
        let functions = stack((0..<4).map { i in
            row((1...3).map { "F\(i * 3 + $0)" }, raised: true)
        }, axis: .vertical)
        let keypad = stack([key("+"), key("确认")], axis: .vertical)
        let navigation = stack([row(["Ins","Home","PgUp"]), row(["Del","End","PgDn"]),
                                stack([UIView(), key("↑", raised: true), UIView()]),
                                row(["←","↓","→"], raised: true)], axis: .vertical)
        let lower = stack([functions, keypad, navigation])
        lower.distribution = .fill
        let group = stack([common, symbols, num, lower], axis: .vertical)
        group.distribution = .fill
        let blockHeight = lower.heightAnchor.constraint(equalTo: common.heightAnchor, multiplier: 4, constant: 12)
        functionBlockHeight = blockHeight
        NSLayoutConstraint.activate([
            functions.widthAnchor.constraint(equalTo: navigation.widthAnchor),
            keypad.widthAnchor.constraint(equalTo: functions.widthAnchor, multiplier: 2.0 / 3.0),
            symbols.heightAnchor.constraint(equalTo: common.heightAnchor),
            num.heightAnchor.constraint(equalTo: common.heightAnchor),
            blockHeight
        ])
        return group
    }

    private func key(_ label: String, hint: String? = nil, raised: Bool = false,
                     shortcut: String? = nil, action: (() -> Void)? = nil) -> KeyboardPressButton {
        let b = KeyboardPressButton(frame: .zero)
        let icons = ["退格":"delete.left", "↑":"arrow.up", "↓":"arrow.down", "←":"arrow.left", "→":"arrow.right"]
        if shortcut == nil, let name = icons[label] {
            b.setImage(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)), for: .normal)
        } else {
            b.setTitle(shortcut == nil ? (["÷": "/", "−": "-"][label] ?? label) : label, for: .normal)
        }
        b.setTitleColor(ThemePalette.keyText, for: .normal)
        b.setTitleColor(.white, for: .highlighted)
        let isDigit = label.first?.isNumber == true
        b.titleLabel?.font = .systemFont(ofSize: hint == nil ? 13 : (isDigit ? 14 : 16), weight: .medium)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.titleLabel?.minimumScaleFactor = 0.55
        b.tintColor = ThemePalette.keyText
        b.configureBaseColor(raised ? ThemePalette.dynamic(light: 0xF6F7FA, dark: 0x3A3A3C) : ThemePalette.key)
        b.layer.cornerRadius = 5
        b.accessibilityIdentifier = "\(compact ? "compactKey" : "key")-\(label)"
        b.accessibilityLabel = label
        if let shortcut {
            b.accessibilityLabel = "\(shortcut)，\(label)"
            b.titleLabel?.minimumScaleFactor = label.count > 15 ? 0.5 : 0.75
            b.titleLabel?.numberOfLines = 1
            b.layer.cornerRadius = 7
        }
        if action == nil, let code = KeyboardInput.modifiers[label] {
            modifierButtons.append((b, code))
        }
        if let hint {
            let small = UILabel()
            small.font = .systemFont(ofSize: 9)
            small.textColor = ThemePalette.secondaryText
            small.text = hint
            if isDigit { digitHints.append(small) }
            small.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(small)
            NSLayoutConstraint.activate([
                small.topAnchor.constraint(equalTo: b.topAnchor, constant: 1),
                small.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -2)
            ])
            b.configureAlternate(primary: label, legend: small)
            alternateButtons.append(b)
            b.accessibilityHint = "长按输入 \(hint)"
        }
        b.onFeedback = { [weak self] in
            self?.haptic.impactOccurred()
            self?.haptic.prepare()
        }
        b.addAction(UIAction { [weak b] _ in b?.simulatePressDown() }, for: .touchDown)
        b.addAction(UIAction { [weak b] _ in
            if hint != nil { b?.cancelAlternate() } else { b?.simulatePressEnd() }
        }, for: [.touchUpOutside, .touchCancel])
        b.addAction(UIAction { [weak self, weak b] _ in
            guard let shifted = b?.finishPress() else { return }
            if let action { action() }
            else { self?.press(label, shifted: shifted) }
        }, for: .touchUpInside)
        return b
    }
}
