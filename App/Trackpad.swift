import UIKit

let mint = UIColor(red: 0.29, green: 0.92, blue: 0.82, alpha: 1)
let ink = UIColor(red: 0.045, green: 0.075, blue: 0.13, alpha: 1)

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

final class TrackpadControlButton: UIControl {
    var onDown: ((CGPoint) -> Void)?
    var onMove: ((CGPoint, CGPoint, TimeInterval) -> Void)?
    var onUp: (() -> Void)?
    private let caption = UILabel()
    private var trackingTouch = false
    private var lastPoint: CGPoint = .zero
    private var lastTime: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.6
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        backgroundColor = UIColor(white: 0.26, alpha: 0.72)
        caption.textColor = .white
        caption.font = .systemFont(ofSize: 16, weight: .bold)
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)
        isAccessibilityElement = true
        accessibilityTraits = [.button]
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

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.62 : 1 }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        trackingTouch = true
        lastPoint = touch.location(in: self)
        lastTime = touch.timestamp
        isHighlighted = true
        onDown?(lastPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingTouch, let touch = touches.first else { return }
        let point = touch.location(in: self)
        let delta = CGPoint(x: point.x - lastPoint.x, y: point.y - lastPoint.y)
        lastPoint = point
        lastTime = touch.timestamp
        onMove?(delta, point, touch.timestamp)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTracking()
    }

    func cancel() {
        finishTracking()
    }

    private func finishTracking() {
        guard trackingTouch else { return }
        trackingTouch = false
        isHighlighted = false
        onUp?()
    }
}

final class TrackpadScrollRail: UIControl {
    var onBegin: ((CGFloat) -> Void)?
    var onMove: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private let glyph = UILabel()
    private var trackingTouch = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = false
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.6
        layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        backgroundColor = UIColor(white: 0.20, alpha: 0.64)
        glyph.text = "↕"
        glyph.textColor = mint
        glyph.font = .systemFont(ofSize: 20, weight: .bold)
        glyph.textAlignment = .center
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable]
        accessibilityLabel = "滚动"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = bounds.insetBy(dx: 2, dy: 4)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, !trackingTouch else { return }
        trackingTouch = true
        alpha = 0.78
        onBegin?(touch.location(in: self).y)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingTouch, let touch = touches.first else { return }
        onMove?(touch.location(in: self).y)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTracking()
    }

    func cancel() {
        finishTracking()
    }

    private func finishTracking() {
        guard trackingTouch else { return }
        trackingTouch = false
        alpha = 1
        onEnd?()
    }
}

final class TrackpadDottedView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.105, green: 0.115, blue: 0.135, alpha: 0.985)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        layer.borderColor = UIColor.white.withAlphaComponent(0.11).cgColor
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        UIColor.white.withAlphaComponent(0.055).setFill()
        let spacing: CGFloat = 14
        var y: CGFloat = 12
        while y < bounds.height - 8 {
            var x: CGFloat = 12
            while x < bounds.width - 8 {
                context.fillEllipse(in: CGRect(x: x, y: y, width: 1.7, height: 1.7))
                x += spacing
            }
            y += spacing
        }
        context.restoreGState()
    }
}

final class TrackpadStripView: UIVisualEffectView {
    var leftHanded = false { didSet { setNeedsLayout() } }
    private let shapeMask = CAShapeLayer()

    override init(effect: UIVisualEffect?) {
        super.init(effect: effect)
        backgroundColor = .clear
        contentView.backgroundColor = UIColor(white: 0.06, alpha: 0.34)
        layer.mask = shapeMask
        shapeMask.fillColor = UIColor.black.cgColor
        shapeMask.contentsScale = UIScreen.main.scale
    }

    convenience init() {
        self.init(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapeMask.frame = bounds
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { shapeMask.path = nil; return }
        let path = UIBezierPath()
        let shoulder: CGFloat = min(20, w * 0.18)
        if leftHanded {
            path.move(to: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: w, y: 12))
            path.addQuadCurve(to: CGPoint(x: w - shoulder, y: 8), controlPoint: CGPoint(x: w, y: 8))
            path.addQuadCurve(to: CGPoint(x: 0, y: 0), controlPoint: CGPoint(x: w * 0.55, y: 0))
            path.addLine(to: CGPoint(x: 0, y: h))
        } else {
            path.move(to: CGPoint(x: 0, y: h))
            path.addLine(to: CGPoint(x: 0, y: 12))
            path.addQuadCurve(to: CGPoint(x: shoulder, y: 8), controlPoint: CGPoint(x: 0, y: 8))
            path.addQuadCurve(to: CGPoint(x: w, y: 0), controlPoint: CGPoint(x: w * 0.45, y: 0))
            path.addLine(to: CGPoint(x: w, y: h))
        }
        path.close()
        shapeMask.path = path.cgPath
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
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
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
    enum Mode: Equatable { case compact, docked }

    var onRelativeMove: ((CGPoint) -> Void)?
    var onButton: ((Int, Bool) -> Void)?
    var onClick: ((Int) -> Void)?
    var onScrollStep: ((Int) -> Void)?
    var onScrollSummary: ((Int, Int) -> Void)?
    var onMenu: (() -> Void)?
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
    var leftHanded = false { didSet { layoutContents() } }
    var loupeEnabled = false { didSet { if !loupeEnabled { hideLoupe() } } }
    var idleFoldDelay: TimeInterval = 4
    var avoidFrames: [CGRect] = [] { didSet { layoutContents() } }

    private(set) var mode: Mode = .compact
    private(set) var compactExpanded = false
    private(set) var visibleDesktopFrame: CGRect = .zero
    private(set) var dockedFrame: CGRect = .zero
    private(set) var compactFrame: CGRect = .zero
    private(set) var handleFrame: CGRect = .zero
    private(set) var occupiedControlFrame: CGRect = .zero
    private(set) var heldButtons: Set<Int> = []
    private(set) var isLoupeVisible = false
    private(set) var loupeFrame: CGRect = .zero
    private(set) var isScrollActive = false
    private(set) var scrollDisplacement: CGFloat = 0
    private(set) var scrollTicks = 0
    var isInteracting: Bool { !heldButtons.isEmpty || isScrollActive || longPressHeld || relativeActive }
    var loupeImage: UIImage? { isLoupeVisible ? loupe.displayedImage : nil }

    private let handle = UIButton(type: .system)
    private let strip = TrackpadStripView()
    private let compactLeft = TrackpadControlButton()
    private let compactRight = TrackpadControlButton()
    private let compactScroll = TrackpadScrollRail()
    private let dockedBackground = TrackpadDottedView()
    private let dockedLeft = TrackpadControlButton()
    private let dockedRight = TrackpadControlButton()
    private let dockedScroll = TrackpadScrollRail()
    private let loupe = TrackpadLoupeView()

    private let relativePan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let twoFingerPan = UIPanGestureRecognizer()
    private let singleTap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()

    private var longPressHeld = false
    private var longPressLastPoint: CGPoint = .zero
    private var relativeActive = false
    private var lastEventTimestamp: TimeInterval = 0
    private var idleTimer: DispatchSourceTimer?
    private var scrollTimer: DispatchSourceTimer?
    private var scrollStartY: CGFloat = 0
    private var scrollAccumulator: CGFloat = 0
    private var scrollLastTime: TimeInterval = 0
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
        buildControls()
        buildGestures()
        addSubview(loupe)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        idleTimer?.cancel()
        scrollTimer?.cancel()
    }

    private func buildControls() {
        handle.accessibilityIdentifier = "trackpadHandle"
        handle.accessibilityLabel = "展开触控板控制"
        handle.backgroundColor = UIColor(white: 0.12, alpha: 0.94)
        handle.tintColor = mint
        handle.layer.borderWidth = 0.7
        handle.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        handle.addAction(UIAction { [weak self] _ in self?.toggleCompact() }, for: .touchUpInside)
        addSubview(handle)

        addSubview(strip)
        strip.accessibilityIdentifier = "trackpadStrip"
        configureControl(compactLeft, title: "L", id: "trackpadCompactLeft", label: "左键", button: 0)
        configureControl(compactRight, title: "R", id: "trackpadCompactRight", label: "右键", button: 2)
        configureRail(compactScroll, id: "trackpadCompactScroll")
        for button in [compactLeft, compactRight] {
            button.backgroundColor = UIColor(white: 0.28, alpha: 0.44)
            button.layer.cornerRadius = 12
            button.layer.borderWidth = 0.5
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        }
        compactScroll.backgroundColor = mint.withAlphaComponent(0.16)
        compactScroll.layer.borderColor = mint.withAlphaComponent(0.42).cgColor
        [compactLeft, compactRight, compactScroll].forEach(strip.contentView.addSubview)

        addSubview(dockedBackground)
        dockedBackground.accessibilityIdentifier = "trackpadDockedPad"
        configureControl(dockedLeft, title: "L", id: "trackpadDockedLeft", label: "左键", button: 0)
        configureControl(dockedRight, title: "R", id: "trackpadDockedRight", label: "右键", button: 2)
        configureRail(dockedScroll, id: "trackpadDockedScroll")
        [dockedLeft, dockedRight, dockedScroll].forEach(addSubview)

        strip.isHidden = true
        compactLeft.isHidden = true
        compactRight.isHidden = true
        compactScroll.isHidden = true
        dockedBackground.isHidden = true
        dockedLeft.isHidden = true
        dockedRight.isHidden = true
        dockedScroll.isHidden = true
    }

    private func configureControl(_ control: TrackpadControlButton, title: String,
                                  id: String, label: String, button: Int) {
        control.configure(title: title, identifier: id, label: label)
        control.onDown = { [weak self] _ in self?.pressButton(button) }
        control.onMove = { [weak self] delta, _, timestamp in
            self?.handleRelative(delta: delta, timestamp: timestamp)
        }
        control.onUp = { [weak self] in self?.releaseButton(button) }
    }

    private func configureRail(_ rail: TrackpadScrollRail, id: String) {
        rail.accessibilityIdentifier = id
        rail.onBegin = { [weak self] y in self?.beginScroll(at: y) }
        rail.onMove = { [weak self] y in self?.moveScroll(to: y) }
        rail.onEnd = { [weak self] in self?.endScroll() }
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

        twoFingerPan.addTarget(self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.delegate = self
        addGestureRecognizer(twoFingerPan)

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
        singleTap.require(toFail: doubleTap)

        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.delegate = self
        addGestureRecognizer(twoFingerTap)
        singleTap.require(toFail: twoFingerTap)

        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 8
        longPress.delegate = self
        addGestureRecognizer(longPress)
        singleTap.require(toFail: longPress)
        doubleTap.require(toFail: longPress)
    }

    func configure(visibleDesktop: CGRect, docked: Bool? = nil) {
        let clipped = visibleDesktop.intersection(bounds)
        visibleDesktopFrame = clipped.isNull || clipped.isEmpty ? .zero : clipped
        let bottom = bounds.height - visibleDesktopFrame.maxY
        let autoDocked = !visibleDesktopFrame.isEmpty && bounds.width < bounds.height &&
            bounds.width >= 260 && bounds.height > 420 && bottom >= 174
        let next = docked ?? autoDocked
        let resolved: Mode = next ? .docked : .compact
        let changed = resolved != mode
        mode = resolved
        if changed {
            cancel(fold: true)
        } else if resolved == .docked && compactExpanded {
            fold()
        }
        if mode == .compact, !compactExpanded {
            cancelIdleFold()
        }
        layoutContents()
        layoutLoupeIfNeeded()
    }

    private func layoutContents() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let dockVisible = mode == .docked
        let compactVisible = mode == .compact && compactExpanded
        let handleVisible = mode == .compact

        let edge: CGFloat = 10
        let railW: CGFloat = 44
        let gap: CGFloat = 8

        if compactVisible {
            let shortSide = min(bounds.width, bounds.height)
            let width = min(max(shortSide * 0.40, 150), 380)
            let height: CGFloat = 58
            let x = leftHanded ? edge : bounds.width - width - edge
            let y = bounds.height - height - edge
            compactFrame = CGRect(x: x, y: y, width: width, height: height)
            strip.leftHanded = leftHanded
            strip.frame = compactFrame
            let railX: CGFloat = leftHanded ? 4 : width - railW - 4
            compactScroll.frame = CGRect(x: railX, y: 10, width: railW, height: 44)
            let mainX: CGFloat = leftHanded ? 4 + railW + 4 : 4
            let mainW = width - 4 * 2 - railW - 4
            let buttonW = max(44, (mainW - 1) / 2)
            let buttonY: CGFloat = 10
            let leftX = leftHanded ? mainX + buttonW + 1 : mainX
            let rightX = leftHanded ? mainX : mainX + buttonW + 1
            compactLeft.frame = CGRect(x: leftX, y: buttonY, width: buttonW, height: 44)
            compactRight.frame = CGRect(x: rightX, y: buttonY, width: buttonW, height: 44)
            compactLeft.setJoinedCorners(leftHanded
                ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMinXMaxYCorner])
            compactRight.setJoinedCorners(leftHanded
                ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
        } else {
            compactFrame = .zero
        }

        if dockVisible {
            let available = max(0, bounds.height - visibleDesktopFrame.maxY)
            let height = min(214, max(150, available - 22))
            let width = min(bounds.width - 24, 460)
            let x = (bounds.width - width) / 2
            var y = max(visibleDesktopFrame.maxY + 8, bounds.height - edge - height)
            y = min(y, bounds.height - edge - height)
            let frame = CGRect(x: x, y: y, width: width, height: height)
            let safeFrame: CGRect
            if !visibleDesktopFrame.isEmpty && frame.minY < visibleDesktopFrame.maxY + 2 {
                let usableHeight = max(0, bounds.height - edge - visibleDesktopFrame.maxY - 2)
                safeFrame = CGRect(x: x, y: visibleDesktopFrame.maxY + 2, width: width, height: usableHeight)
            } else {
                safeFrame = frame
            }
            dockedFrame = safeFrame
            dockedBackground.frame = dockedFrame
            let origin = dockedFrame.origin
            let railHeight = max(44, dockedFrame.height - 16)
            let railX = leftHanded ? 8 : dockedFrame.width - railW - 8
            dockedScroll.frame = CGRect(x: origin.x + railX, y: origin.y + 8,
                                        width: railW, height: railHeight)
            let buttonH: CGFloat = 50
            let contentX: CGFloat = leftHanded ? 8 + railW + gap : 10
            let contentW = dockedFrame.width - (leftHanded ? 8 + railW + gap : 10) - (leftHanded ? 10 : 8 + railW + gap)
            let buttonW = max(44, (contentW - gap) / 2)
            let buttonY = origin.y + dockedFrame.height - buttonH - 8
            let leftX = origin.x + (leftHanded ? contentX + buttonW + gap : contentX)
            let rightX = origin.x + (leftHanded ? contentX : contentX + buttonW + gap)
            dockedLeft.frame = CGRect(x: leftX, y: buttonY, width: buttonW, height: buttonH)
            dockedRight.frame = CGRect(x: rightX, y: buttonY, width: buttonW, height: buttonH)
        } else {
            dockedFrame = .zero
        }

        if handleVisible {
            let width: CGFloat = 44
            let height: CGFloat = 68
            let x = leftHanded ? 0 : bounds.width - width
            let preferred = bounds.height * 0.58 - height / 2
            var y = min(max(52, preferred), max(52, bounds.height - height - 52))
            var candidate = y
            var offset: CGFloat = 0
            var direction: CGFloat = 1
            var attempts = 0
            while attempts < 16 {
                let frame = CGRect(x: x, y: candidate, width: width, height: height)
                if !avoidFrames.contains(where: { $0.insetBy(dx: -4, dy: -4).intersects(frame) }) {
                    y = candidate
                    break
                }
                offset += height + 10
                candidate = y + offset * direction
                if candidate < 8 || candidate > bounds.height - height - 8 {
                    direction *= -1
                    candidate = y + offset * direction
                }
                candidate = min(max(8, candidate), max(8, bounds.height - height - 8))
                attempts += 1
            }
            handleFrame = CGRect(x: x, y: y, width: width, height: height)
            let symbol: String
            if leftHanded {
                symbol = compactExpanded ? "chevron.compact.left" : "chevron.compact.right"
            } else {
                symbol = compactExpanded ? "chevron.compact.right" : "chevron.compact.left"
            }
            handle.setImage(UIImage(systemName: symbol,
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)),
                            for: .normal)
            handle.layer.cornerRadius = 18
            handle.layer.maskedCorners = leftHanded
                ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            handle.accessibilityLabel = compactExpanded ? "收起触控板控制" : "展开触控板控制"
        } else {
            handleFrame = .zero
        }
        handle.frame = handleFrame
        handle.isHidden = !handleVisible
        strip.isHidden = !compactVisible
        compactLeft.isHidden = !compactVisible
        compactRight.isHidden = !compactVisible
        compactScroll.isHidden = !compactVisible
        dockedBackground.isHidden = !dockVisible
        dockedLeft.isHidden = !dockVisible
        dockedRight.isHidden = !dockVisible
        dockedScroll.isHidden = !dockVisible
        if !compactVisible {
            compactLeft.isHidden = true
        }
        var occupied = CGRect.null
        if dockVisible { occupied = occupied.union(dockedFrame) }
        if handleVisible { occupied = occupied.union(handleFrame) }
        if compactVisible { occupied = occupied.union(compactFrame) }
        occupiedControlFrame = occupied.isNull ? .zero : occupied
    }

    func toggleCompact() {
        guard mode == .compact else { return }
        if compactExpanded {
            compactExpanded = false
            cancelIdleFold()
            cancelActiveControls(fold: false)
        } else {
            compactExpanded = true
            scheduleIdleFold()
        }
        layoutContents()
    }

    func fold() {
        guard compactExpanded else { return }
        compactExpanded = false
        cancelIdleFold()
        cancelActiveControls(fold: false)
        layoutContents()
    }

    private func scheduleIdleFold() {
        cancelIdleFold()
        guard compactExpanded else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0.01, idleFoldDelay))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.compactExpanded else { self.cancelIdleFold(); return }
            if self.isInteracting {
                self.scheduleIdleFold()
                return
            }
            self.cancelIdleFold()
            self.compactExpanded = false
            self.cancelActiveControls(fold: false)
            self.layoutContents()
        }
        timer.resume()
        idleTimer = timer
    }

    private func cancelIdleFold() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func resetIdleFold() {
        guard compactExpanded, mode == .compact, !isScrollActive else { return }
        scheduleIdleFold()
    }

    private func isControlTouch(_ view: UIView?) -> Bool {
        var current = view
        while let v = current, v !== self {
            if v === handle || v is TrackpadControlButton || v is TrackpadScrollRail { return true }
            current = v.superview
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !isControlTouch(touch.view)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        (gestureRecognizer === pinch && otherGestureRecognizer === twoFingerPan) ||
            (gestureRecognizer === twoFingerPan && otherGestureRecognizer === pinch)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === relativePan {
            guard !longPressHeld else { return false }
            if mode == .docked {
                return dockedFrame.contains(gestureRecognizer.location(in: self))
            }
            return true
        }
        if gestureRecognizer === longPress {
            if mode == .docked {
                return dockedFrame.contains(gestureRecognizer.location(in: self))
            }
            return true
        }
        if gestureRecognizer === singleTap || gestureRecognizer === doubleTap {
            if mode == .docked {
                return dockedFrame.contains(gestureRecognizer.location(in: self))
            }
            return true
        }
        return true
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
        resetIdleFold()
    }

    @objc private func handleRelativePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            relativeActive = true
            lastEventTimestamp = ProcessInfo.processInfo.systemUptime
            resetIdleFold()
        case .changed:
            let translation = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            guard translation != .zero else { return }
            handleRelative(delta: translation, timestamp: ProcessInfo.processInfo.systemUptime)
        case .ended, .cancelled, .failed:
            let translation = gesture.translation(in: self)
            if translation != .zero {
                handleRelative(delta: translation, timestamp: ProcessInfo.processInfo.systemUptime)
                gesture.setTranslation(.zero, in: self)
            }
            relativeActive = false
            lastEventTimestamp = 0
            resetIdleFold()
        default:
            break
        }
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        handleTap(double: false)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        handleTap(double: true)
    }

    func handleTap(double: Bool) {
        guard !longPressHeld, !isScrollActive else { return }
        onClick?(double ? 2 : 1)
        resetIdleFold()
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onMenu?()
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            beginLongPress(at: point)
        case .changed:
            moveLongPress(to: point, timestamp: ProcessInfo.processInfo.systemUptime)
        case .ended, .cancelled, .failed:
            endLongPress(cancelled: gesture.state != .ended)
        default:
            break
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began: onPinchBegan?(point)
        case .changed: onPinchChanged?(gesture.scale, point)
        case .ended, .cancelled, .failed: onPinchEnded?()
        default: break
        }
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onPanBegan?()
        case .changed:
            let translation = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            onPanChanged?(translation)
        case .ended, .cancelled, .failed: onPanEnded?()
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

    func simulateTwoFingerMenu() { onMenu?() }
    func simulatePinchBegan(at point: CGPoint) { onPinchBegan?(point) }
    func simulatePinchChanged(scale: CGFloat, at point: CGPoint) { onPinchChanged?(scale, point) }
    func simulatePinchEnded() { onPinchEnded?() }
    func simulatePanBegan() { onPanBegan?() }
    func simulatePanChanged(_ translation: CGPoint) { onPanChanged?(translation) }
    func simulatePanEnded() { onPanEnded?() }

    func beginLongPress(at point: CGPoint, timestamp: TimeInterval = 0) {
        guard mode == .compact || dockedFrame.contains(point) else { return }
        longPressHeld = true
        longPressLastPoint = point
        pressButton(0)
        updateLoupe(force: true)
        resetIdleFold()
    }

    func moveLongPress(to point: CGPoint, timestamp: TimeInterval = 0) {
        guard longPressHeld else { return }
        let delta = CGPoint(x: point.x - longPressLastPoint.x, y: point.y - longPressLastPoint.y)
        longPressLastPoint = point
        guard delta != .zero else { return }
        handleRelative(delta: delta, timestamp: timestamp > 0 ? timestamp : ProcessInfo.processInfo.systemUptime)
        updateLoupe(force: false)
    }

    func endLongPress(cancelled: Bool = false, timestamp: TimeInterval = 0) {
        guard longPressHeld else { return }
        longPressHeld = false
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
        for button in heldButtons.sorted() {
            onButton?(button, false)
        }
        heldButtons.removeAll()
        longPressHeld = false
        relativeActive = false
        lastEventTimestamp = 0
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
            compactExpanded = false
            cancelIdleFold()
        }
    }

    func cancel(fold: Bool = true) {
        cancelIdleFold()
        cancelActiveControls(fold: fold)
        compactLeft.cancel()
        compactRight.cancel()
        compactScroll.cancel()
        dockedLeft.cancel()
        dockedRight.cancel()
        dockedScroll.cancel()
        layoutContents()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden && isUserInteractionEnabled, bounds.contains(point) else { return false }
        if mode == .docked { return dockedFrame.contains(point) }
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutContents()
    }
}
