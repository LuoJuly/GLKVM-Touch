import UIKit

struct DesktopPresentation: Equatable {
    static let minZoom: CGFloat = 1
    static let maxZoom: CGFloat = 8
    let rawBounds: CGRect
    let viewSize: CGSize
    let zoom: CGFloat
    let pan: CGPoint

    init(rawBounds: CGRect, viewSize: CGSize, zoom: CGFloat = 1, pan: CGPoint = .zero) {
        self.rawBounds = rawBounds
        self.viewSize = viewSize
        self.zoom = Self.clampZoom(zoom)
        self.pan = pan
    }

    static func clampZoom(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return minZoom }
        return min(maxZoom, max(minZoom, value))
    }

    var isValid: Bool {
        rawBounds.minX.isFinite && rawBounds.minY.isFinite && rawBounds.width.isFinite &&
            rawBounds.height.isFinite && rawBounds.width > 0 && rawBounds.height > 0 &&
            viewSize.width.isFinite && viewSize.height.isFinite && viewSize.width > 0 && viewSize.height > 0
    }

    var rawRect: CGRect {
        guard isValid else { return .zero }
        return CGRect(x: rawBounds.minX * viewSize.width, y: rawBounds.minY * viewSize.height,
                      width: rawBounds.width * viewSize.width, height: rawBounds.height * viewSize.height)
    }

    var rawCenter: CGPoint { CGPoint(x: rawRect.midX, y: rawRect.midY) }
    var viewCenter: CGPoint { CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) }

    var fitScale: CGFloat {
        guard isValid else { return 1 }
        let r = rawRect
        return min(viewSize.width / r.width, viewSize.height / r.height)
    }

    var displayScale: CGFloat { fitScale * zoom }
    var displayedSize: CGSize {
        let r = rawRect
        return CGSize(width: r.width * displayScale, height: r.height * displayScale)
    }

    var panLimit: CGPoint {
        let size = displayedSize
        return CGPoint(x: max(0, (size.width - viewSize.width) / 2),
                       y: max(0, (size.height - viewSize.height) / 2))
    }

    func clampedPan(_ proposed: CGPoint) -> CGPoint {
        let limit = panLimit
        let x = proposed.x.isFinite ? proposed.x : 0
        let y = proposed.y.isFinite ? proposed.y : 0
        return CGPoint(x: min(limit.x, max(-limit.x, x)), y: min(limit.y, max(-limit.y, y)))
    }

    var effectivePan: CGPoint { clampedPan(pan) }
    var displayCenter: CGPoint {
        let center = viewCenter
        let p = effectivePan
        return CGPoint(x: center.x + p.x, y: center.y + p.y)
    }

    var displayedRect: CGRect {
        let center = displayCenter
        let size = displayedSize
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    var clippedRect: CGRect {
        guard isValid else { return .zero }
        let clipped = displayedRect.intersection(CGRect(origin: .zero, size: viewSize))
        return clipped.isNull || clipped.isEmpty ? .zero : clipped
    }

    var normalizedBounds: CGRect {
        let clipped = clippedRect
        guard clipped.width > 0, clipped.height > 0 else { return .zero }
        let x = min(1, max(0, clipped.minX / viewSize.width))
        let y = min(1, max(0, clipped.minY / viewSize.height))
        let width = min(clipped.width / viewSize.width, 1 - x)
        let height = min(clipped.height / viewSize.height, 1 - y)
        return CGRect(x: x, y: y, width: max(0, width), height: max(0, height))
    }

    var hostTransform: CGAffineTransform { CGAffineTransform(scaleX: displayScale, y: displayScale) }
    var hostCenter: CGPoint {
        let scale = displayScale
        let raw = rawCenter
        let view = viewCenter
        let display = displayCenter
        return CGPoint(x: display.x - scale * (raw.x - view.x), y: display.y - scale * (raw.y - view.y))
    }

    var maskFrame: CGRect { rawRect }

    func inverseHost(_ point: CGPoint) -> CGPoint {
        guard displayScale > 0, displayScale.isFinite else { return rawCenter }
        let raw = rawCenter
        let center = displayCenter
        return CGPoint(x: raw.x + (point.x - center.x) / displayScale,
                       y: raw.y + (point.y - center.y) / displayScale)
    }

    func inverseNormalized(_ point: CGPoint) -> CGPoint {
        guard isValid else { return .zero }
        let host = inverseHost(point)
        return CGPoint(x: host.x / viewSize.width, y: host.y / viewSize.height)
    }

    func containerPoint(forHost host: CGPoint) -> CGPoint {
        let center = displayCenter
        let raw = rawCenter
        let scale = displayScale
        return CGPoint(x: center.x + scale * (host.x - raw.x),
                       y: center.y + scale * (host.y - raw.y))
    }

    func clampPointToClipped(_ point: CGPoint) -> CGPoint {
        let clipped = clippedRect
        guard clipped.width > 0, clipped.height > 0 else { return viewCenter }
        return CGPoint(x: min(clipped.maxX, max(clipped.minX, point.x)),
                       y: min(clipped.maxY, max(clipped.minY, point.y)))
    }

    func contains(_ point: CGPoint) -> Bool {
        let clipped = clippedRect
        return clipped.width > 0 && clipped.height > 0 && clipped.contains(point)
    }

    func anchored(hostPoint: CGPoint, at point: CGPoint, zoom newZoom: CGFloat) -> (zoom: CGFloat, pan: CGPoint) {
        let z = Self.clampZoom(newZoom)
        let base = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, zoom: z, pan: .zero)
        guard base.isValid, base.displayScale > 0 else { return (z, .zero) }
        let half = base.viewCenter
        let raw = base.rawCenter
        let target = CGPoint(x: point.x - half.x - base.displayScale * (hostPoint.x - raw.x),
                             y: point.y - half.y - base.displayScale * (hostPoint.y - raw.y))
        return (z, base.clampedPan(target))
    }

    var signature: String {
        let values: [CGFloat] = [
            rawBounds.minX, rawBounds.minY, rawBounds.width, rawBounds.height,
            viewSize.width, viewSize.height, zoom,
            effectivePan.x, effectivePan.y, displayScale,
            normalizedBounds.minX, normalizedBounds.minY, normalizedBounds.width, normalizedBounds.height
        ]
        return values.map { String(format: "%.4f", Double($0)) }.joined(separator: ",")
    }
}

final class DesktopTouchOverlay: UIView, UIGestureRecognizerDelegate {
    var onSingleTap: ((CGPoint) -> Void)?
    var onDoubleTap: ((CGPoint) -> Void)?
    var onTwoFingerTap: ((CGPoint) -> Void)?
    var onLongPressBegan: ((CGPoint) -> Void)?
    var onLongPressMoved: ((CGPoint) -> Void)?
    var onLongPressEnded: (() -> Void)?
    var onScrollBegan: ((CGPoint) -> Void)?
    var onScrollChanged: ((CGPoint) -> Void)?
    var onScrollEnded: (() -> Void)?
    var onPinchBegan: ((CGPoint) -> Void)?
    var onPinchChanged: ((CGFloat, CGPoint) -> Void)?
    var onPinchEnded: (() -> Void)?
    var onPanBegan: (() -> Void)?
    var onPanChanged: ((CGPoint) -> Void)?
    var onPanEnded: (() -> Void)?
    private let pinch = UIPinchGestureRecognizer()
    private let threeFingerPan = UIPanGestureRecognizer()
    private let parallelScroll = DesktopParallelScrollRecognizer()
    private let tap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()
    private var pinchActive = false
    private var threeFingerActive = false
    private var scrollActive = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "desktopOverlay"
        tap.addTarget(self, action: #selector(handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.numberOfTouchesRequired = 1
        addGestureRecognizer(tap)
        doubleTap.addTarget(self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.numberOfTouchesRequired = 1
        addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 8
        addGestureRecognizer(longPress)
        tap.require(toFail: longPress)
        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2
        addGestureRecognizer(twoFingerTap)
        tap.require(toFail: twoFingerTap)
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
        threeFingerPan.addTarget(self, action: #selector(handleThreeFingerPan(_:)))
        threeFingerPan.minimumNumberOfTouches = 3
        threeFingerPan.maximumNumberOfTouches = 3
        addGestureRecognizer(threeFingerPan)
        parallelScroll.onBegan = { [weak self] point in
            guard let self else { return }
            self.scrollActive = true
            self.onScrollBegan?(point)
        }
        parallelScroll.onChanged = { [weak self] delta in self?.onScrollChanged?(delta) }
        parallelScroll.onEnded = { [weak self] in
            guard let self else { return }
            self.scrollActive = false
            self.onScrollEnded?()
        }
        parallelScroll.canBegin = { [weak self] in
            guard let self else { return false }
            return !self.pinchActive && !self.threeFingerActive
        }
        addGestureRecognizer(parallelScroll)
        tap.delegate = self
        doubleTap.delegate = self
        twoFingerTap.delegate = self
        longPress.delegate = self
        pinch.delegate = self
        threeFingerPan.delegate = self
        parallelScroll.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinch { return !scrollActive && !threeFingerActive }
        if gestureRecognizer === threeFingerPan { return !scrollActive && !pinchActive }
        if gestureRecognizer === parallelScroll { return !pinchActive && !threeFingerActive }
        return true
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onSingleTap?(gesture.location(in: self))
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onDoubleTap?(gesture.location(in: self))
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began: onLongPressBegan?(point)
        case .changed: onLongPressMoved?(point)
        case .ended, .cancelled, .failed: onLongPressEnded?()
        default: break
        }
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onTwoFingerTap?(gesture.location(in: self))
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchActive = true
            onPinchBegan?(gesture.location(in: self))
        case .changed: onPinchChanged?(gesture.scale, gesture.location(in: self))
        case .ended, .cancelled, .failed:
            pinchActive = false
            onPinchEnded?()
        default: break
        }
    }

    @objc private func handleThreeFingerPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            threeFingerActive = true
            onPanBegan?()
        case .changed: onPanChanged?(gesture.translation(in: self))
        case .ended, .cancelled, .failed:
            threeFingerActive = false
            onPanEnded?()
        default: break
        }
    }

    func simulateTwoFingerTap(at point: CGPoint) { onTwoFingerTap?(point) }
    func simulateDoubleTap(at point: CGPoint) { onDoubleTap?(point) }
    func simulateLongPressBegan(at point: CGPoint) { onLongPressBegan?(point) }
    func simulateLongPressMoved(to point: CGPoint) { onLongPressMoved?(point) }
    func simulateLongPressEnded() { onLongPressEnded?() }
    func simulateScrollBegan(at point: CGPoint) {
        scrollActive = true
        onScrollBegan?(point)
    }
    func simulateScrollChanged(delta: CGPoint) { onScrollChanged?(delta) }
    func simulateScrollEnded() {
        scrollActive = false
        onScrollEnded?()
    }
    func simulatePinchBegan(at point: CGPoint) {
        pinchActive = true
        onPinchBegan?(point)
    }
    func simulatePinchChanged(scale: CGFloat, at point: CGPoint) { onPinchChanged?(scale, point) }
    func simulatePinchEnded() {
        pinchActive = false
        onPinchEnded?()
    }
    func simulatePanBegan() {
        threeFingerActive = true
        onPanBegan?()
    }
    func simulatePanChanged(totalTranslation: CGPoint) { onPanChanged?(totalTranslation) }
    func simulatePanEnded() {
        threeFingerActive = false
        onPanEnded?()
    }
}

final class ConsoleContainerView: UIView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
