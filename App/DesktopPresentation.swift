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
    var onTwoFingerTap: (() -> Void)?
    var onPinchBegan: ((CGPoint) -> Void)?
    var onPinchChanged: ((CGFloat, CGPoint) -> Void)?
    var onPinchEnded: (() -> Void)?
    var onPanBegan: (() -> Void)?
    var onPanChanged: ((CGPoint) -> Void)?
    var onPanEnded: (() -> Void)?
    private let pinch = UIPinchGestureRecognizer()
    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private let twoFingerTap = UITapGestureRecognizer()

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
        twoFingerTap.addTarget(self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2
        addGestureRecognizer(twoFingerTap)
        tap.require(toFail: twoFingerTap)
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        addGestureRecognizer(pan)
        tap.delegate = self
        twoFingerTap.delegate = self
        pinch.delegate = self
        pan.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return (gestureRecognizer === pinch && otherGestureRecognizer === pan) ||
            (gestureRecognizer === pan && otherGestureRecognizer === pinch)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onSingleTap?(gesture.location(in: self))
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onTwoFingerTap?()
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began: onPinchBegan?(gesture.location(in: self))
        case .changed: onPinchChanged?(gesture.scale, gesture.location(in: self))
        case .ended, .cancelled, .failed: onPinchEnded?()
        default: break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onPanBegan?()
        case .changed: onPanChanged?(gesture.translation(in: self))
        case .ended, .cancelled, .failed: onPanEnded?()
        default: break
        }
    }
}

final class ConsoleContainerView: UIView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
