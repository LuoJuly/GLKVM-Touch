import UIKit

let mint = ThemePalette.accent
let ink = ThemePalette.background

struct Motion {
    static func clamp(_ p: CGPoint, size: CGSize, to bounds: CGRect) -> CGPoint {
        CGPoint(x: max(bounds.minX, min(bounds.maxX - size.width, p.x)),
                y: max(bounds.minY, min(bounds.maxY - size.height, p.y)))
    }
}

struct Command {
    let op: String
    var x: CGFloat = 0
    var y: CGFloat = 0
    var button = 0
    var codes: [String] = []
    var json: [String: Any] { ["op": op, "x": x, "y": y, "button": button, "codes": codes] }
}

enum TrackpadMotion {
    static let minGain: CGFloat = 0.35
    static let maxGain: CGFloat = 3.2
    static let referenceSpeed: CGFloat = 1400

    static func gain(pointsPerSecond: CGFloat, sensitivity: CGFloat = 1) -> CGFloat {
        let speed = abs(pointsPerSecond.isFinite ? pointsPerSecond : 0)
        let normalized = min(1, max(0, speed / referenceSpeed))
        let base = 0.45 + 1.95 * CGFloat(pow(Double(normalized), 0.8))
        let scale = sensitivity.isFinite ? max(0.35, min(2.2, sensitivity)) : 1
        return min(maxGain, max(minGain, base * min(1.8, scale)))
    }

    static func accelerated(delta: CGPoint, dt: TimeInterval, sensitivity: CGFloat = 1) -> CGPoint {
        let dx = delta.x.isFinite ? delta.x : 0
        let dy = delta.y.isFinite ? delta.y : 0
        guard dx != 0 || dy != 0 else { return .zero }
        let step = min(0.12, max(1.0 / 240.0, dt.isFinite ? dt : 1.0 / 60.0))
        let speed = hypot(dx, dy) / CGFloat(step)
        let g = gain(pointsPerSecond: speed, sensitivity: sensitivity)
        return CGPoint(x: dx * g, y: dy * g)
    }
}

enum TrackpadScroll {
    static let deadzone: CGFloat = 8
    static let maxRate: CGFloat = 56

    static func rate(displacement: CGFloat, speed: CGFloat = 1) -> CGFloat {
        let value = abs(displacement.isFinite ? displacement : 0)
        guard value > deadzone else { return 0 }
        let scaled = (value - deadzone) / 24
        let base = max(0.65, scaled * scaled)
        let multiplier = max(0.25, min(2.5, speed.isFinite ? speed : 1))
        return min(maxRate, base * multiplier)
    }

    static func sign(displacement: CGFloat) -> CGFloat {
        guard abs(displacement) > deadzone else { return 0 }
        return displacement > 0 ? 1 : -1
    }

    static func signedRate(displacement: CGFloat, speed: CGFloat = 1) -> CGFloat {
        let direction = sign(displacement: displacement)
        guard direction != 0 else { return 0 }
        return rate(displacement: displacement, speed: speed) * direction
    }
}

private func stationaryReference(for view: UIView) -> UIView {
    if let window = view.window { return window }
    var root: UIView = view
    while let parent = root.superview { root = parent }
    return root
}

private enum TrackpadAppearance {
    // Both parts of the mouse sit on white, even when the surrounding UI is dark.
    static let surfaceFill = UIColor.white.withAlphaComponent(0.68)
    static let controlFill = UIColor.clear
    static let outline = UIColor(white: 0.45, alpha: 0.38)
    static let activeOutlineAlpha: CGFloat = 0.85

    private static let light = UITraitCollection(userInterfaceStyle: .light)
    static let foreground = ThemePalette.text.resolvedColor(with: light)
    static let accent = ThemePalette.accentStrong.resolvedColor(with: light)

    static func applyHalo(to layer: CALayer, traits: UITraitCollection, opacity: Float) {
        layer.shadowColor = UIColor.white.cgColor
        layer.shadowOpacity = opacity
        layer.shadowRadius = 1
        layer.shadowOffset = .zero
        layer.rasterizationScale = max(1, traits.displayScale)
    }
}

private final class TrackpadDockButton: UIButton {
    static let hitSize: CGFloat = 44
    static let diskDiameter: CGFloat = 20
    static let markSize: CGFloat = 10
    static let cornerGap = CGPoint(x: 12, y: 6)
    static let diskInset: CGFloat = 18
    var expandTarget = CGRect.zero

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && !expandTarget.contains(point)
    }

    private let diskLayer = CAShapeLayer()
    private let markLayer = CAShapeLayer()

    var leftHanded = false {
        didSet {
            guard leftHanded != oldValue else { return }
            setNeedsLayout()
        }
    }

    var visualCenter: CGPoint {
        let radius = Self.diskDiameter / 2
        // Keep the 44 pt target in the original gutter as the disk moves outward.
        let inset = Self.diskInset
        return CGPoint(x: leftHanded ? bounds.width - inset : inset, y: radius)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        layer.masksToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        diskLayer.masksToBounds = false
        markLayer.masksToBounds = false
        markLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(diskLayer)
        layer.addSublayer(markLayer)
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            applyAppearance()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = visualCenter
        let diskSide = Self.diskDiameter
        let markSide = Self.markSize
        let diskBounds = CGRect(x: 0, y: 0, width: diskSide, height: diskSide)
        let markBounds = CGRect(x: 0, y: 0, width: markSide, height: markSide)
        let half = markSide / 2 - 0.5
        let markCenter = CGPoint(x: markBounds.midX, y: markBounds.midY)
        let markPath = UIBezierPath()
        markPath.move(to: CGPoint(x: markCenter.x - half, y: markCenter.y - half))
        markPath.addLine(to: CGPoint(x: markCenter.x + half, y: markCenter.y + half))
        markPath.move(to: CGPoint(x: markCenter.x - half, y: markCenter.y + half))
        markPath.addLine(to: CGPoint(x: markCenter.x + half, y: markCenter.y - half))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        diskLayer.bounds = diskBounds
        diskLayer.position = center
        diskLayer.path = UIBezierPath(ovalIn: diskBounds).cgPath
        markLayer.bounds = markBounds
        markLayer.position = center
        markLayer.path = markPath.cgPath
        markLayer.lineWidth = 1.5
        markLayer.lineCap = .round
        markLayer.lineJoin = .round
        CATransaction.commit()
    }

    private func applyAppearance() {
        let traits = traitCollection
        let disk = UIColor(white: 0.42, alpha: isHighlighted ? 0.74 : 0.50)
            .resolvedColor(with: traits)
        let scale = max(1, traits.displayScale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        diskLayer.fillColor = disk.cgColor
        diskLayer.contentsScale = scale
        markLayer.strokeColor = UIColor.white.cgColor
        markLayer.contentsScale = scale
        markLayer.shadowColor = UIColor.black.cgColor
        markLayer.shadowOpacity = 0.45
        markLayer.shadowRadius = 1.2
        markLayer.shadowOffset = .zero
        markLayer.rasterizationScale = scale
        CATransaction.commit()
    }
}

final class TrackpadControlButton: UIControl {
    var onDown: ((CGPoint) -> Void)?
    var onMove: ((CGPoint, CGPoint, TimeInterval) -> Void)?
    var onUp: (() -> Void)?
    private let caption = UILabel()
    private var trackingTouch = false
    private var lastPoint: CGPoint = .zero
    private var lastTime: TimeInterval = 0
    private var previousHighlight = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        caption.font = .systemFont(ofSize: 16, weight: .bold)
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        caption.backgroundColor = .clear
        addSubview(caption)
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, identifier: String, label: String) {
        caption.text = title
        accessibilityIdentifier = identifier
        accessibilityLabel = label
    }

    func setJoinedCorners(_ corners: CACornerMask) {
        layer.maskedCorners = corners
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        caption.frame = bounds.insetBy(dx: 4, dy: 4)
    }

    private func applyAppearance() {
        let traits = traitCollection
        let accent = TrackpadAppearance.accent
        let outline = (isHighlighted ? accent.withAlphaComponent(TrackpadAppearance.activeOutlineAlpha)
                                     : TrackpadAppearance.outline).resolvedColor(with: traits)
        caption.textColor = TrackpadAppearance.foreground
        TrackpadAppearance.applyHalo(to: caption.layer, traits: traits, opacity: 0.85)
        backgroundColor = isHighlighted ? accent.withAlphaComponent(0.26) : TrackpadAppearance.controlFill
        layer.borderColor = outline.cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != previousHighlight else { return }
            previousHighlight = isHighlighted
            applyAppearance()
        }
    }

    private func stationary(_ touch: UITouch) -> CGPoint {
        touch.location(in: stationaryReference(for: self))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        trackingTouch = true
        lastPoint = stationary(touch)
        lastTime = touch.timestamp
        isHighlighted = true
        onDown?(lastPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingTouch, let touch = touches.first else { return }
        let point = stationary(touch)
        let delta = CGPoint(x: point.x - lastPoint.x, y: point.y - lastPoint.y)
        lastPoint = point
        lastTime = touch.timestamp
        onMove?(delta, point, touch.timestamp)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finishTracking() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finishTracking() }

    func cancel() { finishTracking() }

    private func finishTracking() {
        guard trackingTouch else { return }
        trackingTouch = false
        isHighlighted = false
        onUp?()
    }
}

final class ThumbMovePad: UIControl {
    var onDragBegan: (() -> Void)?
    var onDrag: ((CGPoint, TimeInterval) -> Void)?
    var onDragEnded: (() -> Void)?
    var onTap: ((Int) -> Void)?
    var onRightClick: (() -> Void)?
    var onLongPressBegan: (() -> Void)?
    var onLongPressMoved: ((CGPoint, TimeInterval) -> Void)?
    var onLongPressEnded: (() -> Void)?
    let dotsLayer = CAShapeLayer()

    private(set) var isTrackingTouch = false
    private var lastPoint = CGPoint.zero
    private var moved = false
    private var longPressed = false
    private var touchStart: TimeInterval = 0
    private var drawnBounds = CGRect.null
    private var dotsReady = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        dotsReady = true
        isMultipleTouchEnabled = false
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.8
        layer.masksToBounds = true
        dotsLayer.frame = bounds
        layer.addSublayer(dotsLayer)
        isAccessibilityElement = true
        accessibilityIdentifier = "trackpadMovePad"
        accessibilityLabel = "移动和点击"
        accessibilityHint = "直接拖动移动指针，短按后拖动框选，原地长按松开右击"
        accessibilityTraits = [.button]
        applyAppearance()
        updateDots()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var bounds: CGRect {
        didSet {
            guard dotsReady, bounds != oldValue else { return }
            updateDots()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateDots()
    }

    private func stationary(_ touch: UITouch) -> CGPoint {
        touch.location(in: stationaryReference(for: self))
    }

    private func applyAppearance() {
        let active = isHighlighted || longPressed
        let traits = traitCollection
        let accent = TrackpadAppearance.accent
        let outline = (active ? accent.withAlphaComponent(TrackpadAppearance.activeOutlineAlpha)
                              : TrackpadAppearance.outline).resolvedColor(with: traits)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = active ? accent.withAlphaComponent(0.18) : TrackpadAppearance.controlFill
        layer.borderWidth = 0.8
        layer.borderColor = outline.cgColor
        dotsLayer.fillColor = accent.withAlphaComponent(active ? 0.95 : 0.72).cgColor
        dotsLayer.shadowColor = UIColor.white.cgColor
        dotsLayer.shadowOpacity = 0.6
        dotsLayer.shadowRadius = 0.8
        dotsLayer.shadowOffset = .zero
        dotsLayer.rasterizationScale = max(1, traits.displayScale)
        CATransaction.commit()
    }

    private func updateDots() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotsLayer.frame = bounds
        if bounds != drawnBounds || dotsLayer.path == nil {
            let spacing: CGFloat = 9
            let dot: CGFloat = 3.2
            let path = UIBezierPath()
            for dy in [-spacing, 0, spacing] {
                for dx in [-spacing, 0, spacing] {
                    path.append(UIBezierPath(ovalIn: CGRect(
                        x: bounds.midX + dx - dot / 2,
                        y: bounds.midY + dy - dot / 2,
                        width: dot, height: dot)))
                }
            }
            dotsLayer.path = path.cgPath
            drawnBounds = bounds
        }
        CATransaction.commit()
    }

    override var isHighlighted: Bool {
        didSet { applyAppearance() }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        isTrackingTouch = true
        lastPoint = stationary(touch)
        moved = false
        longPressed = false
        isHighlighted = true
        onDragBegan?()
        touchStart = touch.timestamp
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTrackingTouch, let touch = touches.first else { return }
        let point = stationary(touch)
        let delta = CGPoint(x: point.x - lastPoint.x, y: point.y - lastPoint.y)
        if !moved {
            guard hypot(delta.x, delta.y) >= DesktopPressRules.slop else { return }
            moved = true
            lastPoint = point
            longPressed = touch.timestamp - touchStart >= DesktopPressRules.dragDelay
            if longPressed {
                onLongPressBegan?()
                onLongPressMoved?(delta, touch.timestamp)
            } else {
                onDrag?(delta, touch.timestamp)
            }
            return
        }
        guard delta != .zero else { return }
        lastPoint = point
        if longPressed {
            onLongPressMoved?(delta, touch.timestamp)
        } else {
            onDrag?(delta, touch.timestamp)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTrackingTouch else { return }
        if !moved, let touch = touches.first {
            let end = stationary(touch)
            if hypot(end.x - lastPoint.x, end.y - lastPoint.y) < DesktopPressRules.slop {
                if touch.timestamp - touchStart >= DesktopPressRules.rightClickDelay { onRightClick?() }
                else { onTap?(1) }
            }
        }
        finishTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTracking()
    }

    func cancel() {
        finishTracking()
    }

    private func finishTracking() {
        guard isTrackingTouch else { return }
        isTrackingTouch = false
        let wasLongPress = longPressed
        isHighlighted = false
        longPressed = false
        applyAppearance()
        if wasLongPress { onLongPressEnded?() }
        onDragEnded?()
    }
}

final class ThumbScrollPad: UIControl {
    private static let wheelColor = UIColor(rgb: 0x33363C)
    static let wheelImage: UIImage = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 22))
        return renderer.image { _ in
            ThumbScrollPad.wheelColor.setStroke()
            let body = CGRect(x: 1.5, y: 1, width: 13, height: 20)
            let rim = UIBezierPath(roundedRect: body, cornerRadius: 6.5)
            rim.lineWidth = 1.9
            rim.stroke()
            let grooves = UIBezierPath()
            grooves.lineWidth = 1.6
            grooves.lineCapStyle = .round
            for offset: CGFloat in [-3.5, 0, 3.5] {
                let halfWidth: CGFloat = offset == 0 ? 3 : 2.7
                let y = body.midY + offset
                grooves.move(to: CGPoint(x: body.midX - halfWidth, y: y))
                grooves.addLine(to: CGPoint(x: body.midX + halfWidth, y: y))
            }
            grooves.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }()

    var onBegin: ((CGFloat) -> Void)?
    var onMove: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private let icon = UIImageView()
    private var trackingTouch = false
    private var previousHighlight = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        icon.image = Self.wheelImage
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        icon.backgroundColor = .clear
        icon.layer.masksToBounds = false
        addSubview(icon)
        isAccessibilityElement = true
        accessibilityIdentifier = "trackpadScrollPad"
        accessibilityLabel = "滚动"
        accessibilityTraits = [.adjustable]
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        icon.frame = bounds
    }

    private func applyAppearance() {
        let traits = traitCollection
        let accent = Self.wheelColor
        let outline = (isHighlighted ? accent.withAlphaComponent(TrackpadAppearance.activeOutlineAlpha)
                                     : TrackpadAppearance.outline).resolvedColor(with: traits)
        TrackpadAppearance.applyHalo(to: icon.layer, traits: traits, opacity: 0.7)
        backgroundColor = isHighlighted ? accent.withAlphaComponent(0.22) : TrackpadAppearance.controlFill
        layer.borderColor = outline.cgColor
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != previousHighlight else { return }
            previousHighlight = isHighlighted
            applyAppearance()
        }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyAppearance()
    }

    private func stationaryY(_ touch: UITouch) -> CGFloat {
        touch.location(in: stationaryReference(for: self)).y
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        trackingTouch = true
        isHighlighted = true
        onBegin?(stationaryY(touch))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingTouch, let touch = touches.first else { return }
        onMove?(stationaryY(touch))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish() }

    func cancel() { finish() }

    private func finish() {
        guard trackingTouch else { return }
        trackingTouch = false
        isHighlighted = false
        onEnd?()
    }
}

private final class TrackpadSurfaceView: UIView {
    var overflowHitFrame = CGRect.zero

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || overflowHitFrame.contains(point)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

private final class TrackpadReticleView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityIdentifier = "trackpadLoupeReticle"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let shadow = UIBezierPath()
        shadow.move(to: CGPoint(x: center.x - 12, y: center.y))
        shadow.addLine(to: CGPoint(x: center.x + 12, y: center.y))
        shadow.move(to: CGPoint(x: center.x, y: center.y - 12))
        shadow.addLine(to: CGPoint(x: center.x, y: center.y + 12))
        shadow.append(UIBezierPath(ovalIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)))
        shadow.lineWidth = 3
        UIColor.black.withAlphaComponent(0.65).setStroke()
        shadow.stroke()
        let reticle = UIBezierPath()
        reticle.move(to: CGPoint(x: center.x - 11, y: center.y))
        reticle.addLine(to: CGPoint(x: center.x + 11, y: center.y))
        reticle.move(to: CGPoint(x: center.x, y: center.y - 11))
        reticle.addLine(to: CGPoint(x: center.x, y: center.y + 11))
        reticle.append(UIBezierPath(ovalIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)))
        reticle.lineWidth = 1
        UIColor.white.withAlphaComponent(0.9).setStroke()
        reticle.stroke()
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2))
    }
}

final class TrackpadLoupeView: UIView {
    private let imageView = UIImageView()
    private let reticle = TrackpadReticleView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 2
        layer.borderColor = UIColor.white.withAlphaComponent(0.82).cgColor
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        addSubview(reticle)
        isUserInteractionEnabled = false
        isHidden = true
        accessibilityIdentifier = "trackpadLoupe"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds.insetBy(dx: 2, dy: 2)
        reticle.frame = imageView.frame
        reticle.setNeedsDisplay()
    }

    func show(image: UIImage, frame: CGRect) {
        imageView.image = image
        self.frame = frame
        isHidden = false
    }

    func hide() {
        isHidden = true
        imageView.image = nil
    }

    var displayedImage: UIImage? { imageView.image }
}

final class Trackpad: UIView, UIGestureRecognizerDelegate {
    enum ControlHaptic { case button, scroll }
    var onControlHaptic: (ControlHaptic) -> Void = {
        [click = UIImpactFeedbackGenerator(style: .light), wheel = UISelectionFeedbackGenerator()] event in
        switch event {
        case .button: click.impactOccurred()
        case .scroll: wheel.selectionChanged()
        }
    }

    var onRelativeMove: ((CGPoint) -> Void)?
    var onButton: ((Int, Bool) -> Void)?
    var onClick: ((Int) -> Void)?
    var onScrollStep: ((Int) -> Void)?
    var onScrollSummary: ((Int, Int) -> Void)?
    var onGestureSummary: ((TrackpadGestureKind, Int, Int) -> Void)?
    var onDirectTap: ((CGPoint, Int) -> Void)?
    var onRightClick: (() -> Void)?
    var onWheelBegan: (() -> Void)?
    var onWheel: ((Int, Int) -> Void)?
    var onWheelEnded: (() -> Void)?
    var onPinchBegan: ((CGPoint) -> Void)?
    var onPinchChanged: ((CGFloat, CGPoint) -> Void)?
    var onPinchEnded: (() -> Void)?
    var onPanBegan: (() -> Void)?
    var onPanChanged: ((CGPoint) -> Void)?
    var onPanEnded: (() -> Void)?
    var snapshotProvider: ((CGPoint, @escaping (UIImage?) -> Void) -> Void)?
    var pointerLocation: (() -> CGPoint)?

    var sensitivity: CGFloat = 1
    var scrollSpeed: CGFloat = 1
    var physicalCaptureActive = false
    var leftHanded = false { didSet { layoutController() } }
    var loupeEnabled = false { didSet { if !loupeEnabled { hideLoupe() } } }
    var idleFoldDelay: TimeInterval = 4
    var avoidFrames: [CGRect] = [] { didSet { layoutController() } }

    private(set) var expanded = false
    private(set) var visibleDesktopFrame: CGRect = .zero
    private(set) var portraitMargin = false
    private(set) var controllerFrame: CGRect = .zero
    private(set) var capsuleFrame: CGRect = .zero
    private(set) var pillFrame: CGRect = .zero
    private(set) var movementPadFrame: CGRect = .zero
    private(set) var expandButtonFrame: CGRect = .zero
    private(set) var leftControlFrame: CGRect = .zero
    private(set) var rightControlFrame: CGRect = .zero
    private(set) var scrollControlFrame: CGRect = .zero
    private(set) var occupiedControlFrame: CGRect = .zero
    private(set) var heldButtons: Set<Int> = []
    private(set) var isLoupeVisible = false
    private(set) var loupeFrame: CGRect = .zero
    private(set) var isScrollActive = false
    private(set) var scrollDisplacement: CGFloat = 0
    private(set) var scrollTicks = 0
    var isInteracting: Bool {
        !heldButtons.isEmpty || isScrollActive || longPressHeld || relativeActive ||
            pinchActive || panActive || wheelActive || movePad.isTrackingTouch
    }
    var loupeImage: UIImage? { isLoupeVisible ? loupe.displayedImage : nil }
    var isHintVisible: Bool { !hintLabel.isHidden }

    private let hintLabel = UILabel()
    private let controller = TrackpadSurfaceView()
    private let capsule = TrackpadSurfaceView()
    private let pill = TrackpadSurfaceView()
    private let movePad = ThumbMovePad()
    private let expandButton = UIButton(type: .system)
    private let dockButton = TrackpadDockButton()
    var onDock: (() -> Void)?
    var controllerVisible: Bool { !controller.isHidden }

    func setControllerVisible(_ visible: Bool) {
        guard visible != controllerVisible else { return }
        cancel(fold: true)
        controller.isHidden = !visible
        updateTapRecognition()
        layoutController()
    }
    private let leftButton = TrackpadControlButton()
    private let rightButton = TrackpadControlButton()
    private let scrollPad = ThumbScrollPad()
    private let loupe = TrackpadLoupeView()

    private let relativePan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let threeFingerPan = UIPanGestureRecognizer()
    private let parallelScroll = DesktopParallelScrollRecognizer()
    private let singleTap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()
    private let longPress = DesktopPressRecognizer(target: nil, action: nil)
    private var keepDesktopTaps = false
    var keyboardPresented = false {
        didSet {
            guard oldValue != keyboardPresented else { return }
            // The keyboard can remove the room for the hint without changing how taps work.
            keepDesktopTaps = keyboardPresented && portraitMargin
            updateTapRecognition()
        }
    }
    private func updateTapRecognition() {
        // Send the click before the floating mouse can move or fold under the finger.
        doubleTap.isEnabled = !keyboardPresented && !controllerVisible
    }
    var mouseFeedback: ((MouseAction) -> Void)? {
        didSet { longPress.feedback = mouseFeedback }
    }
    private var wheelTracker = DesktopWheelTracker()
    private var wheelActive = false

    private var longPressHeld = false
    private var longPressLastPoint: CGPoint = .zero
    private var relativeActive = false
    private var lastEventTimestamp: TimeInterval = 0
    private var relativeGestureStartedAt: TimeInterval = 0
    private var relativeGestureSteps = 0
    private var padTouchStartedAt: TimeInterval = 0
    private var padDragSteps = 0
    private var padDragMoved = false
    private var longPressStartedAt: TimeInterval = 0
    private var longPressSteps = 0
    private var pinchActive = false
    private var pinchStartedAt: TimeInterval = 0
    private var pinchSteps = 0
    private var panActive = false
    private var panStartedAt: TimeInterval = 0
    private var panSteps = 0
    private var idleTimer: DispatchSourceTimer?
    private var scrollTimer: DispatchSourceTimer?
    private var scrollStartY: CGFloat = 0
    private var scrollAccumulator: CGFloat = 0
    private var scrollLastTime: TimeInterval = 0
    private var nextScrollHaptic: TimeInterval = 0
    private var scrollStartedAt: TimeInterval = 0
    private var scrollLastSign: CGFloat = 0
    private var loupeGeneration = 0
    private var lastLoupeRequest: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "trackpad"
        hintLabel.text = "轻点画面可直接点击 · 其余区域滑动移动指针"
        hintLabel.textColor = ThemePalette.secondaryText
        hintLabel.font = .systemFont(ofSize: 11, weight: .regular)
        hintLabel.textAlignment = .center
        hintLabel.isUserInteractionEnabled = false
        hintLabel.isHidden = true
        addSubview(hintLabel)
        buildController()
        buildGestures()
        updateTapRecognition()
        addSubview(loupe)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        idleTimer?.cancel()
        scrollTimer?.cancel()
    }

    private func styleSurface(_ view: UIView, radius: CGFloat) {
        view.isOpaque = false
        view.backgroundColor = TrackpadAppearance.surfaceFill
        view.layer.cornerRadius = radius
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 0.8
        view.layer.borderColor = TrackpadAppearance.outline.resolvedColor(with: traitCollection).cgColor
        view.layer.shadowOpacity = 0
    }

    private func applySurfaceAppearance() {
        let traits = traitCollection
        let outline = TrackpadAppearance.outline.resolvedColor(with: traits).cgColor
        for surface in [capsule, pill] {
            surface.backgroundColor = TrackpadAppearance.surfaceFill
            surface.layer.borderColor = outline
        }
        expandButton.tintColor = TrackpadAppearance.accent
        TrackpadAppearance.applyHalo(to: expandButton.layer, traits: traits, opacity: 0.7)
    }

    private func buildController() {
        controller.backgroundColor = .clear
        addSubview(controller)
        styleSurface(capsule, radius: 28)
        styleSurface(pill, radius: 24)
        controller.addSubview(capsule)
        controller.addSubview(pill)
        capsule.addSubview(movePad)
        expandButton.accessibilityIdentifier = "trackpadControllerExpand"
        expandButton.backgroundColor = .clear
        expandButton.isOpaque = false
        expandButton.layer.masksToBounds = false
        expandButton.addAction(UIAction { [weak self] _ in self?.toggleExpanded() }, for: .touchUpInside)
        capsule.addSubview(expandButton)
        dockButton.accessibilityIdentifier = "trackpadDock"
        dockButton.accessibilityLabel = "收回虚拟鼠标到侧边"
        dockButton.backgroundColor = .clear
        dockButton.addAction(UIAction { [weak self] _ in self?.onDock?() }, for: .touchUpInside)
        controller.addSubview(dockButton)

        movePad.onDragBegan = { [weak self] in self?.beginPadTouch() }
        movePad.onDrag = { [weak self] delta, timestamp in
            self?.handleControllerDrag(delta: delta, timestamp: timestamp, loupeUpdate: false)
        }
        movePad.onDragEnded = { [weak self] in self?.endPadTouch() }
        movePad.onTap = { [weak self] count in self?.handleTap(double: count > 1) }
        movePad.onRightClick = { [weak self] in self?.onRightClick?() }
        movePad.onLongPressBegan = { [weak self] in
            guard let self else { return }
            self.beginLongPress(at: self.pointerLocation?() ?? self.bounds.center)
        }
        movePad.onLongPressMoved = { [weak self] delta, timestamp in
            self?.handleControllerDrag(delta: delta, timestamp: timestamp, loupeUpdate: true)
        }
        movePad.onLongPressEnded = { [weak self] in self?.endLongPress() }

        configureControl(leftButton, title: "L", id: "trackpadLeft", label: "左键", button: 0)
        configureControl(rightButton, title: "R", id: "trackpadRight", label: "右键", button: 2)
        leftButton.layer.cornerRadius = 13
        rightButton.layer.cornerRadius = 13
        leftButton.setJoinedCorners([.layerMinXMinYCorner, .layerMinXMaxYCorner])
        rightButton.setJoinedCorners([.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
        scrollPad.onBegin = { [weak self] y in self?.beginScroll(at: y) }
        scrollPad.onMove = { [weak self] y in self?.moveScroll(to: y) }
        scrollPad.onEnd = { [weak self] in self?.endScroll() }
        pill.addSubview(leftButton)
        pill.addSubview(rightButton)
        pill.addSubview(scrollPad)
        pill.isHidden = true
        applySurfaceAppearance()
        updateExpandButton()
        layoutController()
    }

    private func configureControl(_ control: TrackpadControlButton, title: String,
                                  id: String, label: String, button: Int) {
        control.configure(title: title, identifier: id, label: label)
        control.onDown = { [weak self] _ in
            guard let self, !self.heldButtons.contains(button) else { return }
            self.pressButton(button)
            self.onControlHaptic(.button)
        }
        control.onMove = { [weak self] delta, _, timestamp in
            self?.handleButtonDrag(delta: delta, timestamp: timestamp)
        }
        control.onUp = { [weak self] in self?.releaseButton(button) }
    }

    private func buildGestures() {
        relativePan.addTarget(self, action: #selector(handleRelativePan(_:)))
        relativePan.minimumNumberOfTouches = 1
        relativePan.maximumNumberOfTouches = 1
        relativePan.delegate = self
        addGestureRecognizer(relativePan)
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        threeFingerPan.addTarget(self, action: #selector(handleThreeFingerPan(_:)))
        threeFingerPan.minimumNumberOfTouches = 3
        threeFingerPan.maximumNumberOfTouches = 3
        threeFingerPan.delegate = self
        addGestureRecognizer(threeFingerPan)
        parallelScroll.onBegan = { [weak self] _ in self?.beginWheelGesture() }
        parallelScroll.onChanged = { [weak self] delta in self?.handleWheelDelta(delta) }
        parallelScroll.onEnded = { [weak self] in self?.endWheelGesture() }
        parallelScroll.canBegin = { [weak self] in
            guard let self else { return false }
            return !self.pinchActive && !self.panActive && !self.longPressHeld
        }
        parallelScroll.delegate = self
        addGestureRecognizer(parallelScroll)
        singleTap.addTarget(self, action: #selector(handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1
        singleTap.delegate = self
        addGestureRecognizer(singleTap)
        doubleTap.addTarget(self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.numberOfTouchesRequired = 1
        doubleTap.delegate = self
        addGestureRecognizer(doubleTap)
        doubleTap.require(toFail: twoFingerTap)
        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.delegate = self
        addGestureRecognizer(twoFingerTap)
        singleTap.require(toFail: twoFingerTap)
        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.delegate = self
        addGestureRecognizer(longPress)
        relativePan.require(toFail: longPress)
        singleTap.require(toFail: longPress)
        doubleTap.require(toFail: longPress)
    }

    func configure(visibleDesktop: CGRect) {
        let clipped = visibleDesktop.intersection(bounds)
        visibleDesktopFrame = clipped.isNull || clipped.isEmpty ? .zero : clipped
        let bottom = visibleDesktopFrame.isEmpty ? 0 : bounds.height - visibleDesktopFrame.maxY
        portraitMargin = !visibleDesktopFrame.isEmpty && bounds.width < bounds.height && bottom >= 120
        hintLabel.isHidden = !portraitMargin
        if portraitMargin {
            hintLabel.frame = CGRect(x: 16, y: visibleDesktopFrame.maxY + 12,
                                     width: max(0, bounds.width - 32), height: 20)
        }
        layoutController()
    }

    func layoutController() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard controllerVisible else {
            controllerFrame = .zero
            occupiedControlFrame = .zero
            layoutLoupeIfNeeded()
            return
        }
        let capsuleSize = CGSize(width: 116, height: 72)
        let scrollWidth: CGFloat = 60
        let scrollStart: CGFloat = 99
        let pillSize = CGSize(width: scrollStart + scrollWidth + 7, height: 52)
        let gap: CGFloat = 5
        let controllerSize = CGSize(width: onDock == nil ? (expanded ? pillSize.width : capsuleSize.width) : 192,
                                    height: capsuleSize.height + (expanded ? gap + pillSize.height : 0))
        let pointer = pointerLocation?() ?? bounds.center
        let margin: CGFloat = 8
        let side: CGFloat = leftHanded ? -1 : 1
        let offsetX = capsuleSize.width / 2 + 13
        let pointerGap: CGFloat = 17
        let dockGap = TrackpadDockButton.cornerGap
        let dockOverhang = onDock == nil ? 0 : dockGap.y + TrackpadDockButton.diskDiameter / 2
        let dockSize = TrackpadDockButton.hitSize
        let rightDockX = (controllerSize.width + capsuleSize.width) / 2 + dockGap.x - TrackpadDockButton.diskInset
        let dockX = leftHanded ? controllerSize.width - rightDockX - dockSize : rightDockX
        let dockFrame = CGRect(x: dockX, y: -dockOverhang, width: dockSize, height: dockSize)
        let cursorMargin: CGFloat = 2
        func trapsPointer(_ frame: CGRect) -> Bool {
            frame.insetBy(dx: -cursorMargin, dy: -cursorMargin).contains(pointer)
        }
        let maxOriginX = max(margin, bounds.width - margin - controllerSize.width)
        let minOriginY = margin + dockOverhang
        let maxOriginY = max(minOriginY, bounds.height - margin - controllerSize.height)
        func clamped(_ origin: CGPoint) -> CGPoint {
            CGPoint(x: min(max(margin, origin.x), maxOriginX),
                    y: min(max(minOriginY, origin.y), maxOriginY))
        }
        let below = CGPoint(x: pointer.x + side * offsetX - controllerSize.width / 2,
                            y: pointer.y + pointerGap)
        let above = CGPoint(x: below.x, y: pointer.y - pointerGap - controllerSize.height)
        let mirroredBelow = CGPoint(x: pointer.x - side * offsetX - controllerSize.width / 2,
                                    y: pointer.y + pointerGap)
        let mirroredAbove = CGPoint(x: mirroredBelow.x, y: above.y)
        let preferred = clamped(below)
        var origin = preferred
        let avoid = avoidFrames.map { $0.insetBy(dx: -4, dy: -4) }
        func overlap(_ frame: CGRect) -> CGFloat {
            let overhang = CGRect(x: frame.minX + dockX, y: frame.minY - dockOverhang,
                                  width: dockSize, height: dockOverhang)
            return avoid.reduce(0) { total, frameToAvoid in
                let hit = frame.intersection(frameToAvoid)
                let extra = overhang.intersection(frameToAvoid)
                return total + hit.width * hit.height + extra.width * extra.height
            }
        }
        let preferredFrame = CGRect(origin: preferred, size: controllerSize)
        if overlap(preferredFrame) > 0.5 || trapsPointer(preferredFrame) {
            var candidates = [below, above, mirroredBelow, mirroredAbove]
            for frame in avoidFrames where !frame.isNull && !frame.isEmpty {
                candidates.append(CGPoint(x: preferred.x,
                                          y: frame.minY - 4 - controllerSize.height))
                candidates.append(CGPoint(x: preferred.x, y: frame.maxY + 4 + dockOverhang))
                candidates.append(CGPoint(x: frame.minX - 4 - controllerSize.width, y: preferred.y))
                candidates.append(CGPoint(x: frame.maxX + 4, y: preferred.y))
            }
            var bestScore = CGFloat.greatestFiniteMagnitude
            for candidate in candidates.map(clamped) {
                let frame = CGRect(origin: candidate, size: controllerSize)
                let avoidArea = overlap(frame)
                let avoidPenalty: CGFloat = avoidArea > 0.5 ? 3_000_000 + avoidArea : 0
                let cursorPenalty: CGFloat = trapsPointer(frame) ? 2_000_000 : 0
                let score = avoidPenalty + cursorPenalty +
                    hypot(candidate.x - preferred.x, candidate.y - preferred.y)
                if score < bestScore {
                    bestScore = score
                    origin = candidate
                }
            }
        }
        controllerFrame = CGRect(origin: origin, size: controllerSize)
        controller.frame = controllerFrame
        dockButton.isHidden = onDock == nil
        dockButton.leftHanded = leftHanded
        let capsuleX = (controllerSize.width - capsuleSize.width) / 2
        capsule.frame = CGRect(x: capsuleX, y: 0, width: capsuleSize.width, height: capsuleSize.height)
        if expanded {
            pill.frame = CGRect(x: (controllerSize.width - pillSize.width) / 2,
                                y: capsuleSize.height + gap,
                                width: pillSize.width, height: pillSize.height)
            pill.isHidden = false
        } else {
            pill.frame = .zero
            pill.isHidden = true
        }
        func pillControlFrame(x: CGFloat, width: CGFloat) -> CGRect {
            CGRect(x: leftHanded ? pillSize.width - x - width : x, y: 4, width: width, height: 44)
        }
        leftButton.frame = pillControlFrame(x: 5, width: 44)
        rightButton.frame = pillControlFrame(x: 50, width: 44)
        scrollPad.frame = pillControlFrame(x: scrollStart, width: scrollWidth)
        if leftHanded {
            movePad.frame = CGRect(x: 52, y: 8, width: 56, height: 56)
            expandButton.frame = CGRect(x: 4, y: 14, width: 44, height: 44)
            leftButton.setJoinedCorners([.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
            rightButton.setJoinedCorners([.layerMinXMinYCorner, .layerMinXMaxYCorner])
        } else {
            movePad.frame = CGRect(x: 8, y: 8, width: 56, height: 56)
            expandButton.frame = CGRect(x: 68, y: 14, width: 44, height: 44)
            leftButton.setJoinedCorners([.layerMinXMinYCorner, .layerMinXMaxYCorner])
            rightButton.setJoinedCorners([.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
        }
        capsuleFrame = convert(capsule.bounds, from: capsule)
        pillFrame = expanded ? convert(pill.bounds, from: pill) : .zero
        movementPadFrame = convert(movePad.bounds, from: movePad)
        expandButtonFrame = convert(expandButton.bounds, from: expandButton)
        leftControlFrame = convert(leftButton.bounds, from: leftButton)
        rightControlFrame = convert(rightButton.bounds, from: rightButton)
        scrollControlFrame = convert(scrollPad.bounds, from: scrollPad)
        occupiedControlFrame = controllerFrame
        controller.overflowHitFrame = .zero
        if !dockButton.isHidden {
            dockButton.frame = dockFrame
            dockButton.expandTarget = dockButton.convert(expandButton.bounds, from: expandButton)
            dockButton.layoutIfNeeded()
            controller.overflowHitFrame = dockButton.frame
            occupiedControlFrame = controllerFrame.union(convert(dockButton.bounds, from: dockButton))
        }
        layoutLoupeIfNeeded()
    }

    private func updateExpandButton() {
        let symbol = expanded ? "chevron.up" : "chevron.down"
        expandButton.setImage(UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)),
                              for: .normal)
        expandButton.accessibilityLabel = expanded ? "收起额外控制" : "展开额外控制"
    }

    func toggleExpanded() {
        expanded.toggle()
        updateExpandButton()
        if expanded {
            scheduleIdleFold()
        } else {
            cancelIdleFold()
        }
        resetLayout()
    }

    // An inert instance in the help sheet shares the real controller's layout.
    func configureGuide(leftHanded: Bool) {
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        self.leftHanded = leftHanded
        expanded = true
        updateExpandButton()
        layoutController()
    }

    private func resetLayout() {
        layoutController()
    }

    private func scheduleIdleFold() {
        cancelIdleFold()
        guard expanded else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0.01, idleFoldDelay))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.expanded else { self.cancelIdleFold(); return }
            if self.isInteracting {
                self.scheduleIdleFold()
                return
            }
            self.cancelIdleFold()
            self.expanded = false
            self.updateExpandButton()
            self.layoutController()
        }
        timer.resume()
        idleTimer = timer
    }

    private func cancelIdleFold() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func resetIdleFold() {
        guard expanded, !isScrollActive else { return }
        scheduleIdleFold()
    }

    func isControllerTouch(_ view: UIView?) -> Bool {
        var current = view
        while let v = current, v !== self {
            if v === controller || v === capsule || v === pill || v === movePad ||
                v === expandButton || v === leftButton || v === rightButton || v === scrollPad {
                return true
            }
            current = v.superview
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if physicalCaptureActive && touch.type == .indirectPointer { return false }
        return !isControllerTouch(touch.view)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === singleTap && otherGestureRecognizer === doubleTap && doubleTap.isEnabled
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === relativePan {
            return !longPressHeld && !wheelActive && !pinchActive && !panActive
        }
        if gestureRecognizer === pinch {
            return !wheelActive && !panActive && !longPressHeld
        }
        if gestureRecognizer === threeFingerPan {
            return !wheelActive && !pinchActive && !longPressHeld
        }
        if gestureRecognizer === parallelScroll {
            return !pinchActive && !panActive && !longPressHeld
        }
        return true
    }

    private func beginWheelGesture() {
        guard !wheelActive else { return }
        wheelActive = true
        wheelTracker.begin()
        onWheelBegan?()
    }

    private func handleWheelDelta(_ delta: CGPoint) {
        guard wheelActive else { return }
        let steps = wheelTracker.consume(delta: delta, speed: scrollSpeed)
        if steps.x != 0 || steps.y != 0 { onWheel?(steps.x, steps.y) }
    }

    private func endWheelGesture() {
        guard wheelActive else { return }
        wheelActive = false
        wheelTracker.end()
        onWheelEnded?()
    }

    private func recordGesture(_ kind: TrackpadGestureKind, steps: Int, startedAt: TimeInterval) {
        guard startedAt > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let duration = max(0, min(600_000, Int(((now - startedAt) * 1000).rounded())))
        onGestureSummary?(kind, max(0, min(9_999, steps)), duration)
    }

    private func beginPadTouch() {
        padTouchStartedAt = ProcessInfo.processInfo.systemUptime
        padDragSteps = 0
        padDragMoved = false
        resetIdleFold()
    }

    private func endPadTouch() {
        if padDragMoved {
            recordGesture(.controllerDrag, steps: padDragSteps, startedAt: padTouchStartedAt)
        }
        padTouchStartedAt = 0
        padDragSteps = 0
        padDragMoved = false
        resetIdleFold()
    }

    private func handleButtonDrag(delta: CGPoint, timestamp: TimeInterval) {
        guard delta != .zero else { return }
        lastEventTimestamp = timestamp
        onRelativeMove?(delta)
        layoutController()
        resetIdleFold()
    }

    private func handleControllerDrag(delta: CGPoint, timestamp: TimeInterval, loupeUpdate: Bool) {
        guard delta != .zero else { return }
        lastEventTimestamp = timestamp
        onRelativeMove?(delta)
        layoutController()
        if longPressHeld {
            longPressSteps += 1
        } else {
            padDragSteps += 1
            padDragMoved = true
        }
        if loupeUpdate, longPressHeld { updateLoupe(force: false) }
        resetIdleFold()
    }

    private func handleRelative(delta: CGPoint, timestamp: TimeInterval) {
        let now = timestamp > 0 ? timestamp : ProcessInfo.processInfo.systemUptime
        let dt: TimeInterval
        if lastEventTimestamp > 0 {
            dt = now - lastEventTimestamp
        } else {
            dt = 1.0 / 60.0
        }
        lastEventTimestamp = now
        let scaled = TrackpadMotion.accelerated(delta: delta, dt: dt, sensitivity: sensitivity)
        guard scaled != .zero else { return }
        onRelativeMove?(scaled)
        layoutController()
        resetIdleFold()
    }

    @objc private func handleRelativePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            relativeActive = true
            let now = ProcessInfo.processInfo.systemUptime
            lastEventTimestamp = now
            relativeGestureStartedAt = now
            relativeGestureSteps = 0
            resetIdleFold()
        case .changed:
            let translation = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            guard translation != .zero else { return }
            handleRelative(delta: translation, timestamp: ProcessInfo.processInfo.systemUptime)
            relativeGestureSteps += 1
        case .ended, .cancelled, .failed:
            let translation = gesture.translation(in: self)
            if gesture.state == .ended, translation != .zero {
                handleRelative(delta: translation, timestamp: ProcessInfo.processInfo.systemUptime)
                gesture.setTranslation(.zero, in: self)
                relativeGestureSteps += 1
            }
            if relativeActive {
                recordGesture(.relativeSwipe, steps: relativeGestureSteps, startedAt: relativeGestureStartedAt)
            }
            relativeActive = false
            relativeGestureStartedAt = 0
            relativeGestureSteps = 0
            lastEventTimestamp = 0
            resetIdleFold()
        default:
            break
        }
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        handleTap(double: false, at: gesture.location(in: self))
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        handleTap(double: true, at: gesture.location(in: self))
    }

    func handleTap(double: Bool, at point: CGPoint? = nil) {
        guard !longPressHeld, !isScrollActive, heldButtons.isEmpty else { return }
        // The floating mouse follows taps on the video, even at full zoom or in landscape.
        // Only its controls own touches. The transparent space between them is still desktop.
        if let point, controllerVisible || portraitMargin || keepDesktopTaps,
           visibleDesktopFrame.contains(point),
           controller.hitTest(controller.convert(point, from: self), with: nil) == nil {
            onDirectTap?(point, double ? 2 : 1)
        } else {
            onClick?(double ? 2 : 1)
        }
        resetIdleFold()
    }

    func simulateTap(at point: CGPoint, double: Bool = false) {
        handleTap(double: double, at: point)
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onRightClick?()
    }

    @objc private func handleLongPress(_ gesture: DesktopPressRecognizer) {
        switch gesture.state {
        case .began:
            beginLongPress(at: gesture.origin)
            moveLongPress(to: gesture.point)
        case .changed: moveLongPress(to: gesture.point)
        case .ended where !gesture.dragging: onRightClick?()
        case .ended, .cancelled, .failed: endLongPress(cancelled: gesture.state != .ended)
        default: break
        }
    }

    private func beginPinch(at point: CGPoint) {
        guard !pinchActive else { return }
        endWheelGesture()
        pinchActive = true
        pinchStartedAt = ProcessInfo.processInfo.systemUptime
        pinchSteps = 0
        resetIdleFold()
        onPinchBegan?(point)
    }

    private func changePinch(scale: CGFloat, at point: CGPoint) {
        guard pinchActive else { return }
        pinchSteps += 1
        onPinchChanged?(scale, point)
    }

    private func endPinch() {
        guard pinchActive else { return }
        pinchActive = false
        recordGesture(.pinch, steps: pinchSteps, startedAt: pinchStartedAt)
        pinchStartedAt = 0
        pinchSteps = 0
        onPinchEnded?()
        resetIdleFold()
    }

    private func beginPan() {
        guard !panActive else { return }
        endWheelGesture()
        panActive = true
        panStartedAt = ProcessInfo.processInfo.systemUptime
        panSteps = 0
        resetIdleFold()
        onPanBegan?()
    }

    private func changePan(_ translation: CGPoint) {
        guard panActive, translation != .zero else { return }
        panSteps += 1
        onPanChanged?(translation)
    }

    private func endPan() {
        guard panActive else { return }
        panActive = false
        recordGesture(.pan, steps: panSteps, startedAt: panStartedAt)
        panStartedAt = 0
        panSteps = 0
        onPanEnded?()
        resetIdleFold()
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began: beginPinch(at: point)
        case .changed: changePinch(scale: gesture.scale, at: point)
        case .ended, .cancelled, .failed: endPinch()
        default: break
        }
    }

    @objc private func handleThreeFingerPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: beginPan()
        case .changed:
            changePan(gesture.translation(in: self))
        case .ended, .cancelled, .failed: endPan()
        default: break
        }
    }

    func pressButton(_ button: Int) {
        guard heldButtons.insert(button).inserted else { return }
        onButton?(button, true)
        resetIdleFold()
    }

    func releaseButton(_ button: Int) {
        guard heldButtons.remove(button) != nil else { return }
        onButton?(button, false)
        if heldButtons.isEmpty && !longPressHeld { hideLoupe() }
        resetIdleFold()
    }

    func simulateRelative(delta: CGPoint, timestamp: TimeInterval = 0) {
        handleRelative(delta: delta, timestamp: timestamp > 0 ? timestamp : ProcessInfo.processInfo.systemUptime)
    }

    func simulateControllerDrag(delta: CGPoint, timestamp: TimeInterval = 0) {
        handleControllerDrag(delta: delta, timestamp: timestamp > 0 ? timestamp : ProcessInfo.processInfo.systemUptime,
                             loupeUpdate: false)
    }

    func simulateTwoFingerTap() { onRightClick?() }
    func simulateTwoFingerScrollBegan() { beginWheelGesture() }
    func simulateTwoFingerScroll(delta: CGPoint) { handleWheelDelta(delta) }
    func simulateTwoFingerScrollEnded() { endWheelGesture() }
    func simulatePinchBegan(at point: CGPoint) { beginPinch(at: point) }
    func simulatePinchChanged(scale: CGFloat, at point: CGPoint) { changePinch(scale: scale, at: point) }
    func simulatePinchEnded() { endPinch() }
    func simulatePanBegan() { beginPan() }
    func simulatePanChanged(_ translation: CGPoint) { changePan(translation) }
    func simulatePanEnded() { endPan() }

    func beginLongPress(at point: CGPoint, timestamp: TimeInterval = 0) {
        guard !longPressHeld else { return }
        longPressHeld = true
        mouseFeedback?(.drag)
        longPressLastPoint = point
        longPressStartedAt = ProcessInfo.processInfo.systemUptime
        longPressSteps = 0
        pressButton(0)
        updateLoupe(force: true)
        resetIdleFold()
    }

    func moveLongPress(to point: CGPoint, timestamp: TimeInterval = 0) {
        guard longPressHeld else { return }
        let delta = CGPoint(x: point.x - longPressLastPoint.x, y: point.y - longPressLastPoint.y)
        longPressLastPoint = point
        guard delta != .zero else { return }
        longPressSteps += 1
        handleRelative(delta: delta, timestamp: timestamp > 0 ? timestamp : ProcessInfo.processInfo.systemUptime)
        updateLoupe(force: false)
    }

    func endLongPress(cancelled: Bool = false, timestamp: TimeInterval = 0) {
        guard longPressHeld else { return }
        recordGesture(.longPressDrag, steps: longPressSteps, startedAt: longPressStartedAt)
        longPressHeld = false
        longPressStartedAt = 0
        longPressSteps = 0
        hideLoupe()
        releaseButton(0)
        resetIdleFold()
    }

    func beginScroll(at y: CGFloat) {
        guard !isScrollActive else { return }
        cancelIdleFold()
        isScrollActive = true
        scrollStartY = y
        scrollDisplacement = 0
        scrollAccumulator = 0
        scrollTicks = 0
        scrollStartedAt = ProcessInfo.processInfo.systemUptime
        scrollLastTime = scrollStartedAt
        nextScrollHaptic = 0
        scrollLastSign = 0
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 1.0 / 30.0)
        timer.setEventHandler { [weak self] in self?.tickScroll(now: ProcessInfo.processInfo.systemUptime) }
        timer.resume()
        scrollTimer = timer
    }

    func moveScroll(to y: CGFloat) {
        guard isScrollActive else { return }
        scrollDisplacement = y - scrollStartY
    }

    func tickScroll(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard isScrollActive else { return }
        let dt = min(0.1, max(0, now - scrollLastTime))
        scrollLastTime = now
        let signed = TrackpadScroll.signedRate(displacement: scrollDisplacement, speed: scrollSpeed)
        let sign: CGFloat = signed > 0 ? 1 : (signed < 0 ? -1 : 0)
        if sign != scrollLastSign {
            scrollAccumulator = 0
            scrollLastSign = sign
        }
        guard sign != 0, dt > 0 else { return }
        scrollAccumulator += signed * CGFloat(dt)
        let steps = Int(scrollAccumulator.rounded(.towardZero))
        if steps != 0 {
            scrollAccumulator -= CGFloat(steps)
            scrollTicks += abs(steps)
            onScrollStep?(steps)
            // Limit tactile pulses independently of the remote wheel rate.
            if isScrollActive, now >= nextScrollHaptic {
                nextScrollHaptic = now + 0.09
                onControlHaptic(.scroll)
            }
        }
    }

    func endScroll() {
        guard isScrollActive else { return }
        isScrollActive = false
        scrollTimer?.cancel()
        scrollTimer = nil
        let now = ProcessInfo.processInfo.systemUptime
        let duration = max(0, Int(((now - scrollStartedAt) * 1000).rounded()))
        let ticks = scrollTicks
        scrollDisplacement = 0
        scrollAccumulator = 0
        scrollLastSign = 0
        scrollTicks = 0
        onScrollSummary?(ticks, duration)
        resetIdleFold()
    }

    private func updateLoupe(force: Bool) {
        guard loupeEnabled, longPressHeld, !visibleDesktopFrame.isEmpty,
              let pointer = pointerLocation?(), visibleDesktopFrame.contains(pointer) else {
            hideLoupe()
            return
        }
        guard let provider = snapshotProvider else { hideLoupe(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, now - lastLoupeRequest < 0.12 { return }
        lastLoupeRequest = now
        loupeGeneration += 1
        let generation = loupeGeneration
        let pointerSnapshot = pointer
        provider(pointerSnapshot) { [weak self] image in
            DispatchQueue.main.async {
                guard let self, generation == self.loupeGeneration, self.loupeEnabled,
                      self.longPressHeld, let image else { return }
                guard self.visibleDesktopFrame.contains(pointerSnapshot) else { return }
                self.showLoupe(image: image, pointer: pointerSnapshot)
            }
        }
    }

    private func showLoupe(image: UIImage, pointer: CGPoint) {
        let inset = visibleDesktopFrame.insetBy(dx: 4, dy: 4)
        guard inset.width > 8, inset.height > 8 else { hideLoupe(); return }
        let size = min(108, min(inset.width, inset.height))
        let x = min(max(inset.minX, pointer.x - size / 2), inset.maxX - size)
        let above = pointer.y - size - 18
        let y: CGFloat
        if above >= inset.minY {
            y = above
        } else {
            y = min(max(inset.minY, pointer.y + 18), inset.maxY - size)
        }
        loupeFrame = CGRect(x: x, y: y, width: size, height: size)
        loupe.show(image: image, frame: loupeFrame)
        isLoupeVisible = true
    }

    private func hideLoupe() {
        loupeGeneration += 1
        lastLoupeRequest = 0
        isLoupeVisible = false
        loupeFrame = .zero
        loupe.hide()
    }

    private func layoutLoupeIfNeeded() {
        guard isLoupeVisible, let image = loupe.displayedImage,
              let pointer = pointerLocation?() else {
            hideLoupe()
            return
        }
        showLoupe(image: image, pointer: pointer)
    }

    private func cancelActiveControls(fold: Bool) {
        for button in heldButtons.sorted() { onButton?(button, false) }
        heldButtons.removeAll()
        if longPressHeld {
            recordGesture(.longPressDrag, steps: longPressSteps, startedAt: longPressStartedAt)
        }
        longPressHeld = false
        longPressStartedAt = 0
        longPressSteps = 0
        if relativeActive {
            recordGesture(.relativeSwipe, steps: relativeGestureSteps, startedAt: relativeGestureStartedAt)
        }
        relativeActive = false
        relativeGestureStartedAt = 0
        relativeGestureSteps = 0
        lastEventTimestamp = 0
        if pinchActive {
            pinchActive = false
            recordGesture(.pinch, steps: pinchSteps, startedAt: pinchStartedAt)
            pinchStartedAt = 0
            pinchSteps = 0
            onPinchEnded?()
        }
        if panActive {
            panActive = false
            recordGesture(.pan, steps: panSteps, startedAt: panStartedAt)
            panStartedAt = 0
            panSteps = 0
            onPanEnded?()
        }
        if wheelActive {
            wheelActive = false
            wheelTracker.end()
            onWheelEnded?()
        }
        if isScrollActive {
            isScrollActive = false
            scrollTimer?.cancel()
            scrollTimer = nil
            let ticks = scrollTicks
            let now = ProcessInfo.processInfo.systemUptime
            let duration = max(0, Int(((now - scrollStartedAt) * 1000).rounded()))
            scrollTicks = 0
            scrollDisplacement = 0
            scrollAccumulator = 0
            scrollLastSign = 0
            if ticks > 0 { onScrollSummary?(ticks, duration) }
        }
        hideLoupe()
        if fold {
            expanded = false
            updateExpandButton()
            cancelIdleFold()
        }
    }

    func cancelForKeyboardChange() {
        cancelDesktopGestures([singleTap, doubleTap, twoFingerTap, longPress,
                               relativePan, pinch, threeFingerPan, parallelScroll])
        cancel(fold: !keyboardPresented)
    }

    func cancel(fold: Bool = true) {
        cancelIdleFold()
        cancelActiveControls(fold: fold)
        movePad.cancel()
        leftButton.cancel()
        rightButton.cancel()
        scrollPad.cancel()
        layoutController()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isHidden && isUserInteractionEnabled && bounds.contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutController()
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        hintLabel.textColor = ThemePalette.secondaryText
        applySurfaceAppearance()
        movePad.setNeedsDisplay()
        layoutController()
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
