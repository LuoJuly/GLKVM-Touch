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
        visual.backgroundColor = ThemePalette.floatingButton
        visual.layer.cornerCurve = .circular
        visual.layer.borderWidth = 0.7
        updateBorder()
        addSubview(visual)
        icon.contentMode = .scaleAspectFit
        icon.layer.shadowColor = UIColor.black.cgColor
        icon.layer.shadowOpacity = 0.16
        icon.layer.shadowRadius = 1.5
        icon.layer.shadowOffset = CGSize(width: 0, height: 1)
        icon.isUserInteractionEnabled = false
        visual.addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func updateBorder() {
        visual.layer.borderColor = ThemePalette.text.resolvedColor(with: traitCollection).withAlphaComponent(0.16).cgColor
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }
    override var isHighlighted: Bool {
        didSet { visual.backgroundColor = isHighlighted ? ThemePalette.floatingButtonPressed : ThemePalette.floatingButton }
    }
    func setSymbol(_ name: String, tint: UIColor = ThemePalette.text, pointSize: CGFloat = 16, weight: UIImage.SymbolWeight = .medium) {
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
        let glyph = side * 0.5
        icon.frame = CGRect(x: (side - glyph) / 2, y: (side - glyph) / 2,
                            width: glyph, height: glyph)
    }
}

final class PointerTools: UIView {
    var onRestore: (() -> Void)?
    private let restoreButton = UIButton(type: .system)
    var onMouse: (() -> Void)?
    var onLock: (() -> Void)?
    private let mouseButton = CircleIconButton()
    private let lockButton = CircleIconButton()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        var style = UIButton.Configuration.plain()
        style.title = "恢复"
        style.image = UIImage(systemName: "clock.arrow.circlepath")
        style.imagePadding = 6
        style.baseForegroundColor = ThemePalette.text
        style.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .systemFont(ofSize: 14, weight: .medium)
            return result
        }
        style.background.backgroundColor = ThemePalette.floatingButton
        style.background.strokeColor = ThemePalette.text.withAlphaComponent(0.16)
        style.background.strokeWidth = 0.7
        style.background.backgroundInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)
        style.cornerStyle = .capsule
        restoreButton.configuration = style
        restoreButton.accessibilityIdentifier = "liveRestoreFit"
        restoreButton.accessibilityLabel = "恢复整屏显示"
        restoreButton.isHidden = true
        restoreButton.addAction(UIAction { [weak self] _ in self?.onRestore?() }, for: .touchUpInside)
        addSubview(restoreButton)
        lockButton.accessibilityIdentifier = "liveFloatingLock"
        mouseButton.accessibilityIdentifier = "liveFloatingMouse"
        mouseButton.accessibilityLabel = "打开虚拟鼠标"
        mouseButton.setSymbol("computermouse", pointSize: 19)
        mouseButton.addAction(UIAction { [weak self] _ in self?.onMouse?() }, for: .touchUpInside)
        lockButton.addAction(UIAction { [weak self] _ in self?.onLock?() }, for: .touchUpInside)
        for button in [lockButton, mouseButton] {
            button.accessibilityHint = "拖动可调整本次会话的位置，松手后吸附到右侧"
            let drag = UIPanGestureRecognizer(target: self, action: #selector(moveTool(_:)))
            drag.maximumNumberOfTouches = 1
            drag.cancelsTouchesInView = true
            button.addGestureRecognizer(drag)
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private struct VerticalMetrics {
        let side: CGFloat
        let gap: CGFloat
        let minY: CGFloat
        let maxY: CGFloat
    }

    private struct DragState {
        let button: UIButton
        let startCenter: CGPoint
    }

    var onMove: (() -> Void)?
    private var lockPosition: CGFloat?
    private var mousePosition: CGFloat?
    private var dragState: DragState?
    private var snappingButton: UIButton?
    private var snapGeneration = 0
    private var reserved = CGRect.zero
    override var isHidden: Bool {
        didSet {
            guard isHidden, dragState != nil || snappingButton != nil else { return }
            resetActiveInteraction()
            layoutButtons()
        }
    }
    var restoreFrame: CGRect? {
        isHidden || restoreButton.isHidden ? nil : restoreButton.frame
    }
    var occupied: [CGRect] {
        let controls: [UIButton] = [lockButton, mouseButton, restoreButton]
        return controls.filter { !$0.isHidden }.map { $0.frame }
    }

    var positions: (lock: CGFloat?, mouse: CGFloat?) { (lockPosition, mousePosition) }
    func restorePositions(_ saved: RemotePreferences.Layout) {
        resetActiveInteraction()
        lockPosition = saved.lockY
        mousePosition = saved.mouseY
        layoutButtons()
    }

    func resetPositions() {
        resetActiveInteraction()
        lockPosition = nil
        mousePosition = nil
        layoutButtons()
    }

    func place(in area: CGRect, locked: Bool, mouseVisible: Bool, needsFit: Bool, avoiding menu: CGRect) {
        if frame != area { resetActiveInteraction() }
        frame = area
        restoreButton.frame = CGRect(x: 8, y: 6, width: 86, height: 44)
        restoreButton.isHidden = locked || !needsFit
        reserved = menu.offsetBy(dx: -area.minX, dy: -area.minY)
        lockButton.setSymbol(locked ? "lock.fill" : "lock.open",
                             tint: locked ? ThemePalette.accentStrong : ThemePalette.text, pointSize: 18)
        lockButton.accessibilityLabel = "显示锁定"
        lockButton.accessibilityValue = locked ? "已锁定" : "已解锁"
        lockButton.accessibilityHint = locked ? "轻点解锁，拖动调整位置，松手后靠右" : "轻点锁定，拖动调整位置，松手后靠右"
        mouseButton.isHidden = mouseVisible
        layoutButtons()
    }

    private func resetActiveInteraction() {
        dragState = nil
        cancelSnapAnimations()
    }

    private func cancelSnapAnimations() {
        snapGeneration += 1
        snappingButton?.layer.removeAllAnimations()
        snappingButton = nil
    }

    private func verticalMetrics() -> VerticalMetrics {
        let topMargin: CGFloat = 6
        let bottomMargin: CGFloat = 6
        let fullSide: CGFloat = 44
        let fullGap: CGFloat = 8
        let bottomEdge: CGFloat
        if reserved.isEmpty || reserved.maxX <= bounds.maxX - 54 {
            bottomEdge = bounds.height
        } else {
            bottomEdge = min(bounds.height, reserved.minY)
        }
        let available = max(0, bottomEdge - topMargin - bottomMargin)
        let scale = min(1, available / (fullSide * 2 + fullGap))
        let side = fullSide * scale
        let gap = fullGap * scale
        let half = side / 2
        let minY = topMargin + half
        let maxY = max(minY, bottomEdge - bottomMargin - half)
        return VerticalMetrics(side: side, gap: side + gap, minY: minY, maxY: maxY)
    }

    private func resolvedCenters() -> (side: CGFloat, lock: CGPoint, mouse: CGPoint)? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let metrics = verticalMetrics()
        let lockPreferred = lockPosition.map { $0 * bounds.height } ?? 28
        let mousePreferred = mousePosition.map { $0 * bounds.height } ?? 80
        let lockFirst = lockPreferred <= mousePreferred
        let upperPreferred = lockFirst ? lockPreferred : mousePreferred
        let lowerPreferred = lockFirst ? mousePreferred : lockPreferred
        let upper = min(max(upperPreferred, metrics.minY), max(metrics.minY, metrics.maxY - metrics.gap))
        let lower = min(max(lowerPreferred, upper + metrics.gap), metrics.maxY)
        let lockY = lockFirst ? upper : lower
        let mouseY = lockFirst ? lower : upper
        let centerX = bounds.maxX - 28
        return (metrics.side, CGPoint(x: centerX, y: lockY), CGPoint(x: centerX, y: mouseY))
    }

    private func layoutButtons() {
        guard let resolved = resolvedCenters() else { return }
        let size = CGSize(width: resolved.side, height: resolved.side)
        let dragging = dragState?.button
        if lockButton !== dragging {
            lockButton.bounds = CGRect(origin: .zero, size: size)
            if lockButton !== snappingButton { lockButton.center = resolved.lock }
        }
        if mouseButton !== dragging {
            mouseButton.bounds = CGRect(origin: .zero, size: size)
            if mouseButton !== snappingButton { mouseButton.center = resolved.mouse }
        }
    }

    private func clampedDragY(_ target: CGFloat, other: CGFloat?, metrics: VerticalMetrics) -> CGFloat {
        let minY = metrics.minY
        let maxY = metrics.maxY
        guard let other else { return min(max(target, minY), maxY) }
        let above = (minY, other - metrics.gap)
        let below = (other + metrics.gap, maxY)
        func clamped(_ range: (CGFloat, CGFloat), _ value: CGFloat) -> CGFloat? {
            guard range.0 <= range.1 else { return nil }
            return min(max(value, range.0), range.1)
        }
        if target <= other {
            if let y = clamped(above, target) { return y }
            if let y = clamped(below, target) { return y }
        } else {
            if let y = clamped(below, target) { return y }
            if let y = clamped(above, target) { return y }
        }
        return min(max(target, minY), maxY)
    }

    @discardableResult
    func beginDrag(_ button: UIButton) -> Bool {
        guard bounds.width > 0, bounds.height > 0, dragState == nil,
              button === lockButton || button === mouseButton else { return false }
        cancelSnapAnimations()
        dragState = DragState(button: button, startCenter: button.center)
        return true
    }

    func updateDrag(_ button: UIButton, translation: CGPoint) {
        guard let state = dragState, state.button === button,
              bounds.width > 0, bounds.height > 0 else { return }
        let half = min(button.bounds.width, button.bounds.height) / 2
        let x = clamp(state.startCenter.x + translation.x, half, bounds.width - half)
        let y = clamp(state.startCenter.y + translation.y, half, bounds.height - half)
        button.center = CGPoint(x: x, y: y)
        onMove?()
    }

    func endDrag(_ button: UIButton) {
        guard let state = dragState, state.button === button else { return }
        let metrics = verticalMetrics()
        let other = button === lockButton ? mouseButton : lockButton
        let dropY = clampedDragY(button.center.y, other: other.isHidden ? nil : other.center.y, metrics: metrics)
        let target = CGPoint(x: bounds.maxX - 28, y: dropY)
        dragState = nil
        if bounds.height > 0 {
            let normalized = dropY / bounds.height
            if button === lockButton { lockPosition = normalized } else { mousePosition = normalized }
        }
        cancelSnapAnimations()
        let generation = snapGeneration
        snappingButton = button
        if UIAccessibility.isReduceMotionEnabled || bounds.width <= 0 || bounds.height <= 0 {
            button.center = target
            snappingButton = nil
            onMove?()
            return
        }
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
            button.center = target
        } completion: { [weak self] _ in
            guard let self, self.snapGeneration == generation else { return }
            guard self.snappingButton === button else { return }
            self.snappingButton = nil
            button.center = target
            self.onMove?()
        }
    }

    private func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        guard lower <= upper else { return (lower + upper) / 2 }
        return min(max(value, lower), upper)
    }

    func moveButton(_ button: UIButton, from startY: CGFloat, by deltaY: CGFloat) {
        guard bounds.width > 0, bounds.height > 0, dragState == nil,
              button === lockButton || button === mouseButton else { return }
        cancelSnapAnimations()
        let start = CGPoint(x: button.center.x, y: startY)
        dragState = DragState(button: button, startCenter: start)
        updateDrag(button, translation: CGPoint(x: 0, y: deltaY))
        endDrag(button)
    }

    @objc private func moveTool(_ drag: UIPanGestureRecognizer) {
        guard let button = drag.view as? CircleIconButton else { return }
        switch drag.state {
        case .began:
            guard beginDrag(button) else { return }
            updateDrag(button, translation: drag.translation(in: self))
        case .changed:
            updateDrag(button, translation: drag.translation(in: self))
        case .ended, .cancelled, .failed:
            guard dragState?.button === button else { return }
            updateDrag(button, translation: drag.translation(in: self))
            endDrag(button)
        default:
            break
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        occupied.contains { $0.contains(point) }
    }
}

final class LiveFloatingControl: UIView {
    var onStatus: (() -> Void)?
    var onSession: (() -> Void)?
    var sessionAvailable = false {
        didSet { if sessionAvailable != oldValue { syncVisibility() } }
    }
    private var order = RemotePreferences.defaultTools
    private var autoFold = false
    private var pendingFold: DispatchWorkItem?
    func configure(order: [String], autoFold: Bool) {
        guard order != self.order || autoFold != self.autoFold else { return }
        self.order = RemotePreferences.validTools(order)
        self.autoFold = autoFold
        syncVisibility()
        restartFoldTimer()
    }
    private func syncVisibility() {
        let visible = actionButtons
        for button in [keyboardButton, sessionButton, statusButton, moreButton] {
            button.isHidden = !isExpanded || !visible.contains(button)
            button.isUserInteractionEnabled = !button.isHidden
            button.alpha = button.isHidden ? 0 : 1
            button.transform = .identity
        }
        setNeedsLayout()
    }
    func restartFoldTimer() {
        pendingFold?.cancel()
        pendingFold = nil
        guard autoFold, isExpanded, !UIAccessibility.isVoiceOverRunning else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isHidden else { return }
            if self.actionButtons.contains(where: { $0.isTracking }) { self.restartFoldTimer(); return }
            self.setExpanded(false, animated: true)
        }
        pendingFold = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
    var onKeyboard: (() -> Void)?
    var onMore: (() -> Void)?
    var onExpansionChanged: ((Bool) -> Void)?
    private(set) var isExpanded = false
    private let toggleButton = CircleIconButton()
    private let keyboardButton = CircleIconButton()
    private let moreButton = CircleIconButton()
    private let statusButton = CircleIconButton()
    private let sessionButton = CircleIconButton()
    private var actionButtons: [CircleIconButton] {
        order.compactMap {
            switch $0 {
            case "keyboard": return keyboardButton
            case "status": return statusButton
            case "session": return sessionAvailable ? sessionButton : nil
            case "more": return moreButton
            default: return nil
            }
        }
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
        statusButton.accessibilityIdentifier = "liveFloatingStatus"
        statusButton.accessibilityLabel = "连接状态"
        statusButton.setSymbol("wifi")
        sessionButton.accessibilityIdentifier = "liveFloatingSession"
        sessionButton.accessibilityLabel = "会话设置"
        sessionButton.setSymbol("display")
        moreButton.accessibilityIdentifier = "liveFloatingMore"
        moreButton.accessibilityLabel = "更多操作"
        keyboardButton.setSymbol("keyboard", pointSize: 18, weight: .medium)
        moreButton.setSymbol("ellipsis", pointSize: 20, weight: .semibold)
        toggleButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setExpanded(!self.isExpanded, animated: true)
        }, for: .touchUpInside)
        keyboardButton.addAction(UIAction { [weak self] _ in self?.onKeyboard?() }, for: .touchUpInside)
        moreButton.addAction(UIAction { [weak self] _ in self?.onMore?() }, for: .touchUpInside)
        statusButton.addAction(UIAction { [weak self] _ in self?.onStatus?() }, for: .touchUpInside)
        sessionButton.addAction(UIAction { [weak self] _ in self?.onSession?() }, for: .touchUpInside)
        addSubview(toggleButton)
        for button in actionButtons + [sessionButton] {
            addSubview(button)
            button.addAction(UIAction { [weak self] _ in self?.restartFoldTimer() }, for: .touchDown)
            button.isHidden = true
            button.isUserInteractionEnabled = false
        }
        setExpanded(true, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setExpanded(_ expanded: Bool, animated: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        restartFoldTimer()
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
    private func updateToggleAppearance() {
        toggleButton.setSymbol(isExpanded ? "xmark" : "slider.horizontal.3",
                               tint: isExpanded ? ThemePalette.text : ThemePalette.accentStrong,
                               pointSize: 16, weight: .semibold)
        toggleButton.accessibilityLabel = isExpanded ? "收起更多操作" : "展开更多操作"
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
        heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        backgroundColor = ThemePalette.cardSecondary.withAlphaComponent(0.62)
        accessibilityIdentifier = "liveMore-\(action.id)"
        accessibilityLabel = action.title
        isAccessibilityElement = true

        iconTile.isUserInteractionEnabled = false
        iconTile.layer.cornerRadius = 10
        iconTile.layer.cornerCurve = .continuous
        iconTile.translatesAutoresizingMaskIntoConstraints = false
        iconTile.backgroundColor = action.destructive ? ThemePalette.dangerPale : ThemePalette.field
        iconView.image = UIImage(systemName: action.icon,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        iconView.tintColor = action.destructive ? ThemePalette.danger : ThemePalette.text
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconTile.addSubview(iconView)

        label.text = action.title
        label.font = .systemFont(ofSize: 14, weight: .medium)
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
            iconTile.widthAnchor.constraint(equalToConstant: 30),
            iconTile.heightAnchor.constraint(equalToConstant: 30),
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
                : ThemePalette.cardSecondary.withAlphaComponent(0.62)
        }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        iconTile.backgroundColor = destructive ? ThemePalette.dangerPale : ThemePalette.field
        iconView.tintColor = destructive ? ThemePalette.danger : ThemePalette.text
        label.textColor = destructive ? ThemePalette.danger : ThemePalette.text
        backgroundColor = ThemePalette.cardSecondary.withAlphaComponent(0.62)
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
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.10)
        backdrop.accessibilityIdentifier = "liveMoreBackdrop"
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        view.addSubview(backdrop)

        panel.backgroundColor = ThemePalette.card.withAlphaComponent(0.86)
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
        closeButton.backgroundColor = .clear
        closeButton.accessibilityIdentifier = "liveMoreClose"
        closeButton.accessibilityLabel = "关闭菜单"
        closeButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [titleLabel, spacer, closeButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 8
        header.heightAnchor.constraint(equalToConstant: 44).isActive = true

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
        let desiredWidth = panel.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: 0.72)
        desiredWidth.priority = UILayoutPriority(998)
        let minWidth = panel.widthAnchor.constraint(greaterThanOrEqualToConstant: 236)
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
            panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -60),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            panel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            panel.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 10),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -10),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 284),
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
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.10)
        titleLabel.textColor = ThemePalette.text
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = .clear
    }
    @objc private func themeChanged(_ notification: Notification) {
        panel.backgroundColor = ThemePalette.card.withAlphaComponent(0.86)
        panel.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        backdrop.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.10)
        titleLabel.textColor = ThemePalette.text
        closeButton.tintColor = ThemePalette.secondaryText
        closeButton.backgroundColor = .clear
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
        // Keep frequent actions within reach, even on short landscape screens.
        for ids in [["snapshot", "transfer"], ["pip", "record"]] {
            let pair = ids.compactMap { byID[$0] }
            guard pair.count == 2, !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { continue }
            let row = UIStackView()
            row.spacing = 6
            row.distribution = .fillEqually
            for item in pair {
                used.insert(item.id)
                var style = UIButton.Configuration.filled()
                style.cornerStyle = .medium
                style.baseBackgroundColor = ThemePalette.field.withAlphaComponent(0.86)
                style.baseForegroundColor = ThemePalette.text
                style.title = item.id == "transfer" ? "粘贴与传输" : item.title
                style.image = UIImage(systemName: item.icon)
                style.imagePlacement = .top
                style.imagePadding = 5
                style.contentInsets = .init(top: 9, leading: 3, bottom: 9, trailing: 3)
                style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
                    var result = attrs
                    result.font = .systemFont(ofSize: 13, weight: .medium)
                    return result
                }
                let button = UIButton(configuration: style, primaryAction: UIAction { [weak self] _ in self?.choose(item.run) })
                button.accessibilityIdentifier = "liveMore-" + item.id
                button.accessibilityLabel = item.title
                row.addArrangedSubview(button)
            }
            rowsStack.addArrangedSubview(row)
        }
        let groups: [(String, [String])] = [
            ("触控与键鼠", ["hiddenKeyboard", "hardware", "tools", "transfer", "lockedGuide"]),
            ("画面与设备", ["hiddenSession", "status", "snapshot", "pip", "record", "reset", "accessories", "admin"]),
            ("网页", ["full", "back", "reload"])
        ]
        func addRow(_ action: LiveMenuAction) {
            used.insert(action.id)
            let row = LiveMenuRow(action: action)
            row.onTap = { [weak self] in self?.choose(action.run) }
            rowsStack.addArrangedSubview(row)
        }
        for (title, ids) in groups {
            let groupItems = ids.compactMap { byID[$0] }.filter { !$0.destructive && !used.contains($0.id) }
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

    override func accessibilityPerformEscape() -> Bool { close(); return true }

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
