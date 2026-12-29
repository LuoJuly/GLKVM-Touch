import UIKit

final class CircleIconButton: UIButton {
    private let visual = UIView()
    private let icon = UIImageView()
    private let visualDiameter: CGFloat = 40
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        visual.isUserInteractionEnabled = false
        visual.backgroundColor = ThemePalette.card.withAlphaComponent(0.94)
        visual.layer.cornerCurve = .circular
        visual.layer.borderWidth = 0.7
        visual.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        addSubview(visual)
        icon.contentMode = .scaleAspectFit
        icon.isUserInteractionEnabled = false
        visual.addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        visual.backgroundColor = ThemePalette.card.withAlphaComponent(0.94)
        visual.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
    }
    override var isHighlighted: Bool {
        didSet { visual.alpha = isHighlighted ? 0.68 : 1 }
    }
    func setSymbol(_ name: String, tint: UIColor, pointSize: CGFloat = 16, weight: UIImage.SymbolWeight = .medium) {
        icon.image = UIImage(systemName: name,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
        icon.tintColor = tint
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(visualDiameter, max(0, min(bounds.width, bounds.height)))
        visual.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2,
                              width: side, height: side)
        visual.layer.cornerRadius = side / 2
        let glyph = side * 0.44
        icon.frame = CGRect(x: (side - glyph) / 2, y: (side - glyph) / 2,
                            width: glyph, height: glyph)
    }
}

final class LiveFloatingControl: UIView {
    var onStatus: (() -> Void)?
    var onSession: (() -> Void)?
    var sessionAvailable = false {
        didSet {
            guard oldValue != sessionAvailable else { return }
            sessionButton.isHidden = !sessionAvailable || !isExpanded
            sessionButton.isUserInteractionEnabled = !sessionButton.isHidden
            sessionButton.alpha = sessionButton.isHidden ? 0 : 1
            sessionButton.transform = .identity
            setNeedsLayout()
        }
    }
    var onKeyboard: (() -> Void)?
    var onMouse: (() -> Void)?
    var onLock: (() -> Void)?
    var onMore: (() -> Void)?
    var onExpansionChanged: ((Bool) -> Void)?
    private(set) var isExpanded = false
    private let toggleButton = CircleIconButton()
    private let keyboardButton = CircleIconButton()
    private let mouseButton = CircleIconButton()
    private let lockButton = CircleIconButton()
    private let moreButton = CircleIconButton()
    private var autoCollapse: Timer?
    private let statusButton = CircleIconButton()
    private let sessionButton = CircleIconButton()
    private var actionButtons: [CircleIconButton] {
        var actions = [keyboardButton, mouseButton, lockButton, statusButton]
        if sessionAvailable { actions.append(sessionButton) }
        return actions + [moreButton]
    }

    // Keep the toggle at bottom right. Wrap to the left if the keyboard limits height.
    func expandedSize(in space: CGSize) -> CGSize {
        let count = actionButtons.count + 1
        let capacity = max(1, Int((space.height + 4) / 48))
        let columns = (count + capacity - 1) / capacity
        let rows = (count + columns - 1) / columns
        return CGSize(width: min(space.width, CGFloat(columns * 48 - 4)),
                      height: min(space.height, CGFloat(rows * 48 - 4)))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        accessibilityIdentifier = "liveFloatingControl"
        toggleButton.accessibilityIdentifier = "liveFloatingToggle"
        toggleButton.accessibilityLabel = "展开更多操作"
        keyboardButton.accessibilityIdentifier = "liveFloatingKeyboard"
        keyboardButton.accessibilityLabel = "远程键盘"
        mouseButton.accessibilityIdentifier = "liveFloatingMouse"
        mouseButton.accessibilityLabel = "切换到绝对（直接触摸）"
        lockButton.accessibilityIdentifier = "liveFloatingLock"
        lockButton.accessibilityLabel = "锁定显示模式"
        statusButton.accessibilityIdentifier = "liveFloatingStatus"
        statusButton.accessibilityLabel = "连接状态"
        statusButton.setSymbol("wifi", tint: ThemePalette.text)
        sessionButton.accessibilityIdentifier = "liveFloatingSession"
        sessionButton.accessibilityLabel = "会话设置"
        sessionButton.setSymbol("display", tint: ThemePalette.text)
        moreButton.accessibilityIdentifier = "liveFloatingMore"
        moreButton.accessibilityLabel = "更多操作"
        toggleButton.setSymbol("slider.horizontal.3", tint: ThemePalette.accent, pointSize: 16, weight: .semibold)
        keyboardButton.setSymbol("keyboard", tint: ThemePalette.text, pointSize: 18, weight: .medium)
        mouseButton.setSymbol("hand.tap.fill", tint: ThemePalette.text, pointSize: 18, weight: .medium)
        lockButton.setSymbol("lock.fill", tint: ThemePalette.text, pointSize: 17, weight: .medium)
        moreButton.setSymbol("ellipsis", tint: ThemePalette.text, pointSize: 20, weight: .semibold)
        toggleButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setExpanded(!self.isExpanded, animated: true)
        }, for: .touchUpInside)
        keyboardButton.addAction(UIAction { [weak self] _ in self?.onKeyboard?() }, for: .touchUpInside)
        mouseButton.addAction(UIAction { [weak self] _ in self?.onMouse?() }, for: .touchUpInside)
        lockButton.addAction(UIAction { [weak self] _ in self?.onLock?() }, for: .touchUpInside)
        moreButton.addAction(UIAction { [weak self] _ in self?.onMore?() }, for: .touchUpInside)
        statusButton.addAction(UIAction { [weak self] _ in self?.onStatus?() }, for: .touchUpInside)
        sessionButton.addAction(UIAction { [weak self] _ in self?.onSession?() }, for: .touchUpInside)
        addSubview(toggleButton)
        for button in actionButtons + [sessionButton] {
            addSubview(button)
            button.isHidden = true
            button.isUserInteractionEnabled = false
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { autoCollapse?.invalidate() }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        if isExpanded == expanded {
            if expanded { scheduleAutoCollapse() }
            return
        }
        isExpanded = expanded
        invalidateAutoCollapse()
        if expanded { scheduleAutoCollapse() }
        updateToggleAppearance()
        let motion = animated && !UIAccessibility.isReduceMotionEnabled
        actionButtons.forEach {
            $0.isHidden = false
            $0.isUserInteractionEnabled = expanded
        }
        if expanded {
            actionButtons.forEach {
                $0.alpha = motion ? 0 : 1
                $0.transform = motion ? CGAffineTransform(translationX: 0, y: 8) : .identity
            }
        }
        onExpansionChanged?(expanded)
        if motion {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                for button in self.actionButtons {
                    button.alpha = expanded ? 1 : 0
                    button.transform = expanded ? .identity : CGAffineTransform(translationX: 0, y: 8)
                }
                self.layoutIfNeeded()
            } completion: { _ in
                guard !self.isExpanded else { return }
                for button in self.actionButtons {
                    button.isHidden = true
                    button.transform = .identity
                }
            }
        } else {
            actionButtons.forEach {
                $0.alpha = expanded ? 1 : 0
                $0.transform = .identity
                if !expanded { $0.isHidden = true }
            }
        }
    }
    func deactivate() {
        invalidateAutoCollapse()
        guard isExpanded else { return }
        isExpanded = false
        updateToggleAppearance()
        actionButtons.forEach {
            $0.isHidden = true
            $0.isUserInteractionEnabled = false
            $0.alpha = 0
            $0.transform = .identity
        }
    }
    func setDirectTouch(_ direct: Bool, locked: Bool = false, hardware: Bool = false) {
        if hardware {
            mouseButton.accessibilityLabel = "退出外接键鼠模式，恢复触控板"
            mouseButton.accessibilityValue = "当前：外接键鼠"
        } else if locked {
            mouseButton.accessibilityLabel = "绝对（直接触摸，已锁定）"
            mouseButton.accessibilityValue = "当前：绝对（直接触摸）"
        } else {
            mouseButton.accessibilityLabel = direct ? "切换到相对（触控板）" : "切换到绝对（直接触摸）"
            mouseButton.accessibilityValue = direct ? "当前：绝对（直接触摸）" : "当前：相对（触控板）"
        }
        lockButton.setSymbol(locked ? "lock.open.fill" : "lock.fill",
                             tint: locked ? ThemePalette.accent : ThemePalette.text,
                             pointSize: 17, weight: .medium)
        lockButton.accessibilityLabel = locked ? "退出锁定显示模式" : "锁定显示模式"
        lockButton.accessibilityValue = locked ? "已锁定" : "未锁定"
    }
    private func updateToggleAppearance() {
        toggleButton.setSymbol(isExpanded ? "xmark" : "slider.horizontal.3",
                               tint: isExpanded ? ThemePalette.text : ThemePalette.accent,
                               pointSize: 16, weight: .semibold)
        toggleButton.accessibilityLabel = isExpanded ? "收起更多操作" : "展开更多操作"
    }
    private func scheduleAutoCollapse() {
        invalidateAutoCollapse()
        guard isExpanded, window != nil else { return }
        let timer = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
            self?.setExpanded(false, animated: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        autoCollapse = timer
    }
    private func invalidateAutoCollapse() {
        autoCollapse?.invalidate()
        autoCollapse = nil
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            deactivate()
        } else if isExpanded {
            scheduleAutoCollapse()
        }
    }
    private func visibleButtons() -> [CircleIconButton] {
        ([toggleButton] + actionButtons).filter {
            !$0.isHidden && $0.isUserInteractionEnabled && $0.alpha > 0.05
        }
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isHidden && visibleButtons().contains { $0.frame.contains(point) }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }
        for button in visibleButtons().reversed() where button.frame.contains(point) {
            if let hit = button.hitTest(convert(point, to: button), with: event) { return hit }
        }
        return nil
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let buttons = [toggleButton] + Array(actionButtons.reversed())
        let rows = max(1, Int((bounds.height + 4) / 48))
        let columns = (buttons.count + rows - 1) / rows
        let stepX = isExpanded ? (bounds.width + 4) / CGFloat(columns) : 48
        let stepY = (bounds.height + 4) / CGFloat(rows)
        let side = max(0, min(44, stepX - 4, stepY - 4))
        for (index, button) in buttons.enumerated() {
            guard isExpanded || index == 0 else { continue }
            let column = index / rows
            let row = index % rows
            button.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            button.center = CGPoint(x: bounds.width - side / 2 - CGFloat(column) * stepX,
                                    y: bounds.height - side / 2 - CGFloat(row) * stepY)
        }
    }
}

struct LiveMenuAction {
    let id: String
    let icon: String
    let title: String
    let destructive: Bool
    let run: () -> Void
}

typealias LiveMenuTile = LiveMenuRow

final class LiveMenuRow: UIButton {
    private let iconTile = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private let destructive: Bool

    init(action: LiveMenuAction) {
        self.destructive = action.destructive
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        backgroundColor = ThemePalette.cardSecondary
        accessibilityIdentifier = "liveMore-\(action.id)"
        accessibilityLabel = action.title
        isAccessibilityElement = true

        iconTile.isUserInteractionEnabled = false
        iconTile.layer.cornerRadius = 10
        iconTile.layer.cornerCurve = .continuous
        iconTile.translatesAutoresizingMaskIntoConstraints = false
        iconTile.backgroundColor = action.destructive ? ThemePalette.dangerPale : ThemePalette.accentPale
        iconView.image = UIImage(systemName: action.icon,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        iconView.tintColor = action.destructive ? ThemePalette.danger : ThemePalette.accent
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconTile.addSubview(iconView)

        label.text = action.title
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = action.destructive ? ThemePalette.danger : ThemePalette.text
        label.numberOfLines = 2
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.isUserInteractionEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconTile)
        addSubview(label)
        NSLayoutConstraint.activate([
            iconTile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconTile.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconTile.widthAnchor.constraint(equalToConstant: 34),
            iconTile.heightAnchor.constraint(equalToConstant: 34),
            iconView.centerXAnchor.constraint(equalTo: iconTile.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconTile.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: iconTile.trailingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        ])
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }
    var onTap: (() -> Void)?
    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.62 : 1
            backgroundColor = isHighlighted
                ? (destructive ? ThemePalette.dangerPale : ThemePalette.field)
                : ThemePalette.cardSecondary
        }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        iconTile.backgroundColor = destructive ? ThemePalette.dangerPale : ThemePalette.accentPale
        iconView.tintColor = destructive ? ThemePalette.danger : ThemePalette.accent
        label.textColor = destructive ? ThemePalette.danger : ThemePalette.text
        backgroundColor = ThemePalette.cardSecondary
    }
}

final class MoreMenuController: UIViewController {
    private let items: [LiveMenuAction]
    private let backdrop = UIControl()
    private let panel = UIView()
    private let scroll = UIScrollView()
    private let rowsStack = UIStackView()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var closing = false

    init(items: [LiveMenuAction]) {
        self.items = items
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.38)
        backdrop.accessibilityIdentifier = "liveMoreBackdrop"
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(backdrop)

        panel.backgroundColor = ThemePalette.card
        panel.layer.cornerRadius = 20
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 0.7
        panel.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = ThemePalette.scrim.cgColor
        panel.layer.shadowOpacity = 0.18
        panel.layer.shadowRadius = 18
        panel.layer.shadowOffset = CGSize(width: -2, height: 4)
        panel.clipsToBounds = false
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)

        titleLabel.text = "更多操作"
        titleLabel.accessibilityIdentifier = "liveMoreTitle"
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = ThemePalette.text
        closeButton.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)), for: .normal)
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = ThemePalette.field
        closeButton.layer.cornerRadius = 16
        closeButton.accessibilityIdentifier = "liveMoreClose"
        closeButton.accessibilityLabel = "关闭菜单"
        closeButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [titleLabel, spacer, closeButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.heightAnchor.constraint(equalToConstant: 40).isActive = true

        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.axis = .vertical
        rowsStack.spacing = 4
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)
        ])
        let content = UIStackView(arrangedSubviews: [header, scroll])
        content.axis = .vertical
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(content)

        let safe = view.safeAreaLayoutGuide
        let desiredWidth = panel.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: 0.76)
        desiredWidth.priority = UILayoutPriority(998)
        let minWidth = panel.widthAnchor.constraint(greaterThanOrEqualToConstant: 248)
        minWidth.priority = UILayoutPriority(999)
        let fitHeight = scroll.heightAnchor.constraint(equalTo: rowsStack.heightAnchor)
        fitHeight.priority = UILayoutPriority(249)
        let minScrollHeight = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minScrollHeight.priority = UILayoutPriority(250)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            panel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            panel.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 10),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -10),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 310),
            desiredWidth,
            minWidth,
            fitHeight,
            minScrollHeight,
            content.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
            content.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -12)
        ])
        rebuildRows()
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        panel.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.38)
        titleLabel.textColor = ThemePalette.text
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = ThemePalette.field
    }
    @objc private func themeChanged(_ notification: Notification) {
        panel.backgroundColor = ThemePalette.card
        panel.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.38)
        titleLabel.textColor = ThemePalette.text
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = ThemePalette.field
        rebuildRows()
    }

    private func sectionHeader(_ title: String) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = ThemePalette.secondaryText
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        let wrap = UIView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 4),
            label.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor, constant: -4)
        ])
        return wrap
    }

    private func rebuildRows() {
        guard isViewLoaded else { return }
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let panelItems = items.filter { $0.id != "keyboard" && $0.id != "lock" }
        let byID = Dictionary(uniqueKeysWithValues: panelItems.map { ($0.id, $0) })
        var used = Set<String>()
        let groups: [(String, [String])] = [
            ("触控与键鼠", ["trackpad", "hardware", "tools", "lockedGuide"]),
            ("画面与连接", ["reset", "admin", "full"])
        ]
        func addRow(_ action: LiveMenuAction) {
            used.insert(action.id)
            let row = LiveMenuRow(action: action)
            row.onTap = { [weak self] in self?.choose(action.run) }
            rowsStack.addArrangedSubview(row)
        }
        for (title, ids) in groups {
            let groupItems = ids.compactMap { byID[$0] }.filter { !$0.destructive }
            guard !groupItems.isEmpty else { continue }
            rowsStack.addArrangedSubview(sectionHeader(title))
            for item in groupItems { addRow(item) }
        }
        let remaining = panelItems.filter { !$0.destructive && !used.contains($0.id) }
        if !remaining.isEmpty {
            rowsStack.addArrangedSubview(sectionHeader("更多"))
            for item in remaining { addRow(item) }
        }
        let destructive = panelItems.filter { $0.destructive }
        if !destructive.isEmpty {
            let divider = UIView()
            divider.backgroundColor = ThemePalette.border
            divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
            divider.translatesAutoresizingMaskIntoConstraints = false
            let wrap = UIView()
            wrap.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 4),
                divider.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -4),
                divider.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
                divider.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -4)
            ])
            rowsStack.addArrangedSubview(wrap)
            for item in destructive { addRow(item) }
        }
    }

    private func choose(_ run: @escaping () -> Void) {
        guard !closing else { return }
        closing = true
        dismiss(animated: true) { run() }
    }
    private func close() {
        guard !closing else { return }
        closing = true
        dismiss(animated: true)
    }
}
