import UIKit

final class KeyboardPressButton: UIButton {
    var onPressDown: (() -> Void)?
    private var baseColor: UIColor = .clear
    private var manualPressed = false
    private var trackingPress = false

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
            setManualPressed(isHighlighted)
        }
    }

    func simulatePressDown() {
        guard !trackingPress else { return }
        trackingPress = true
        setManualPressed(true)
        onPressDown?()
    }
    func simulatePressMove(inside: Bool) { setManualPressed(inside) }
    func simulatePressEnd() {
        trackingPress = false
        setManualPressed(false)
    }
}

final class Keys: UIViewController {
    var send: ([String]) -> Void = { _ in }
    var closed: (Int) -> Void = { _ in }
    var closeRequested: (() -> Void)?
    private let compact: Bool
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var sent = 0
    private var didNotifyClosed = false
    private let rows = UIStackView()
    private let pagePicker = UISegmentedControl(items:["PC","快捷键","功能键"])
    private var modifiers: [String] = []
    private let map = ["Ctrl":"ControlLeft","Alt":"AltLeft","Win":"MetaLeft","Shift":"ShiftLeft",
                       "Esc":"Escape","退格":"Backspace","空格":"Space","回车":"Enter","Del":"Delete",
                       "↑":"ArrowUp","←":"ArrowLeft","↓":"ArrowDown","→":"ArrowRight",
                       "PgUp":"PageUp","PgDn":"PageDown","Caps":"CapsLock","菜单":"ContextMenu"]
    init(compact: Bool = false) {
        self.compact = compact
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    static func compactPanelHeight(for size: CGSize) -> CGFloat {
        let portrait = size.width <= size.height
        return max(180, (size.height * (portrait ? 0.34 : 0.55)).rounded())
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        haptic.prepare()
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        haptic.prepare()
        view.backgroundColor = compact ? ThemePalette.background : ThemePalette.card
        let root = UIStackView()
        root.axis = .vertical; root.spacing = compact ? 4 : 8
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant: compact ? 5 : 8),
            root.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant: compact ? -5 : -8),
            root.topAnchor.constraint(equalTo:safe.topAnchor,constant: compact ? 4 : 10),
            root.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant: compact ? -2 : -5)
        ])
        pagePicker.selectedSegmentIndex = 0
        pagePicker.addAction(UIAction { [weak self] _ in self?.render() }, for:.valueChanged)
        pagePicker.accessibilityIdentifier = compact ? "compactKeyboardPage" : "keyboardPage"
        if compact {
            pagePicker.selectedSegmentTintColor = ThemePalette.accent
            pagePicker.backgroundColor = ThemePalette.field
            pagePicker.setTitleTextAttributes([.foregroundColor: ThemePalette.text,
                                               .font: UIFont.systemFont(ofSize:12,weight:.medium)], for:.normal)
            pagePicker.setTitleTextAttributes([.foregroundColor: UIColor.white,
                                               .font: UIFont.systemFont(ofSize:12,weight:.semibold)], for:.selected)
        }
        let close = action("xmark","关闭键盘") { [weak self] in
            guard let self else { return }
            if self.compact { self.closeRequested?() } else { self.dismiss(animated:true) }
        }
        close.configuration?.baseForegroundColor = ThemePalette.text
        close.accessibilityIdentifier = compact ? "compactKeyboardClose" : "keyboardClose"
        close.widthAnchor.constraint(equalToConstant: compact ? 34 : 44).isActive = true
        let top = UIStackView(arrangedSubviews:[pagePicker,close])
        top.spacing = 4
        top.heightAnchor.constraint(equalToConstant: compact ? 30 : 39).isActive = true
        root.addArrangedSubview(top)
        rows.axis = .vertical; rows.spacing = compact ? 3 : 4; rows.distribution = .fillEqually
        root.addArrangedSubview(rows)
        render()
    }
    func notifyClosed() {
        guard !didNotifyClosed else { return }
        didNotifyClosed = true
        closed(sent)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { notifyClosed() }
    }
    private func code(_ key: String) -> String {
        if key.count == 1, let c = key.first, c.isASCII && (c.isLetter || c.isNumber) {
            return (c.isNumber ? "Digit" : "Key") + key.uppercased()
        }
        return map[key] ?? key
    }
    private func triggerKeyDownFeedback() {
        haptic.impactOccurred()
        haptic.prepare()
    }
    private func press(_ label: String) {
        let parts = label.split(separator:"+").map { code(String($0)) }
        if ["Ctrl","Alt","Shift","Win"].contains(label), let value = parts.first {
            if let i = modifiers.firstIndex(of:value) { modifiers.remove(at:i) }
            else { modifiers.append(value) }
            render()
        } else {
            let all = modifiers + parts.filter { !modifiers.contains($0) }
            let hadModifiers = !modifiers.isEmpty
            sent += 1
            send(all)
            modifiers.removeAll()
            if hadModifiers { render() }
        }
    }
    private func render() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let layout: [[String]]
        if pagePicker.selectedSegmentIndex == 1 {
            modifiers.removeAll()
            layout = [["Ctrl+C","Ctrl+V","Ctrl+X"],["Ctrl+A","Ctrl+Z","Ctrl+S"],
                      ["Alt+F4","Ctrl+W","Win+D"],["Win+Tab","Win+P","Alt+Shift"],
                      ["Alt+Tab","Ctrl+Alt+Del"]]
        } else if pagePicker.selectedSegmentIndex == 2 {
            layout = [["Esc","Ctrl","Shift","Alt","Win","退格"],
                      ["F1","F2","F3","F4","F5","F6"],["F7","F8","F9","F10","F11","F12"],
                      ["Insert","Home","PgUp","Del","End","PgDn"],["←","↑","↓","→","回车"]]
        } else {
            layout = [["Esc","Ctrl","Shift","Alt","Win","退格"]] +
                ["1234567890","qwertyuiop","asdfghjkl","zxcvbnm"].map { $0.map { String($0) } } +
                [["Tab","Caps","空格","菜单","回车"]]
        }
        for labels in layout {
            let row = UIStackView()
            row.spacing = compact ? 3 : 4; row.distribution = .fillEqually
            for key in labels {
                let b = KeyboardPressButton(frame:.zero)
                b.setTitle(key,for:.normal)
                b.setTitleColor(ThemePalette.keyText, for: .normal)
                b.setTitleColor(.white, for: .highlighted)
                b.titleLabel?.font = .systemFont(ofSize: 14, weight: compact ? .medium : .regular)
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.titleLabel?.minimumScaleFactor = 0.55
                b.tintColor = ThemePalette.keyText
                let base = modifiers.contains(code(key)) ? ThemePalette.accentPale : ThemePalette.key
                b.configureBaseColor(base)
                b.layer.cornerRadius = compact ? 5 : 6
                b.accessibilityIdentifier = "\(compact ? "compactKey" : "key")-\(key)"
                if compact { b.accessibilityLabel = key }
                b.onPressDown = { [weak self] in self?.triggerKeyDownFeedback() }
                b.addAction(UIAction { [weak b] _ in
                    guard let b else { return }
                    b.setManualPressed(true)
                    b.onPressDown?()
                }, for: .touchDown)
                b.addAction(UIAction { [weak b] _ in b?.setManualPressed(true) }, for: .touchDragEnter)
                let releaseEvents: [UIControl.Event] = [.touchDragExit, .touchUpInside, .touchUpOutside, .touchCancel]
                for event in releaseEvents {
                    b.addAction(UIAction { [weak b] _ in b?.setManualPressed(false) }, for: event)
                }
                b.addAction(UIAction { [weak self] _ in self?.press(key) },for:.touchUpInside)
                row.addArrangedSubview(b)
            }
            rows.addArrangedSubview(row)
        }
    }
}
