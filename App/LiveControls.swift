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
        visual.backgroundColor = UIColor(red:0.055, green:0.065, blue:0.085, alpha:0.92)
        visual.layer.cornerCurve = .circular
        visual.layer.borderWidth = 0.7
        visual.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        addSubview(visual)
        icon.contentMode = .scaleAspectFit
        icon.isUserInteractionEnabled = false
        visual.addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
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
    static let expandedHeight: CGFloat = 44 * 4 + 6 * 3
    var onKeyboard: (() -> Void)?
    var onMouse: (() -> Void)?
    var onMore: (() -> Void)?
    var onExpansionChanged: ((Bool) -> Void)?
    private(set) var isExpanded = false
    private let toggleButton = CircleIconButton()
    private let keyboardButton = CircleIconButton()
    private let mouseButton = CircleIconButton()
    private let moreButton = CircleIconButton()
    private var autoCollapse: Timer?
    private var actionButtons: [CircleIconButton] { [keyboardButton, mouseButton, moreButton] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        accessibilityIdentifier = "liveFloatingControl"
        toggleButton.accessibilityIdentifier = "liveFloatingToggle"
        toggleButton.accessibilityLabel = "展开快捷控制"
        keyboardButton.accessibilityIdentifier = "liveFloatingKeyboard"
        keyboardButton.accessibilityLabel = "远程键盘"
        mouseButton.accessibilityIdentifier = "liveFloatingMouse"
        mouseButton.accessibilityLabel = "切换到直接触摸"
        moreButton.accessibilityIdentifier = "liveFloatingMore"
        moreButton.accessibilityLabel = "更多操作"
        toggleButton.setSymbol("slider.horizontal.3", tint: mint, pointSize: 16, weight: .semibold)
        keyboardButton.setSymbol("keyboard", tint: .white, pointSize: 18, weight: .medium)
        mouseButton.setSymbol("hand.tap.fill", tint: .white, pointSize: 18, weight: .medium)
        moreButton.setSymbol("ellipsis", tint: .white, pointSize: 20, weight: .semibold)
        toggleButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setExpanded(!self.isExpanded, animated: true)
        }, for: .touchUpInside)
        keyboardButton.addAction(UIAction { [weak self] _ in self?.onKeyboard?() }, for: .touchUpInside)
        mouseButton.addAction(UIAction { [weak self] _ in self?.onMouse?() }, for: .touchUpInside)
        moreButton.addAction(UIAction { [weak self] _ in self?.onMore?() }, for: .touchUpInside)
        [toggleButton, moreButton, mouseButton, keyboardButton].forEach(addSubview)
        actionButtons.forEach { $0.isHidden = true; $0.isUserInteractionEnabled = false }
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
    func setDirectTouch(_ direct: Bool) {
        mouseButton.accessibilityLabel = direct ? "恢复触控板模式" : "切换到直接触摸"
    }
    private func updateToggleAppearance() {
        toggleButton.setSymbol(isExpanded ? "xmark" : "slider.horizontal.3",
                               tint: isExpanded ? .white : mint,
                               pointSize: 16, weight: .semibold)
        toggleButton.accessibilityLabel = isExpanded ? "收起快捷控制" : "展开快捷控制"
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
        [toggleButton, moreButton, mouseButton, keyboardButton].filter {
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
        let side: CGFloat = 44
        let width = bounds.width
        func place(_ button: CircleIconButton, side: CGFloat, y: CGFloat) {
            button.bounds = CGRect(origin: .zero, size: CGSize(width: side, height: side))
            button.center = CGPoint(x: width / 2, y: y + side / 2)
        }
        place(toggleButton, side: side, y: max(0, bounds.height - side))
        let area = max(0, bounds.height - side)
        let step = area / 3
        guard step > 0 else {
            actionButtons.forEach { $0.bounds = .zero }
            return
        }
        let itemSide = min(side, step)
        let order: [CircleIconButton] = [moreButton, mouseButton, keyboardButton]
        for (index, button) in order.enumerated() {
            let y = max(0, area - CGFloat(index + 1) * step)
            place(button, side: itemSide, y: y)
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

final class LiveMenuTile: UIButton {
    private let iconView = UIImageView()
    private let label = UILabel()
    private let destructive: Bool
    init(action: LiveMenuAction) {
        self.destructive = action.destructive
        super.init(frame: .zero)
        backgroundColor = action.destructive
            ? UIColor.systemRed.withAlphaComponent(0.20)
            : UIColor.white.withAlphaComponent(0.13)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        layer.borderColor = (action.destructive
            ? UIColor.systemRed.withAlphaComponent(0.48)
            : UIColor.white.withAlphaComponent(0.20)).cgColor
        accessibilityIdentifier = "liveMore-\(action.id)"
        accessibilityLabel = action.title
        isAccessibilityElement = true
        iconView.image = UIImage(systemName: action.icon,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium))
        iconView.tintColor = action.destructive ? .systemRed : .white
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        label.text = action.title
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = action.destructive ? .systemRed : .white
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.72
        label.isUserInteractionEnabled = false
        let stack = UIStackView(arrangedSubviews: [iconView, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -3)
        ])
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }
    var onTap: (() -> Void)?
    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.65 : 1 }
    }
}

final class MoreMenuController: UIViewController {
    private let items: [LiveMenuAction]
    private let backdrop = UIControl()
    private let card = UIView()
    private let scroll = UIScrollView()
    private let grid = UIStackView()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private var closing = false
    private var lastLandscape: Bool?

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
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.48)
        backdrop.accessibilityIdentifier = "liveMoreBackdrop"
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(backdrop)
        card.backgroundColor = UIColor(red:0.065, green:0.075, blue:0.10, alpha:0.995)
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.8
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        titleLabel.text = "快捷控制"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white
        closeButton.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)), for: .normal)
        closeButton.tintColor = UIColor.white.withAlphaComponent(0.72)
        closeButton.accessibilityIdentifier = "liveMoreClose"
        closeButton.accessibilityLabel = "关闭菜单"
        closeButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [titleLabel, closeButton])
        header.axis = .horizontal
        header.alignment = .center
        header.distribution = .fill
        header.heightAnchor.constraint(equalToConstant: 40).isActive = true
        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        grid.axis = .vertical
        grid.spacing = 6
        grid.distribution = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        NSLayoutConstraint.activate([
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)
        ])
        let content = UIStackView(arrangedSubviews: [header, scroll])
        content.axis = .vertical
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        let safe = view.safeAreaLayoutGuide
        let preferredWidth = card.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -24)
        preferredWidth.priority = .defaultHigh
        let cappedWidth = card.widthAnchor.constraint(equalToConstant: 430)
        cappedWidth.priority = .defaultLow
        let fitHeight = scroll.heightAnchor.constraint(equalTo: grid.heightAnchor)
        fitHeight.priority = UILayoutPriority(750)
        let minScrollHeight = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minScrollHeight.priority = UILayoutPriority(500)
        NSLayoutConstraint.activate([
            fitHeight,
            minScrollHeight,
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
            card.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 10),
            card.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -10),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 430),
            preferredWidth,
            cappedWidth,
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
        rebuildGrid()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let landscape = view.bounds.width > view.bounds.height
        if lastLandscape != landscape {
            lastLandscape = landscape
            rebuildGrid()
        }
    }
    private func rebuildGrid() {
        guard isViewLoaded else { return }
        let landscape = view.bounds.width > view.bounds.height
        lastLandscape = landscape
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let regular = items.filter { !$0.destructive }
        let destructive = items.filter { $0.destructive }
        let columns = landscape ? 3 : 2
        let tileHeight: CGFloat = landscape ? 46 : 54
        grid.spacing = landscape ? 5 : 7
        var index = 0
        while index < regular.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = landscape ? 5 : 7
            row.distribution = .fillEqually
            var added = 0
            while added < columns {
                if index < regular.count {
                    let action = regular[index]
                    let tile = LiveMenuTile(action: action)
                    tile.heightAnchor.constraint(equalToConstant: tileHeight).isActive = true
                    tile.onTap = { [weak self] in self?.choose(action.run) }
                    row.addArrangedSubview(tile)
                    index += 1
                } else {
                    let placeholder = UIView()
                    placeholder.heightAnchor.constraint(equalToConstant: tileHeight).isActive = true
                    row.addArrangedSubview(placeholder)
                }
                added += 1
            }
            grid.addArrangedSubview(row)
        }
        for action in destructive {
            let divider = UIView()
            divider.backgroundColor = UIColor.white.withAlphaComponent(0.10)
            divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
            grid.addArrangedSubview(divider)
            let tile = LiveMenuTile(action: action)
            tile.heightAnchor.constraint(equalToConstant: 46).isActive = true
            tile.onTap = { [weak self] in self?.choose(action.run) }
            grid.addArrangedSubview(tile)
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
