import UIKit

final class ScreenTrimView: UIView {
    static let minimumSide: CGFloat = 24
    let viewport: CGRect
    let visibleBounds: CGRect
    let selectable: CGRect
    private(set) var selection = CGRect.null
    private(set) var normalizedSelection: CGRect?
    private let hintLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)
    private let applyButton = UIButton(type: .system)
    private var dragStart: CGPoint?
    private var dragging = false
    var onCancel: () -> Void = {}
    var onReset: () -> Void = {}
    var onApply: (CGRect) -> Void = { _ in }
    var canApply: Bool {
        guard normalizedSelection != nil, !selection.isNull else { return false }
        return selection.width >= Self.minimumSide && selection.height >= Self.minimumSide
    }

    init(viewport: CGRect, visibleBounds: CGRect, existing: CGRect?) {
        self.viewport = viewport
        self.visibleBounds = visibleBounds
        let left = viewport.minX + visibleBounds.minX * viewport.width
        let top = viewport.minY + visibleBounds.minY * viewport.height
        let width = visibleBounds.width * viewport.width
        let height = visibleBounds.height * viewport.height
        self.selectable = CGRect(x: left, y: top, width: width, height: height)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false
        accessibilityIdentifier = "screenTrim"
        configureControls()
        if let existing {
            let rect = CGRect(x: viewport.minX + existing.minX * viewport.width,
                              y: viewport.minY + existing.minY * viewport.height,
                              width: existing.width * viewport.width,
                              height: existing.height * viewport.height)
            let clipped = rect.intersection(selectable)
            if !clipped.isNull, clipped.width > 0, clipped.height > 0 {
                selection = clipped
                normalizedSelection = normalized(clipped)
            }
        }
        updateState()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func configureControls() {
        hintLabel.font = .systemFont(ofSize: 14, weight: .medium)
        hintLabel.textColor = .white
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 2
        hintLabel.backgroundColor = ThemePalette.scrim.withAlphaComponent(0.86)
        hintLabel.layer.cornerRadius = 12
        hintLabel.layer.cornerCurve = .continuous
        hintLabel.clipsToBounds = true
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hintLabel)
        style(cancelButton, "取消", "trimCancel", filled: false)
        style(resetButton, "恢复自动", "trimReset", filled: false)
        style(applyButton, "应用", "trimApply", filled: true)
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel() }, for: .primaryActionTriggered)
        resetButton.addAction(UIAction { [weak self] _ in self?.onReset() }, for: .primaryActionTriggered)
        applyButton.addAction(UIAction { [weak self] _ in self?.applySelection() }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [cancelButton, resetButton, applyButton])
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let guide = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            hintLabel.topAnchor.constraint(equalTo: guide.topAnchor, constant: 10),
            hintLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -16),
            hintLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            row.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -6),
            row.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    private func style(_ button: UIButton, _ title: String, _ id: String, filled: Bool) {
        var style = filled ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
        style.title = title
        style.cornerStyle = .medium
        if filled {
            style.baseBackgroundColor = mint
            style.baseForegroundColor = .white
        } else {
            style.baseBackgroundColor = mint.withAlphaComponent(0.24)
            style.baseForegroundColor = .white
        }
        button.configuration = style
        button.accessibilityIdentifier = id
    }

    private func snapped(_ point: CGPoint) -> CGPoint {
        let area = selectable
        var x = min(area.maxX, max(area.minX, point.x))
        var y = min(area.maxY, max(area.minY, point.y))
        if abs(x - area.minX) <= 12 { x = area.minX }
        if abs(x - area.maxX) <= 12 { x = area.maxX }
        if abs(y - area.minY) <= 12 { y = area.minY }
        if abs(y - area.maxY) <= 12 { y = area.maxY }
        return CGPoint(x: x, y: y)
    }

    private func normalized(_ rect: CGRect) -> CGRect? {
        guard !rect.isNull, rect.width > 0, rect.height > 0,
              viewport.width > 0, viewport.height > 0 else { return nil }
        let raw = CGRect(x: (rect.minX - viewport.minX) / viewport.width,
                         y: (rect.minY - viewport.minY) / viewport.height,
                         width: rect.width / viewport.width,
                         height: rect.height / viewport.height)
        let clipped = raw.intersection(visibleBounds)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0,
              clipped.minX.isFinite, clipped.minY.isFinite,
              clipped.width.isFinite, clipped.height.isFinite else { return nil }
        return clipped
    }

    func begin(at point: CGPoint) {
        guard selectable.width >= 1, selectable.height >= 1,
              selectable.insetBy(dx: -24, dy: -24).contains(point) else { return }
        let p = snapped(point)
        dragStart = p
        dragging = true
        selection = .null
        normalizedSelection = nil
        updateState()
    }

    func move(to point: CGPoint) {
        guard dragging, let start = dragStart else { return }
        let p = snapped(point)
        let rect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y),
                          width: abs(p.x - start.x), height: abs(p.y - start.y))
        let clipped = rect.intersection(selectable)
        if clipped.isNull || clipped.width <= 0 || clipped.height <= 0 {
            selection = .null
            normalizedSelection = nil
        } else {
            selection = clipped
            normalizedSelection = normalized(clipped)
        }
        updateState()
    }

    func end(at point: CGPoint) {
        if dragging { move(to: point) }
        dragging = false
        dragStart = nil
        updateState()
    }

    func applySelection() {
        guard canApply, let rect = normalizedSelection else { return }
        onApply(rect)
    }

    private func updateState() {
        applyButton.isEnabled = canApply
        if dragging {
            hintLabel.text = "松开后点应用，或拖动重新框选"
        } else if normalizedSelection != nil {
            hintLabel.text = canApply ? "已选范围，可点应用或重新框选" : "范围太小，请重新拖动框选"
        } else {
            hintLabel.text = "拖动框选画面范围，松手后可点应用"
        }
        setNeedsDisplay()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        begin(at: touch.location(in: self))
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        move(to: touch.location(in: self))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { end(at: .zero); return }
        end(at: touch.location(in: self))
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dragging = false
        dragStart = nil
        updateState()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        UIColor.black.withAlphaComponent(0.48).setFill()
        UIRectFill(bounds)
        if !selection.isNull, selection.width > 0, selection.height > 0 {
            context.saveGState()
            context.setBlendMode(.clear)
            UIRectFill(selection)
            context.restoreGState()
            mint.withAlphaComponent(0.16).setFill()
            UIRectFill(selection)
            mint.setStroke()
            let outline = UIBezierPath(rect: selection.insetBy(dx: 1, dy: 1))
            outline.lineWidth = 2
            outline.stroke()
        }
    }
}
