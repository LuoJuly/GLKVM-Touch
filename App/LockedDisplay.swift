import UIKit

enum LockedThreeFingerSwipe: Equatable { case up, down }
enum LockedFourFingerSwipe: Equatable { case left, right }

enum LockedGestureRules {
    static let longPressDelay: TimeInterval = 0.38
    static let scrollSlop: CGFloat = 5
    static let dragSlop: CGFloat = 8
    static let swipeMinDistance: CGFloat = 60
    static let swipeAxisRatio: CGFloat = 1.4
    static let twoFingerTapMaxDuration: TimeInterval = 0.4

    static func threeFingerSwipe(delta: CGPoint, fingers: Int, maxFingers: Int) -> LockedThreeFingerSwipe? {
        guard fingers == 3, maxFingers == 3,
              delta.x.isFinite, delta.y.isFinite else { return nil }
        guard abs(delta.y) >= swipeMinDistance, abs(delta.y) > abs(delta.x) * swipeAxisRatio else { return nil }
        return delta.y < 0 ? .up : .down
    }

    static func fourFingerSwipe(delta: CGPoint, fingers: Int, maxFingers: Int) -> LockedFourFingerSwipe? {
        guard fingers == 4, maxFingers == 4,
              delta.x.isFinite, delta.y.isFinite else { return nil }
        guard abs(delta.x) >= swipeMinDistance, abs(delta.x) > abs(delta.y) * swipeAxisRatio else { return nil }
        return delta.x < 0 ? .left : .right
    }
}

final class LockedTouchSurface: UIView {
    var isPointAllowed: ((CGPoint) -> Bool)?
    var onTap: ((CGPoint) -> Void)?
    var onRightTap: ((CGPoint) -> Void)?
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    var onScrollBegan: ((CGPoint) -> Void)?
    var onScrollDelta: ((CGPoint) -> Void)?
    var onScrollEnded: (() -> Void)?
    var onZoomBegan: ((CGPoint) -> Void)?
    var onZoomChanged: ((CGFloat, CGPoint) -> Void)?
    var onZoomEnded: (() -> Void)?
    var onThreeSwipe: ((LockedThreeFingerSwipe) -> Void)?
    var onFourSwipe: ((LockedFourFingerSwipe) -> Void)?

    private enum SingleState: Equatable { case idle, pending, longPending, dragging, scrolling, ignored }
    private enum MultiMode: Equatable { case none, twoUndecided, twoScroll, twoPinch, threePending, fourPending, invalid, finalizing }

    private var singleState: SingleState = .idle
    private var singleStart = CGPoint.zero
    private var singleLast = CGPoint.zero
    private var singleTimer: DispatchWorkItem?
    private var activeTouches: [ObjectIdentifier: UITouch] = [:]
    private var activePoints: [ObjectIdentifier: CGPoint] = [:]
    private var multiMode: MultiMode = .none
    private var multiBaseCentroid = CGPoint.zero
    private var multiLastCentroid = CGPoint.zero
    private var multiBaseSpan: CGFloat = 1
    private var multiStartTime: TimeInterval = 0
    private var multiMaxFingers = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        isUserInteractionEnabled = true
        accessibilityIdentifier = "lockedTouchSurface"
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError() }

    private func allowed(_ point: CGPoint) -> Bool { isPointAllowed?(point) ?? true }

    private func centroid() -> CGPoint {
        guard !activePoints.isEmpty else { return .zero }
        var x: CGFloat = 0, y: CGFloat = 0
        for p in activePoints.values { x += p.x; y += p.y }
        let n = CGFloat(activePoints.count)
        return CGPoint(x: x / n, y: y / n)
    }

    private func span() -> CGFloat {
        guard activePoints.count == 2 else { return 0 }
        let p = Array(activePoints.values)
        return hypot(p[0].x - p[1].x, p[0].y - p[1].y)
    }

    private func cancelSingleTimer() {
        singleTimer?.cancel()
        singleTimer = nil
    }

    private func scheduleLongPressTimer() {
        cancelSingleTimer()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.singleState == .pending,
                  self.activePoints.count == 1 else { return }
            self.singleState = .longPending
        }
        singleTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LockedGestureRules.longPressDelay, execute: work)
    }

    private func endSingleIfNeeded() {
        cancelSingleTimer()
        if singleState == .dragging { onDragEnded?() }
        else if singleState == .scrolling { onScrollEnded?() }
        singleState = .idle
    }

    private func endMultiIfNeeded() {
        if multiMode == .twoScroll { onScrollEnded?() }
        else if multiMode == .twoPinch { onZoomEnded?() }
    }

    private func resetAll() {
        cancelSingleTimer()
        activeTouches.removeAll()
        activePoints.removeAll()
        singleState = .idle
        singleLast = .zero
        multiMode = .none
        multiBaseSpan = 1
        multiMaxFingers = 0
    }

    func cancelAll() {
        cancelSingleTimer()
        if singleState == .dragging { onDragEnded?() }
        else if singleState == .scrolling { onScrollEnded?() }
        endMultiIfNeeded()
        resetAll()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isHidden, isUserInteractionEnabled else { return }
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let point = touch.location(in: self)
            activeTouches[id] = touch
            activePoints[id] = point
        }
        let count = activePoints.count
        if count == 1 {
            let point = activePoints.values.first ?? .zero
            guard allowed(point) else {
                singleState = .ignored
                return
            }
            singleState = .pending
            singleStart = point
            singleLast = point
            multiMode = .none
            multiMaxFingers = 0
            scheduleLongPressTimer()
            return
        }
        cancelSingleTimer()
        if singleState == .dragging { onDragEnded?() }
        else if singleState == .scrolling { onScrollEnded?() }
        singleState = .ignored
        if multiMode == .twoScroll || multiMode == .twoPinch {
            endMultiIfNeeded()
            multiMode = .none
        }
        beginMulti(count: count)
    }

    private func beginMulti(count: Int) {
        let center = centroid()
        let ok = allowed(center)
        multiBaseCentroid = center
        multiLastCentroid = center
        multiBaseSpan = max(1, span())
        multiStartTime = ProcessInfo.processInfo.systemUptime
        multiMaxFingers = max(multiMaxFingers, count)
        guard ok else {
            multiMode = .invalid
            return
        }
        switch count {
        case 2:
            multiMode = multiMaxFingers == 2 ? .twoUndecided : .invalid
        case 3:
            multiMode = multiMaxFingers == 3 ? .threePending : .invalid
        case 4:
            multiMode = multiMaxFingers == 4 ? .fourPending : .invalid
        default:
            multiMode = .invalid
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            activePoints[ObjectIdentifier(touch)] = touch.location(in: self)
        }
        if multiMode == .none {
            guard activePoints.count == 1, let point = activePoints.values.first else { return }
            switch singleState {
            case .pending:
                let distance = hypot(point.x - singleStart.x, point.y - singleStart.y)
                guard distance > LockedGestureRules.scrollSlop else { return }
                cancelSingleTimer()
                singleState = .scrolling
                singleLast = point
                onScrollBegan?(singleStart)
                let delta = CGPoint(x: point.x - singleStart.x, y: point.y - singleStart.y)
                if delta != .zero { onScrollDelta?(delta) }
            case .longPending:
                let distance = hypot(point.x - singleStart.x, point.y - singleStart.y)
                guard distance > LockedGestureRules.dragSlop else { return }
                singleState = .dragging
                singleLast = point
                onDragBegan?(singleStart)
                onDragMoved?(point)
            case .dragging:
                singleLast = point
                onDragMoved?(point)
            case .scrolling:
                let delta = CGPoint(x: point.x - singleLast.x, y: point.y - singleLast.y)
                singleLast = point
                if delta != .zero { onScrollDelta?(delta) }
            default:
                break
            }
            return
        }
        let count = activePoints.count
        switch multiMode {
        case .twoUndecided:
            guard count == 2 else { return }
            let center = centroid()
            let currentSpan = span()
            let distance = hypot(center.x - multiBaseCentroid.x, center.y - multiBaseCentroid.y)
            let spanDelta = abs(currentSpan - multiBaseSpan)
            guard max(distance, spanDelta) >= 5 else { return }
            let scale = currentSpan / max(1, multiBaseSpan)
            if abs(scale - 1) > 0.06 && spanDelta > distance * 0.8 {
                multiMode = .twoPinch
                multiLastCentroid = center
                onZoomBegan?(multiBaseCentroid)
                onZoomChanged?(scale, center)
            } else {
                multiMode = .twoScroll
                onScrollBegan?(multiBaseCentroid)
                let delta = CGPoint(x: center.x - multiLastCentroid.x, y: center.y - multiLastCentroid.y)
                multiLastCentroid = center
                if delta != .zero { onScrollDelta?(delta) }
            }
        case .twoScroll:
            guard count == 2 else { return }
            let center = centroid()
            let delta = CGPoint(x: center.x - multiLastCentroid.x, y: center.y - multiLastCentroid.y)
            multiLastCentroid = center
            if delta != .zero { onScrollDelta?(delta) }
        case .twoPinch:
            guard count == 2 else { return }
            let center = centroid()
            let scale = span() / max(1, multiBaseSpan)
            onZoomChanged?(scale, center)
        case .threePending:
            if count == 3 { multiLastCentroid = centroid() }
        case .fourPending:
            if count == 4 { multiLastCentroid = centroid() }
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            activeTouches.removeValue(forKey: id)
            activePoints.removeValue(forKey: id)
        }
        if activePoints.isEmpty {
            finishAllTouches()
            resetAll()
            return
        }
        let count = activePoints.count
        if multiMode == .twoUndecided {
            multiMode = .finalizing
        } else if multiMode == .twoScroll || multiMode == .twoPinch {
            endMultiIfNeeded()
            multiMode = .finalizing
        }
    }

    private func finishAllTouches() {
        switch multiMode {
        case .none:
            switch singleState {
            case .pending: onTap?(singleStart)
            case .longPending: onRightTap?(singleStart)
            case .dragging: onDragEnded?()
            case .scrolling: onScrollEnded?()
            case .idle, .ignored: break
            }
        case .twoUndecided:
            // A two-finger tap is intentionally inert in locked mode; right click is a
            // stationary single-finger long press so it can never fire on a scroll attempt.
            break
        case .twoScroll:
            onScrollEnded?()
        case .twoPinch:
            onZoomEnded?()
        case .threePending:
            let delta = CGPoint(x: multiLastCentroid.x - multiBaseCentroid.x,
                                y: multiLastCentroid.y - multiBaseCentroid.y)
            if let swipe = LockedGestureRules.threeFingerSwipe(delta: delta, fingers: 3,
                                                               maxFingers: multiMaxFingers) {
                onThreeSwipe?(swipe)
            }
        case .fourPending:
            let delta = CGPoint(x: multiLastCentroid.x - multiBaseCentroid.x,
                                y: multiLastCentroid.y - multiBaseCentroid.y)
            if let swipe = LockedGestureRules.fourFingerSwipe(delta: delta, fingers: 4,
                                                              maxFingers: multiMaxFingers) {
                onFourSwipe?(swipe)
            }
        default:
            break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelAll()
    }

    func simulateTap(at point: CGPoint) { if allowed(point) { onTap?(point) } }
    func simulateRightTap(at point: CGPoint) { if allowed(point) { onRightTap?(point) } }
    func simulateDragBegan(at point: CGPoint) {
        guard allowed(point) else { return }
        onDragBegan?(point)
    }
    func simulateDragMoved(to point: CGPoint) { onDragMoved?(point) }
    func simulateDragEnded() { onDragEnded?() }
    func simulateScrollBegan(at point: CGPoint) {
        guard allowed(point) else { return }
        onScrollBegan?(point)
    }
    func simulateScrollDelta(_ delta: CGPoint) { onScrollDelta?(delta) }
    func simulateScrollEnded() { onScrollEnded?() }
    func simulateZoomBegan(at point: CGPoint) {
        guard allowed(point) else { return }
        onZoomBegan?(point)
    }
    func simulateZoomChanged(scale: CGFloat, at point: CGPoint) { onZoomChanged?(scale, point) }
    func simulateZoomEnded() { onZoomEnded?() }
    func simulateThreeSwipe(_ direction: LockedThreeFingerSwipe) {
        if let swipe = LockedGestureRules.threeFingerSwipe(
            delta: CGPoint(x: 0, y: direction == .up ? -LockedGestureRules.swipeMinDistance : LockedGestureRules.swipeMinDistance),
            fingers: 3, maxFingers: 3) { onThreeSwipe?(swipe) }
    }
    func simulateFourSwipe(_ direction: LockedFourFingerSwipe) {
        if let swipe = LockedGestureRules.fourFingerSwipe(
            delta: CGPoint(x: direction == .left ? -LockedGestureRules.swipeMinDistance : LockedGestureRules.swipeMinDistance, y: 0),
            fingers: 4, maxFingers: 4) { onFourSwipe?(swipe) }
    }
}

enum GestureHelpMode: Equatable {
    case normal, locked
}

enum GestureDiagram {
    case tap, doubleTap, twoFingerTap, move, scroll, pinch, threePan, holdDrag
    case lockedTap, lockedRight, lockedScroll, lockedZoom, lockedDrag, threeUp, threeDown, fourHorizontal
}

final class GestureIllustrationView: UIView {
    let diagram: GestureDiagram

    init(diagram: GestureDiagram) {
        self.diagram = diagram
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let scale = min(bounds.width / 140, bounds.height / 68)
        guard scale > 0 else { return }
        context.saveGState()
        context.translateBy(x: (bounds.width - 140 * scale) / 2,
                            y: (bounds.height - 68 * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let soft = UIColor(white: 0.96, alpha: 0.92)
        let mid = UIColor(white: 0.78, alpha: 0.82)
        let accent = UIColor(red: 1.0, green: 0.35, blue: 0.52, alpha: 1)
        let blue = UIColor(red: 0.45, green: 0.74, blue: 1.0, alpha: 1)
        let dim = UIColor(white: 0.72, alpha: 0.42)

        func rounded(_ box: CGRect, _ radius: CGFloat, _ color: UIColor) {
            let path = UIBezierPath(roundedRect: box, cornerRadius: radius)
            color.setFill()
            path.fill()
        }
        func dot(_ center: CGPoint, _ radius: CGFloat, _ color: UIColor) {
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                                        width: radius * 2, height: radius * 2)).fill()
        }
        func ring(_ center: CGPoint, _ radius: CGFloat, _ width: CGFloat, _ color: UIColor) {
            color.setStroke()
            let path = UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                   width: radius * 2, height: radius * 2))
            path.lineWidth = width
            path.stroke()
        }
        func arrow(from start: CGPoint, to end: CGPoint, color: UIColor,
                   width: CGFloat = 2.2, head: CGFloat = 6) {
            color.setStroke()
            let path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: end)
            path.lineWidth = width
            path.stroke()
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 0.01 else { return }
            let ux = dx / length
            let uy = dy / length
            let back = head * 0.86
            let half = head * 0.5
            let left = CGPoint(x: end.x - ux * back - uy * half,
                               y: end.y - uy * back + ux * half)
            let right = CGPoint(x: end.x - ux * back + uy * half,
                                y: end.y - uy * back - ux * half)
            let cap = UIBezierPath()
            cap.move(to: left)
            cap.addLine(to: end)
            cap.addLine(to: right)
            cap.lineWidth = width
            cap.stroke()
        }
        func doubleArrow(from start: CGPoint, to end: CGPoint, color: UIColor) {
            arrow(from: start, to: end, color: color)
            arrow(from: end, to: start, color: color)
        }
        func hand(fingers: [CGFloat], centerX: CGFloat = 74, contacts: Bool = true,
                  contactsAccent: UIColor? = nil) {
            let contactColor = contactsAccent ?? accent
            let palmWidth: CGFloat = fingers.count > 3 ? 40 : 38
            rounded(CGRect(x: centerX - palmWidth / 2, y: 29, width: palmWidth, height: 27),
                    12, mid)
            let thumb = UIBezierPath(roundedRect: CGRect(x: -9, y: -4.5, width: 19, height: 9),
                                     cornerRadius: 4.5)
            context.saveGState()
            context.translateBy(x: centerX - palmWidth / 2 - 2, y: 38)
            context.rotate(by: -0.62)
            soft.setFill()
            thumb.fill()
            context.restoreGState()
            for x in fingers {
                rounded(CGRect(x: x - 5.5, y: 10, width: 11, height: 27), 5.5, soft)
                if contacts {
                    ring(CGPoint(x: x, y: 11.5), 4.2, 1.8, contactColor)
                    dot(CGPoint(x: x, y: 11.5), 1.7, soft)
                }
            }
        }

        switch diagram {
        case .tap, .lockedTap:
            hand(fingers: [74])
            ring(CGPoint(x: 74, y: 11.5), 7.5, 2.0, accent)
            dot(CGPoint(x: 74, y: 11.5), 2.4, soft)
            arrow(from: CGPoint(x: 104, y: 24), to: CGPoint(x: 124, y: 24), color: blue)
        case .doubleTap:
            hand(fingers: [70])
            ring(CGPoint(x: 70, y: 11.5), 7.5, 2.0, accent)
            ring(CGPoint(x: 70, y: 11.5), 3.4, 1.5, accent)
            dot(CGPoint(x: 70, y: 11.5), 1.4, soft)
            ring(CGPoint(x: 102, y: 20), 6.5, 1.8, blue)
            dot(CGPoint(x: 102, y: 20), 2.0, blue)
            arrow(from: CGPoint(x: 110, y: 36), to: CGPoint(x: 124, y: 50), color: dim, width: 1.6)
        case .twoFingerTap:
            hand(fingers: [62, 86])
            ring(CGPoint(x: 62, y: 11.5), 6.2, 1.8, accent)
            ring(CGPoint(x: 86, y: 11.5), 6.2, 1.8, accent)
            dot(CGPoint(x: 62, y: 11.5), 2.0, soft)
            dot(CGPoint(x: 86, y: 11.5), 2.0, soft)
            doubleArrow(from: CGPoint(x: 108, y: 34), to: CGPoint(x: 128, y: 34), color: blue)
        case .holdDrag, .lockedDrag:
            hand(fingers: [72])
            ring(CGPoint(x: 72, y: 11.5), 9.5, 2.4, accent)
            dot(CGPoint(x: 72, y: 11.5), 2.2, soft)
            arrow(from: CGPoint(x: 94, y: 34), to: CGPoint(x: 128, y: 34), color: accent)
            arrow(from: CGPoint(x: 94, y: 46), to: CGPoint(x: 118, y: 46), color: dim, width: 1.6)
        case .lockedRight:
            hand(fingers: [74])
            ring(CGPoint(x: 74, y: 11.5), 9.0, 2.4, accent)
            ring(CGPoint(x: 74, y: 11.5), 5.0, 1.4, accent)
            dot(CGPoint(x: 74, y: 11.5), 1.8, soft)
            dot(CGPoint(x: 104, y: 22), 4.2, accent)
            dot(CGPoint(x: 114, y: 22), 2.4, soft)
        case .move:
            hand(fingers: [74], contacts: false)
            dot(CGPoint(x: 74, y: 11.5), 3.0, blue)
            doubleArrow(from: CGPoint(x: 104, y: 34), to: CGPoint(x: 128, y: 34), color: blue)
            doubleArrow(from: CGPoint(x: 116, y: 18), to: CGPoint(x: 116, y: 52), color: blue)
            dot(CGPoint(x: 24, y: 42), 2.0, dim)
            dot(CGPoint(x: 32, y: 42), 2.0, dim)
        case .scroll, .lockedScroll:
            hand(fingers: [62, 86])
            doubleArrow(from: CGPoint(x: 108, y: 14), to: CGPoint(x: 108, y: 52), color: accent)
            arrow(from: CGPoint(x: 120, y: 34), to: CGPoint(x: 132, y: 34), color: blue, width: 1.8)
            arrow(from: CGPoint(x: 132, y: 46), to: CGPoint(x: 120, y: 46), color: blue, width: 1.8)
        case .pinch, .lockedZoom:
            hand(fingers: [54, 92], contacts: false)
            ring(CGPoint(x: 54, y: 11.5), 5.0, 1.8, accent)
            ring(CGPoint(x: 92, y: 11.5), 5.0, 1.8, accent)
            arrow(from: CGPoint(x: 36, y: 30), to: CGPoint(x: 52, y: 30), color: accent)
            arrow(from: CGPoint(x: 110, y: 30), to: CGPoint(x: 94, y: 30), color: accent)
            arrow(from: CGPoint(x: 36, y: 48), to: CGPoint(x: 54, y: 48), color: blue, width: 1.8)
            arrow(from: CGPoint(x: 110, y: 48), to: CGPoint(x: 92, y: 48), color: blue, width: 1.8)
        case .threePan:
            hand(fingers: [56, 72, 88])
            doubleArrow(from: CGPoint(x: 112, y: 14), to: CGPoint(x: 112, y: 52), color: accent)
            doubleArrow(from: CGPoint(x: 100, y: 34), to: CGPoint(x: 126, y: 34), color: blue)
            arrow(from: CGPoint(x: 24, y: 48), to: CGPoint(x: 24, y: 22), color: blue, width: 1.8)
        case .threeUp:
            hand(fingers: [56, 72, 88])
            arrow(from: CGPoint(x: 112, y: 54), to: CGPoint(x: 112, y: 12), color: accent, width: 2.8, head: 8)
            arrow(from: CGPoint(x: 24, y: 48), to: CGPoint(x: 24, y: 26), color: blue, width: 1.8)
        case .threeDown:
            hand(fingers: [56, 72, 88])
            arrow(from: CGPoint(x: 112, y: 12), to: CGPoint(x: 112, y: 54), color: accent, width: 2.8, head: 8)
            arrow(from: CGPoint(x: 24, y: 20), to: CGPoint(x: 24, y: 42), color: blue, width: 1.8)
        case .fourHorizontal:
            hand(fingers: [48, 61, 74, 87], centerX: 68)
            doubleArrow(from: CGPoint(x: 104, y: 34), to: CGPoint(x: 130, y: 34), color: accent)
            arrow(from: CGPoint(x: 118, y: 14), to: CGPoint(x: 130, y: 22), color: blue, width: 1.8)
            arrow(from: CGPoint(x: 118, y: 54), to: CGPoint(x: 130, y: 46), color: blue, width: 1.8)
        }
        context.restoreGState()
    }
}

final class LockedGestureGuideController: UIViewController {
    struct Card {
        let title: String
        let gesture: String
        let hint: String
        let diagram: GestureDiagram
    }
    private let pink = UIColor(red: 1.0, green: 0.35, blue: 0.52, alpha: 1)
    private let modeControl = UISegmentedControl(items: ["常规操作", "锁定显示"])
    private let noteLabel = UILabel()
    private let gridStack = UIStackView()
    private let scroll = UIScrollView()
    private var currentMode: GestureHelpMode

    private let normalCards: [Card] = [
        Card(title: "鼠标左键", gesture: "单指轻点", hint: "轻点", diagram: .tap),
        Card(title: "鼠标双击", gesture: "快速轻点两次", hint: "两次左击", diagram: .doubleTap),
        Card(title: "鼠标右键", gesture: "双指轻点", hint: "按钮 2", diagram: .twoFingerTap),
        Card(title: "按住拖动", gesture: "单指长按后移动", hint: "约 0.38 秒", diagram: .holdDrag),
        Card(title: "指针移动", gesture: "单指滑动", hint: "相对移动", diagram: .move),
        Card(title: "滚轮滚动", gesture: "双指平行滑动", hint: "上下 / 左右", diagram: .scroll),
        Card(title: "缩放视图", gesture: "双指捏合或张开", hint: "仅本地视图", diagram: .pinch),
        Card(title: "平移视图", gesture: "三指拖动", hint: "仅本地视图", diagram: .threePan)
    ]
    private let lockedCards: [Card] = [
        Card(title: "鼠标左键", gesture: "单指点击", hint: "轻点", diagram: .lockedTap),
        Card(title: "鼠标右键", gesture: "单指长按", hint: "长按后抬起", diagram: .lockedRight),
        Card(title: "应用内容滚动", gesture: "单指滑动或双指滑动", hint: "上下 / 左右", diagram: .lockedScroll),
        Card(title: "缩放应用内容", gesture: "双指捏合或张开", hint: "Ctrl + 滚轮", diagram: .lockedZoom),
        Card(title: "多选与拖动", gesture: "单指按住移动", hint: "按住拖动", diagram: .lockedDrag),
        Card(title: "展开所有应用", gesture: "三指上推", hint: "Win + Tab", diagram: .threeUp),
        Card(title: "显示桌面", gesture: "三指下推", hint: "Win + D", diagram: .threeDown),
        Card(title: "切换虚拟桌面", gesture: "四指左右滑动", hint: "四指左 / 右", diagram: .fourHorizontal)
    ]

    init(mode: GestureHelpMode = .normal) {
        self.currentMode = mode
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(red: 0.045, green: 0.05, blue: 0.065, alpha: 1)
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        ])
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        let title = UILabel()
        title.text = "手势帮助"
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = .white
        title.textAlignment = .center
        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)), for: .normal)
        close.tintColor = .white
        close.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        close.layer.cornerRadius = 17
        close.widthAnchor.constraint(equalToConstant: 34).isActive = true
        close.heightAnchor.constraint(equalToConstant: 34).isActive = true
        close.accessibilityIdentifier = "lockedGuideClose"
        close.accessibilityLabel = "关闭手势帮助"
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        header.addSubview(close)
        title.translatesAutoresizingMaskIntoConstraints = false
        close.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 44),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor)
        ])
        stack.addArrangedSubview(header)
        modeControl.selectedSegmentIndex = currentMode == .locked ? 1 : 0
        modeControl.accessibilityIdentifier = "gestureHelpMode"
        modeControl.accessibilityLabel = "手势模式"
        modeControl.selectedSegmentTintColor = UIColor.white.withAlphaComponent(0.20)
        modeControl.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .medium),
                                            .foregroundColor: UIColor.white.withAlphaComponent(0.68)], for: .normal)
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                                            .foregroundColor: UIColor.white], for: .selected)
        modeControl.addAction(UIAction { [weak self] _ in self?.modeChanged() }, for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        noteLabel.font = .systemFont(ofSize: 12, weight: .regular)
        noteLabel.textColor = UIColor.white.withAlphaComponent(0.56)
        noteLabel.numberOfLines = 0
        noteLabel.textAlignment = .center
        stack.addArrangedSubview(noteLabel)
        gridStack.axis = .vertical
        gridStack.spacing = 10
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(gridStack)
        rebuildCards()
    }

    private func modeChanged() {
        currentMode = modeControl.selectedSegmentIndex == 1 ? .locked : .normal
        rebuildCards()
        scroll.setContentOffset(.zero, animated: false)
    }

    private func rebuildCards() {
        guard isViewLoaded else { return }
        let locked = currentMode == .locked
        noteLabel.text = locked
            ? "仅在「锁定显示」模式生效，默认关闭；本地缩放与平移会冻结。\nWindows 映射取决于系统与应用支持，建议横屏使用。"
            : "常规模式：捏合与三指拖动只改变本地视图，不会发送 Windows 组合键。\n可在悬浮菜单开启「锁定显示模式」，随后查看锁定手势。"
        gridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let cards = locked ? lockedCards : normalCards
        var index = 0
        while index < cards.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.distribution = .fillEqually
            for _ in 0..<2 {
                if index < cards.count {
                    row.addArrangedSubview(makeCard(cards[index], locked: locked, index: index))
                    index += 1
                } else {
                    let spacer = UIView()
                    spacer.heightAnchor.constraint(equalToConstant: 168).isActive = true
                    row.addArrangedSubview(spacer)
                }
            }
            gridStack.addArrangedSubview(row)
        }
    }

    private func makeCard(_ item: Card, locked: Bool, index: Int) -> UIView {
        let card = UIView()
        card.backgroundColor = UIColor(red: 0.09, green: 0.095, blue: 0.115, alpha: 1)
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.7
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(equalToConstant: 168).isActive = true
        card.isAccessibilityElement = true
        card.accessibilityIdentifier = locked ? "lockedGuideCard\(index)" : "gestureGuideCard\(index)"
        card.accessibilityLabel = "\(item.title)，\(item.gesture)，\(item.hint)"

        let accent = UIView()
        accent.backgroundColor = pink
        accent.layer.cornerRadius = 1.5
        accent.translatesAutoresizingMaskIntoConstraints = false
        let titleLabel = UILabel()
        titleLabel.text = item.title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.78
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        let illustration = GestureIllustrationView(diagram: item.diagram)
        illustration.translatesAutoresizingMaskIntoConstraints = false
        illustration.accessibilityIdentifier = "gestureDiagram-\(index)"
        let hintLabel = UILabel()
        hintLabel.text = item.hint
        hintLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hintLabel.textColor = UIColor.white.withAlphaComponent(0.58)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 1
        hintLabel.adjustsFontSizeToFitWidth = true
        hintLabel.minimumScaleFactor = 0.72
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        let gestureLabel = UILabel()
        gestureLabel.text = item.gesture
        gestureLabel.font = .systemFont(ofSize: 12, weight: .regular)
        gestureLabel.textColor = UIColor.white.withAlphaComponent(0.70)
        gestureLabel.textAlignment = .center
        gestureLabel.numberOfLines = 2
        gestureLabel.adjustsFontSizeToFitWidth = true
        gestureLabel.minimumScaleFactor = 0.75
        gestureLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(accent)
        card.addSubview(titleLabel)
        card.addSubview(illustration)
        card.addSubview(hintLabel)
        card.addSubview(gestureLabel)
        NSLayoutConstraint.activate([
            accent.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            accent.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            accent.widthAnchor.constraint(equalToConstant: 3),
            accent.heightAnchor.constraint(equalToConstant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: accent.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: accent.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -10),
            illustration.topAnchor.constraint(equalTo: accent.bottomAnchor, constant: 6),
            illustration.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            illustration.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            illustration.heightAnchor.constraint(equalToConstant: 64),
            hintLabel.topAnchor.constraint(equalTo: illustration.bottomAnchor, constant: 2),
            hintLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            hintLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            gestureLabel.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 2),
            gestureLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            gestureLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            gestureLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -10)
        ])
        return card
    }
}
