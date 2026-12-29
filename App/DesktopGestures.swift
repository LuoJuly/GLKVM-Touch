import UIKit
import UIKit.UIGestureRecognizerSubclass

// Discard pending taps and active gestures tied to a previous desktop layout.
// Leave disabled recognizers and external mouse capture alone.
@MainActor
func cancelDesktopGestures(_ gestures: [UIGestureRecognizer]) {
    for gesture in gestures where gesture.isEnabled {
        gesture.isEnabled = false
        gesture.isEnabled = true
    }
}

enum DesktopPressRules {
    static let dragDelay: TimeInterval = 0.16
    static let rightClickDelay: TimeInterval = 0.38
    static let slop: CGFloat = 5
}

// A still finger never presses the left button. Only movement after a short
// pause commits to dragging, leaving immediate swipes to the trackpad.
final class DesktopPressRecognizer: UIGestureRecognizer {
    private(set) var origin = CGPoint.zero
    private(set) var point = CGPoint.zero
    private(set) var dragging = false
    private var start: TimeInterval?
    var feedback: ((MouseAction) -> Void)?

    private func preview(_ action: MouseAction, after delay: TimeInterval, started: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.state == .possible, self.start == started,
                  !self.dragging, self.view?.window != nil else { return }
            self.feedback?(action)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard start == nil, touches.count == 1, let touch = touches.first else {
            state = dragging ? .cancelled : .failed
            return
        }
        origin = touch.location(in: view)
        point = origin
        start = touch.timestamp
        preview(.drag, after: DesktopPressRules.dragDelay, started: touch.timestamp)
        preview(.rightClick, after: DesktopPressRules.rightClickDelay, started: touch.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let touch = touches.first else { return }
        point = touch.location(in: view)
        if dragging {
            state = .changed
        } else if hypot(point.x - origin.x, point.y - origin.y) >= DesktopPressRules.slop {
            guard touch.timestamp - start >= DesktopPressRules.dragDelay else {
                state = .failed
                return
            }
            dragging = true
            state = .began
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let touch = touches.first else { return }
        let end = touch.location(in: view)
        let heldStill = touch.timestamp - start >= DesktopPressRules.rightClickDelay &&
            hypot(end.x - origin.x, end.y - origin.y) < DesktopPressRules.slop
        state = dragging || heldStill ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = dragging ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        start = nil
        dragging = false
    }
}

struct DesktopWheelTracker {
    static let pointsPerStep: CGFloat = 24
    static let maxStepsPerEvent = 8
    var axisLockThreshold: CGFloat = 4
    private(set) var axis: Axis?
    private var remainder: CGFloat = 0
    private var pending = CGPoint.zero

    enum Axis: Equatable { case horizontal, vertical }

    mutating func begin(threshold: CGFloat? = nil) {
        axis = nil
        remainder = 0
        pending = .zero
        if let threshold { axisLockThreshold = max(0.5, threshold) }
    }

    mutating func consume(delta: CGPoint, speed: CGFloat = 1) -> (x: Int, y: Int) {
        guard delta.x.isFinite, delta.y.isFinite else { return (0, 0) }
        let scale = speed.isFinite ? max(0.25, min(2.5, speed)) : 1
        let scalar: CGFloat
        if axis == nil {
            pending.x += delta.x
            pending.y += delta.y
            guard pending.x.isFinite, pending.y.isFinite else {
                pending = .zero
                return (0, 0)
            }
            guard hypot(pending.x, pending.y) >= axisLockThreshold else { return (0, 0) }
            axis = abs(pending.x) > abs(pending.y) ? .horizontal : .vertical
            scalar = (axis == .horizontal ? pending.x : pending.y) * scale
            pending = .zero
        } else {
            scalar = (axis == .horizontal ? delta.x : delta.y) * scale
        }
        guard scalar.isFinite else { return (0, 0) }
        remainder += scalar
        guard remainder.isFinite else { remainder = 0; return (0, 0) }
        let rawUnits = remainder / Self.pointsPerStep
        let limit = CGFloat(Self.maxStepsPerEvent)
        if abs(rawUnits) >= limit {
            let steps = rawUnits > 0 ? Self.maxStepsPerEvent : -Self.maxStepsPerEvent
            remainder = 0
            return axis == .horizontal ? (steps, 0) : (0, steps)
        }
        let raw = Int(rawUnits.rounded(.towardZero))
        guard raw != 0 else { return (0, 0) }
        remainder -= CGFloat(raw) * Self.pointsPerStep
        return axis == .horizontal ? (raw, 0) : (0, raw)
    }

    mutating func end() {
        axis = nil
        remainder = 0
        pending = .zero
    }
}

struct LockedZoomAccumulator {
    static let stepsPerDoubling: CGFloat = 4
    static let maxStepsPerUpdate = 4
    private var remainder: CGFloat = 0
    private(set) var lastScale: CGFloat = 1

    mutating func begin() {
        remainder = 0
        lastScale = 1
    }

    mutating func consume(scale: CGFloat, speed: CGFloat = 1) -> Int {
        let current = scale.isFinite && scale > 0.01 ? scale : 1
        let previous = lastScale > 0.01 ? lastScale : 1
        lastScale = current
        let ratio = current / previous
        guard ratio.isFinite, ratio > 0 else { return 0 }
        let speedScale = speed.isFinite ? max(0.25, min(2.5, speed)) : 1
        let delta = CGFloat(log2(Double(ratio)) * Double(Self.stepsPerDoubling) * Double(speedScale))
        remainder += delta
        let raw = Int(remainder.rounded(.towardZero))
        guard raw != 0 else { return 0 }
        let clamped = max(-Self.maxStepsPerUpdate, min(Self.maxStepsPerUpdate, raw))
        remainder -= CGFloat(raw)
        return clamped
    }

    mutating func end() {
        lastScale = 1
        remainder = 0
    }
}

final class DesktopParallelScrollRecognizer: UIGestureRecognizer {
    var onBegan: ((CGPoint) -> Void)?
    var onChanged: ((CGPoint) -> Void)?
    var onEnded: (() -> Void)?
    private var scrolling = false
    var canBegin: (() -> Bool)?
    private var tracked: [ObjectIdentifier: UITouch] = [:]
    private var baseCentroid = CGPoint.zero
    private var lastCentroid = CGPoint.zero
    private var baseSpan: CGFloat = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    required init?(coder: NSCoder) { fatalError() }

    private func centroid() -> CGPoint {
        guard !tracked.isEmpty else { return .zero }
        var x: CGFloat = 0, y: CGFloat = 0
        for touch in tracked.values {
            let p = touch.location(in: view)
            x += p.x; y += p.y
        }
        let n = CGFloat(tracked.count)
        return CGPoint(x: x / n, y: y / n)
    }

    private func span() -> CGFloat {
        let points = tracked.values.map { $0.location(in: view) }
        guard points.count == 2 else { return 0 }
        return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    }

    private func resetTracked() {
        tracked.removeAll()
        baseSpan = 0
        baseCentroid = .zero
        lastCentroid = .zero
        if scrolling {
            scrolling = false
            onEnded?()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let wasActive = state == .began || state == .changed
        if state == .possible || wasActive {
            for touch in touches { tracked[ObjectIdentifier(touch)] = touch }
        }
        if wasActive {
            state = .cancelled
            resetTracked()
            return
        }
        guard state == .possible else { return }
        if tracked.count > 2 {
            state = .failed
            resetTracked()
            return
        }
        if tracked.count == 2 {
            baseCentroid = centroid()
            lastCentroid = baseCentroid
            baseSpan = max(1, span())
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible || state == .began || state == .changed,
              tracked.count == 2 else { return }
        let center = centroid()
        let currentSpan = span()
        let dist = hypot(center.x - baseCentroid.x, center.y - baseCentroid.y)
        let spanDelta = abs(currentSpan - baseSpan)
        if state == .possible {
            guard max(dist, spanDelta) >= 5 else { return }
            guard spanDelta <= dist * 0.8, canBegin?() ?? true else {
                state = .failed
                resetTracked()
                return
            }
            state = .began
            guard state == .began || state == .changed else { return }
            lastCentroid = center
            scrolling = true
            onBegan?(center)
            return
        }
        guard state == .began || state == .changed else { return }
        let delta = CGPoint(x: center.x - lastCentroid.x, y: center.y - lastCentroid.y)
        lastCentroid = center
        guard delta != .zero else { return }
        state = .changed
        onChanged?(delta)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { tracked.removeValue(forKey: ObjectIdentifier(touch)) }
        if state == .began || state == .changed {
            guard tracked.count < 2 else { return }
            state = .ended
            resetTracked()
        } else if state == .possible {
            if tracked.isEmpty { state = .failed }
            resetTracked()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed {
            state = .cancelled
        } else if state == .possible {
            state = .failed
        }
        resetTracked()
    }

    override func reset() {
        super.reset()
        resetTracked()
    }
}
