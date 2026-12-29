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
    var onHoldReady: (() -> Void)?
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
            self.onHoldReady?()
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

    var touchProtection = true
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isHidden, isUserInteractionEnabled else { return }
        if touchProtection && touches.contains(where: { TouchProtection.reject($0, in: self) }) {
            cancelAll()
            return
        }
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
        for touch in touches where activeTouches[ObjectIdentifier(touch)] != nil {
            if touchProtection && TouchProtection.reject(touch, in: self) { cancelAll(); return }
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
    case normal, locked, mouse
}

enum GestureMotif: Equatable {
    case tap, doubleTap, hold, drag, move, scroll, pinch, pan, up, down, horizontal
}

struct GestureDiagram: Equatable {
    let cell: Int
    let fingers: [Int]
    let motif: GestureMotif
}

enum GestureHandAtlas {
    static let cellSize: CGFloat = 512
    static let fingerPoints: [[CGPoint]] = [
        [CGPoint(x: 252, y: 65)],
        [CGPoint(x: 221, y: 73), CGPoint(x: 278, y: 71)],
        [CGPoint(x: 191, y: 76), CGPoint(x: 250, y: 61), CGPoint(x: 296, y: 80)],
        [CGPoint(x: 205, y: 84), CGPoint(x: 258, y: 64), CGPoint(x: 305, y: 85), CGPoint(x: 347, y: 132)],
        [CGPoint(x: 100, y: 230), CGPoint(x: 272, y: 66)],
        [CGPoint(x: 132, y: 76)]
    ]
    private static var cache: [Int: UIImage] = [:]

    static func croppedImage(index: Int) -> UIImage? {
        guard (0..<6).contains(index) else { return nil }
        if let cached = cache[index] { return cached }
        let bundles = [Bundle.main, Bundle(for: GestureIllustrationView.self)]
        var url: URL?
        for bundle in bundles {
            if let found = bundle.url(forResource: "GestureHands", withExtension: "png") {
                url = found
                break
            }
        }
        let sourceImage = url.flatMap { UIImage(contentsOfFile: $0.path) } ?? UIImage(named: "GestureHands")
        guard let image = sourceImage, let cg = image.cgImage else { return nil }
        let col = index % 3
        let row = index / 3
        let rect = CGRect(x: CGFloat(col) * cellSize, y: CGFloat(row) * cellSize,
                          width: cellSize, height: cellSize)
        guard let cropped = cg.cropping(to: rect) else { return nil }
        let result = UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
        cache[index] = result
        return result
    }

    static func fingertips(for cell: Int) -> [CGPoint] {
        guard fingerPoints.indices.contains(cell) else { return [] }
        return fingerPoints[cell]
    }
}

final class GestureIllustrationView: UIView {
    static let drawingInset: CGFloat = 5
    let diagram: GestureDiagram

    static func imageRect(in bounds: CGSize) -> CGRect {
        let side = min(94, min(bounds.width, bounds.height)) - drawingInset * 2
        guard side > 8 else { return .zero }
        return CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2,
                      width: side, height: side)
    }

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
        let imageRect = Self.imageRect(in: bounds.size)
        guard imageRect.width > 8 else { return }
        if let hand = GestureHandAtlas.croppedImage(index: diagram.cell) {
            hand.draw(in: imageRect)
        }
        let blue = UIColor(red: 0.16, green: 0.36, blue: 0.98, alpha: 1)
        let softBlue = blue.withAlphaComponent(0.28)
        let points = GestureHandAtlas.fingertips(for: diagram.cell)
        let mapped: [CGPoint] = diagram.fingers.compactMap { index in
            guard points.indices.contains(index) else { return nil }
            let p = points[index]
            return CGPoint(x: imageRect.minX + p.x / GestureHandAtlas.cellSize * imageRect.width,
                           y: imageRect.minY + p.y / GestureHandAtlas.cellSize * imageRect.height)
        }
        for point in mapped {
            softBlue.setFill()
            UIBezierPath(ovalIn: CGRect(x: point.x - 11, y: point.y - 11, width: 22, height: 22)).fill()
            blue.withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: CGRect(x: point.x - 6.5, y: point.y - 6.5, width: 13, height: 13)).fill()
            blue.setFill()
            UIBezierPath(ovalIn: CGRect(x: point.x - 3.6, y: point.y - 3.6, width: 7.2, height: 7.2)).fill()
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: point.x - 1.4, y: point.y - 1.4, width: 2.8, height: 2.8)).fill()
        }

        func strokeArrow(from start: CGPoint, to end: CGPoint, width: CGFloat = 2.2, head: CGFloat = 5.5) {
            blue.setStroke()
            let path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: end)
            path.lineWidth = width
            path.stroke()
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 0.01 else { return }
            let ux = dx / length, uy = dy / length
            let back = head * 0.86, half = head * 0.5
            let cap = UIBezierPath()
            cap.move(to: CGPoint(x: end.x - ux * back - uy * half, y: end.y - uy * back + ux * half))
            cap.addLine(to: end)
            cap.addLine(to: CGPoint(x: end.x - ux * back + uy * half, y: end.y - uy * back - ux * half))
            cap.lineWidth = width
            cap.stroke()
        }
        func doubleArrow(_ a: CGPoint, _ b: CGPoint, width: CGFloat = 2.0) {
            strokeArrow(from: a, to: b, width: width)
            strokeArrow(from: b, to: a, width: width)
        }
        func ring(_ center: CGPoint, _ radius: CGFloat, _ width: CGFloat) {
            let edge = width / 2 + 1
            let maxRadius = min(center.x - edge, bounds.width - center.x - edge,
                                center.y - edge, bounds.height - center.y - edge)
            let r = min(radius, maxRadius)
            guard r > 1 else { return }
            blue.setStroke()
            let path = UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r,
                                                   width: r * 2, height: r * 2))
            path.lineWidth = width
            path.stroke()
        }
        let r = imageRect
        switch diagram.motif {
        case .tap:
            if let p = mapped.first { ring(p, 12, 2.2) }
        case .doubleTap:
            if let p = mapped.first {
                ring(p, 12, 2.0)
                ring(CGPoint(x: p.x + 11, y: p.y + 8), 5.5, 1.8)
            }
        case .hold:
            if let p = mapped.first {
                ring(p, 13.5, 2.8)
                ring(p, 9, 1.4)
            }
        case .drag:
            if let p = mapped.first { ring(p, 11, 2.2) }
            strokeArrow(from: CGPoint(x: r.midX - 8, y: r.maxY - 8),
                        to: CGPoint(x: r.maxX - 4, y: r.maxY - 8), width: 2.4)
        case .move:
            doubleArrow(CGPoint(x: r.maxX - 22, y: r.minY + 11), CGPoint(x: r.maxX - 4, y: r.minY + 11), width: 2.0)
            doubleArrow(CGPoint(x: r.maxX - 13, y: r.minY + 2), CGPoint(x: r.maxX - 13, y: r.minY + 20), width: 2.0)
        case .scroll:
            doubleArrow(CGPoint(x: r.maxX - 11, y: r.minY + 16), CGPoint(x: r.maxX - 11, y: r.maxY - 16), width: 2.2)
            strokeArrow(from: CGPoint(x: r.minX + 5, y: r.maxY - 7), to: CGPoint(x: r.minX + 23, y: r.maxY - 7), width: 1.9)
        case .pinch:
            strokeArrow(from: CGPoint(x: r.minX + 4, y: r.midY), to: CGPoint(x: r.minX + 24, y: r.midY), width: 2.2)
            strokeArrow(from: CGPoint(x: r.maxX - 4, y: r.midY), to: CGPoint(x: r.maxX - 24, y: r.midY), width: 2.2)
        case .pan:
            doubleArrow(CGPoint(x: r.midX - 20, y: r.maxY - 6), CGPoint(x: r.midX + 20, y: r.maxY - 6), width: 2.0)
            doubleArrow(CGPoint(x: r.maxX - 9, y: r.minY + 12), CGPoint(x: r.maxX - 9, y: r.minY + 42), width: 2.0)
            strokeArrow(from: CGPoint(x: r.minX + 7, y: r.midY + 6), to: CGPoint(x: r.minX + 7, y: r.midY - 16), width: 1.8)
        case .up:
            strokeArrow(from: CGPoint(x: r.maxX - 10, y: r.maxY - 12), to: CGPoint(x: r.maxX - 10, y: r.minY + 6),
                        width: 2.8, head: 7)
        case .down:
            strokeArrow(from: CGPoint(x: r.maxX - 10, y: r.minY + 12), to: CGPoint(x: r.maxX - 10, y: r.maxY - 6),
                        width: 2.8, head: 7)
        case .horizontal:
            doubleArrow(CGPoint(x: r.minX + 5, y: r.maxY - 8), CGPoint(x: r.maxX - 5, y: r.maxY - 8), width: 2.4)
        }
    }
}

final class LockedGestureGuideController: UIViewController {
    struct Card {
        let title: String
        let gesture: String
        let hint: String
        let diagram: GestureDiagram
    }
    private let modeControl = UISegmentedControl(items: ["常规操作", "锁定显示", "虚拟鼠标"])
    private let noteLabel = UILabel()
    private let gridStack = UIStackView()
    private let scroll = UIScrollView()
    private var currentMode: GestureHelpMode

    private let normalCards: [Card] = [
        Card(title: "鼠标左键", gesture: "单指轻点", hint: "轻点", diagram: GestureDiagram(cell: 0, fingers: [0], motif: .tap)),
        Card(title: "鼠标双击", gesture: "快速轻点两次", hint: "两次左击", diagram: GestureDiagram(cell: 0, fingers: [0], motif: .doubleTap)),
        Card(title: "鼠标右键", gesture: "单指长按或双指轻点", hint: "长按后原地松开", diagram: GestureDiagram(cell: 1, fingers: [0, 1], motif: .tap)),
        Card(title: "框选或拖动", gesture: "单指短按后移动", hint: "停约 0.16 秒再拖动", diagram: GestureDiagram(cell: 5, fingers: [0], motif: .drag)),
        Card(title: "指针移动", gesture: "单指滑动", hint: "移动指针", diagram: GestureDiagram(cell: 5, fingers: [0], motif: .move)),
        Card(title: "滚轮滚动", gesture: "双指平行滑动", hint: "上下 / 左右", diagram: GestureDiagram(cell: 1, fingers: [0, 1], motif: .scroll)),
        Card(title: "缩放视图", gesture: "双指捏合或张开", hint: "仅本地视图", diagram: GestureDiagram(cell: 4, fingers: [0, 1], motif: .pinch)),
        Card(title: "平移视图", gesture: "三指拖动", hint: "仅本地视图", diagram: GestureDiagram(cell: 2, fingers: [0, 1, 2], motif: .pan))
    ]
    private let lockedCards: [Card] = [
        Card(title: "鼠标左键", gesture: "单指点击", hint: "轻点", diagram: GestureDiagram(cell: 0, fingers: [0], motif: .tap)),
        Card(title: "鼠标右键", gesture: "单指长按", hint: "长按后抬起", diagram: GestureDiagram(cell: 0, fingers: [0], motif: .hold)),
        Card(title: "应用内容滚动", gesture: "单指滑动或双指滑动", hint: "上下 / 左右", diagram: GestureDiagram(cell: 1, fingers: [0, 1], motif: .scroll)),
        Card(title: "缩放应用内容", gesture: "双指捏合或张开", hint: "Ctrl + 滚轮", diagram: GestureDiagram(cell: 4, fingers: [0, 1], motif: .pinch)),
        Card(title: "多选与拖动", gesture: "单指按住移动", hint: "按住拖动", diagram: GestureDiagram(cell: 5, fingers: [0], motif: .drag)),
        Card(title: "展开所有应用", gesture: "三指上推", hint: "Win + Tab", diagram: GestureDiagram(cell: 2, fingers: [0, 1, 2], motif: .up)),
        Card(title: "显示桌面", gesture: "三指下推", hint: "Win + D", diagram: GestureDiagram(cell: 2, fingers: [0, 1, 2], motif: .down)),
        Card(title: "切换虚拟桌面", gesture: "四指左右滑动", hint: "四指左 / 右", diagram: GestureDiagram(cell: 3, fingers: [0, 1, 2, 3], motif: .horizontal))
    ]

    init(mode: GestureHelpMode = .normal) {
        self.currentMode = mode
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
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
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = ThemePalette.text
        title.textAlignment = .center
        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)), for: .normal)
        close.tintColor = ThemePalette.secondaryText
        close.backgroundColor = ThemePalette.field
        close.layer.cornerRadius = 18
        close.widthAnchor.constraint(equalToConstant: 36).isActive = true
        close.heightAnchor.constraint(equalToConstant: 36).isActive = true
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
        modeControl.selectedSegmentIndex = currentMode == .mouse ? 2 : (currentMode == .locked ? 1 : 0)
        modeControl.accessibilityIdentifier = "gestureHelpMode"
        modeControl.accessibilityLabel = "手势模式"
        modeControl.selectedSegmentTintColor = ThemePalette.accent
        modeControl.backgroundColor = ThemePalette.field
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .medium),
                                            .foregroundColor: ThemePalette.text], for: .normal)
        modeControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                                            .foregroundColor: UIColor.white], for: .selected)
        modeControl.addAction(UIAction { [weak self] _ in self?.modeChanged() }, for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        noteLabel.font = .systemFont(ofSize: 12, weight: .regular)
        noteLabel.textColor = ThemePalette.secondaryText
        noteLabel.numberOfLines = 0
        noteLabel.textAlignment = .center
        stack.addArrangedSubview(noteLabel)
        gridStack.axis = .vertical
        gridStack.spacing = 10
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(gridStack)
        rebuildCards()
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded, let previousTraitCollection,
              previousTraitCollection.userInterfaceStyle != traitCollection.userInterfaceStyle else { return }
        themeChanged(Notification(name: .appThemeChanged))
    }
    @objc private func themeChanged(_ notification: Notification) {
        guard isViewLoaded else { return }
        view.backgroundColor = ThemePalette.background
        modeControl.selectedSegmentTintColor = ThemePalette.accent
        modeControl.backgroundColor = ThemePalette.field
        modeControl.setTitleTextAttributes([.foregroundColor: ThemePalette.text], for: .normal)
        modeControl.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        noteLabel.textColor = ThemePalette.secondaryText
        rebuildCards()
    }

    private func modeChanged() {
        switch modeControl.selectedSegmentIndex {
        case 1: currentMode = .locked
        case 2: currentMode = .mouse
        default: currentMode = .normal
        }
        rebuildCards()
        scroll.setContentOffset(.zero, animated: false)
    }

    private func rebuildCards() {
        guard isViewLoaded else { return }
        gridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if currentMode == .mouse {
            noteLabel.text = "点鼠标图标打开紧凑控制器，点箭头展开 L/R 和滚轮，点 × 收回侧边。锁和鼠标图标可分别拖动，松手后回到右侧。"
            gridStack.addArrangedSubview(MouseGuideView(leftHanded: UserDefaults.standard.bool(forKey: "trackpadLeftHanded")))
            return
        }
        let locked = currentMode == .locked
        noteLabel.text = locked
            ? "仅在「锁定显示」模式生效，默认关闭；本地缩放与平移会冻结。\nWindows 映射取决于系统与应用支持，建议横屏使用。"
            : "常规模式：捏合与三指拖动只改变本地视图，不会发送 Windows 组合键。\n可在悬浮菜单开启「锁定显示模式」，随后查看锁定手势。"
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
                    spacer.heightAnchor.constraint(equalToConstant: 170).isActive = true
                    row.addArrangedSubview(spacer)
                }
            }
            gridStack.addArrangedSubview(row)
        }
    }

    private func makeCard(_ item: Card, locked: Bool, index: Int) -> UIView {
        let card = UIView()
        card.backgroundColor = ThemePalette.card
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.7
        card.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(equalToConstant: 170).isActive = true
        card.isAccessibilityElement = true
        card.accessibilityIdentifier = locked ? "lockedGuideCard\(index)" : "gestureGuideCard\(index)"
        card.accessibilityLabel = "\(item.title)，\(item.gesture)"
        card.accessibilityHint = item.hint

        let titleLabel = UILabel()
        titleLabel.text = item.title
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = ThemePalette.text
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.78
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        let illustration = GestureIllustrationView(diagram: item.diagram)
        illustration.translatesAutoresizingMaskIntoConstraints = false
        illustration.accessibilityIdentifier = "gestureDiagram-\(index)"
        let caption = UILabel()
        caption.text = item.gesture
        caption.font = .systemFont(ofSize: 13, weight: .medium)
        caption.textColor = ThemePalette.secondaryText
        caption.textAlignment = .center
        caption.numberOfLines = 1
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.72
        caption.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleLabel)
        card.addSubview(illustration)
        card.addSubview(caption)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            illustration.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            illustration.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            illustration.widthAnchor.constraint(equalToConstant: 94),
            illustration.heightAnchor.constraint(equalToConstant: 94),
            illustration.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 6),
            illustration.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -6),
            caption.topAnchor.constraint(equalTo: illustration.bottomAnchor, constant: 6),
            caption.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            caption.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            caption.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -10)
        ])
        return card
    }
}
