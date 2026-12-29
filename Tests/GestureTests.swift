import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class GestureTests: XCTestCase {
    private func findView<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == id { return match }
        for child in view.subviews {
            if let found = findView(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func labels(in view: UIView) -> [String] {
        var result: [String] = []
        if let label = view as? UILabel, let text = label.text { result.append(text) }
        for child in view.subviews { result.append(contentsOf: labels(in: child)) }
        return result
    }

    private func rgba(_ color: UIColor?) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        guard let color else { return (0, 0, 0, 0) }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    private func sameColor(_ lhs: UIColor?, _ rhs: UIColor?) -> Bool {
        let a = rgba(lhs), b = rgba(rhs)
        return abs(a.r - b.r) < 0.01 && abs(a.g - b.g) < 0.01 &&
            abs(a.b - b.b) < 0.01 && abs(a.a - b.a) < 0.01
    }

    func testWheelTrackerAxisRemainderSpeedClampAndReset() {
        var tracker = DesktopWheelTracker()
        tracker.begin()
        let dead = tracker.consume(delta: CGPoint(x: 2, y: 1))
        XCTAssertEqual(dead.x, 0)
        XCTAssertEqual(dead.y, 0)
        tracker.end()

        tracker.begin()
        let first = tracker.consume(delta: CGPoint(x: 36, y: 8), speed: 1)
        XCTAssertEqual(first.x, 1)
        XCTAssertEqual(first.y, 0)
        let lockedAxis = tracker.consume(delta: CGPoint(x: 0, y: 100), speed: 1)
        XCTAssertEqual(lockedAxis.x, 0)
        XCTAssertEqual(lockedAxis.y, 0)
        let remainder = tracker.consume(delta: CGPoint(x: 12, y: 0), speed: 1)
        XCTAssertEqual(remainder.x, 1)
        XCTAssertEqual(remainder.y, 0)
        tracker.end()

        tracker.begin()
        let clamped = tracker.consume(delta: CGPoint(x: 0, y: 480), speed: 0.5)
        XCTAssertEqual(clamped.x, 0)
        XCTAssertEqual(clamped.y, 8)
        tracker.end()

        tracker.begin()
        _ = tracker.consume(delta: CGPoint(x: 20, y: 0))
        tracker.end()
        tracker.begin()
        let reset = tracker.consume(delta: CGPoint(x: 20, y: 0))
        XCTAssertEqual(reset.x, 0)
        tracker.end()

        tracker.begin()
        var slowY = 0
        for _ in 0..<12 {
            let step = tracker.consume(delta: CGPoint(x: 0, y: 2))
            XCTAssertEqual(step.x, 0)
            slowY += step.y
        }
        XCTAssertEqual(slowY, 1)
        tracker.end()
        tracker.begin()
        var afterReset = 0
        for _ in 0..<11 {
            afterReset += tracker.consume(delta: CGPoint(x: 0, y: 2)).y
        }
        XCTAssertEqual(afterReset, 0)
        let twelfth = tracker.consume(delta: CGPoint(x: 0, y: 2))
        XCTAssertEqual(twelfth.y, 1)
        tracker.end()
    }

    func testLockedZoomAccumulatorAndSwipeThresholds() {
        var zoom = LockedZoomAccumulator()
        zoom.begin()
        XCTAssertEqual(zoom.consume(scale: 2, speed: 1), 4)
        XCTAssertEqual(zoom.consume(scale: 0.5, speed: 1), -4)
        zoom.end()

        XCTAssertEqual(LockedGestureRules.longPressDelay, 0.38, accuracy: 0.0001)
        XCTAssertEqual(LockedGestureRules.scrollSlop, 5)
        XCTAssertEqual(LockedGestureRules.dragSlop, 8)
        XCTAssertEqual(LockedGestureRules.swipeMinDistance, 60)
        XCTAssertNil(LockedGestureRules.threeFingerSwipe(delta: CGPoint(x: 0, y: -90),
                                                         fingers: 3, maxFingers: 4))
        XCTAssertEqual(LockedGestureRules.threeFingerSwipe(delta: CGPoint(x: 0, y: -90),
                                                           fingers: 3, maxFingers: 3), .up)
        XCTAssertEqual(LockedGestureRules.threeFingerSwipe(delta: CGPoint(x: 0, y: 90),
                                                           fingers: 3, maxFingers: 3), .down)
        XCTAssertNil(LockedGestureRules.threeFingerSwipe(delta: CGPoint(x: 70, y: -90),
                                                         fingers: 3, maxFingers: 3))
        XCTAssertNil(LockedGestureRules.threeFingerSwipe(delta: CGPoint(x: 0, y: -30),
                                                         fingers: 3, maxFingers: 3))
        XCTAssertNil(LockedGestureRules.fourFingerSwipe(delta: CGPoint(x: -90, y: 0),
                                                        fingers: 4, maxFingers: 3))
        XCTAssertEqual(LockedGestureRules.fourFingerSwipe(delta: CGPoint(x: -90, y: 0),
                                                          fingers: 4, maxFingers: 4), .left)
        XCTAssertEqual(LockedGestureRules.fourFingerSwipe(delta: CGPoint(x: 90, y: 0),
                                                          fingers: 4, maxFingers: 4), .right)
        XCTAssertNil(LockedGestureRules.fourFingerSwipe(delta: CGPoint(x: 90, y: 80),
                                                        fingers: 4, maxFingers: 4))
    }

    func testLockedSurfaceHonorsAllowedRegionAndCallbacks() {
        let surface = LockedTouchSurface(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        surface.isPointAllowed = { $0.x < 100 }
        var taps: [CGPoint] = []
        var rights: [CGPoint] = []
        var dragEvents: [String] = []
        var scrollEvents: [String] = []
        var zooms: [CGFloat] = []
        var three: [LockedThreeFingerSwipe] = []
        var four: [LockedFourFingerSwipe] = []
        surface.onTap = { taps.append($0) }
        surface.onRightTap = { rights.append($0) }
        surface.onDragBegan = { _ in dragEvents.append("begin") }
        surface.onDragMoved = { _ in dragEvents.append("move") }
        surface.onDragEnded = { dragEvents.append("end") }
        surface.onScrollBegan = { _ in scrollEvents.append("begin") }
        surface.onScrollDelta = { _ in scrollEvents.append("delta") }
        surface.onScrollEnded = { scrollEvents.append("end") }
        surface.onZoomBegan = { _ in zooms.append(1) }
        surface.onZoomChanged = { scale, _ in zooms.append(scale) }
        surface.onZoomEnded = { zooms.append(0) }
        surface.onThreeSwipe = { three.append($0) }
        surface.onFourSwipe = { four.append($0) }

        surface.simulateTap(at: CGPoint(x: 150, y: 150))
        XCTAssertTrue(taps.isEmpty)
        surface.simulateTap(at: CGPoint(x: 20, y: 20))
        surface.simulateRightTap(at: CGPoint(x: 30, y: 30))
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(rights.count, 1)
        surface.simulateDragBegan(at: CGPoint(x: 20, y: 20))
        surface.simulateDragMoved(to: CGPoint(x: 40, y: 40))
        surface.simulateDragEnded()
        XCTAssertEqual(dragEvents, ["begin", "move", "end"])
        surface.simulateScrollBegan(at: CGPoint(x: 20, y: 20))
        surface.simulateScrollDelta(CGPoint(x: 0, y: 24))
        surface.simulateScrollEnded()
        XCTAssertEqual(scrollEvents, ["begin", "delta", "end"])
        surface.simulateZoomBegan(at: CGPoint(x: 20, y: 20))
        surface.simulateZoomChanged(scale: 1.5, at: CGPoint(x: 20, y: 20))
        surface.simulateZoomEnded()
        XCTAssertEqual(zooms.count, 3)
        XCTAssertEqual(zooms[1], 1.5)
        surface.simulateThreeSwipe(.up)
        surface.simulateFourSwipe(.left)
        XCTAssertEqual(three, [.up])
        XCTAssertEqual(four, [.left])
    }

    func testGestureHandAtlasCoordinatesAndThemeOptions() {
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 0), [CGPoint(x: 252, y: 65)])
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 1).count, 2)
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 2).count, 3)
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 3).count, 4)
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 4), [CGPoint(x: 100, y: 230), CGPoint(x: 272, y: 66)])
        XCTAssertEqual(GestureHandAtlas.fingertips(for: 5), [CGPoint(x: 132, y: 76)])
        XCTAssertNotNil(GestureHandAtlas.croppedImage(index: 0))
        let illustration = GestureIllustrationView.imageRect(in: CGSize(width: 94, height: 94))
        XCTAssertEqual(illustration.width, 84, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(illustration.minY, GestureIllustrationView.drawingInset)
        for cell in 0..<6 {
            for point in GestureHandAtlas.fingertips(for: cell) {
                let mapped = CGPoint(x: illustration.minX + point.x / GestureHandAtlas.cellSize * illustration.width,
                                     y: illustration.minY + point.y / GestureHandAtlas.cellSize * illustration.height)
                XCTAssertGreaterThanOrEqual(mapped.x - 13.5 - 1.4, 0, "cell \(cell) left")
                XCTAssertGreaterThanOrEqual(mapped.y - 13.5 - 1.4, 0, "cell \(cell) top")
                XCTAssertLessThanOrEqual(mapped.x + 13.5 + 1.4, 94, "cell \(cell) right")
                XCTAssertLessThanOrEqual(mapped.y + 13.5 + 1.4, 94, "cell \(cell) bottom")
            }
        }
        XCTAssertEqual(AppTheme(segmentIndex: 0), .system)
        XCTAssertEqual(AppTheme(segmentIndex: 1), .light)
        XCTAssertEqual(AppTheme(segmentIndex: 2), .dark)
        XCTAssertEqual(AppTheme(segmentIndex: 0).interfaceStyle, .unspecified)
        let light = ThemePalette.background.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = ThemePalette.background.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var dr: CGFloat = 0, dg: CGFloat = 0, db: CGFloat = 0, da: CGFloat = 0
        XCTAssertTrue(light.getRed(&lr, green: &lg, blue: &lb, alpha: &la))
        XCTAssertTrue(dark.getRed(&dr, green: &dg, blue: &db, alpha: &da))
        XCTAssertGreaterThan(lr, dr)
        XCTAssertGreaterThan(lb, db)
    }

    func testFloatingButtonUsesTranslucentWhiteByDayAndInkAtNight() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let base = UIColor(rgb: style == .light ? 0xFFFFFF : 0x1A202B)
            let idle = ThemePalette.floatingButton.resolvedColor(with: traits)
            let pressed = ThemePalette.floatingButtonPressed.resolvedColor(with: traits)
            XCTAssertEqual(idle, base.withAlphaComponent(0.62))
            XCTAssertEqual(pressed, base.withAlphaComponent(0.84))
            XCTAssertEqual(ThemePalette.text.resolvedColor(with: traits).cgColor.alpha, 1)
        }
    }

    func testGestureHelpModesAssetCardsAndTabs() throws {
        let normal = LockedGestureGuideController(mode: .normal)
        normal.loadViewIfNeeded()
        XCTAssertTrue(labels(in: normal.view).contains("手势帮助"))
        XCTAssertNotNil(findView(UIButton.self, id: "lockedGuideClose", in: normal.view))
        let normalMode = try XCTUnwrap(findView(UISegmentedControl.self, id: "gestureHelpMode", in: normal.view))
        XCTAssertEqual(normalMode.numberOfSegments, 3)
        XCTAssertEqual(normalMode.selectedSegmentIndex, 0)
        for index in 0..<8 {
            let card = findView(UIView.self, id: "gestureGuideCard\(index)", in: normal.view)
            XCTAssertNotNil(card, "missing normal card \(index)")
            XCTAssertTrue(card?.isAccessibilityElement == true)
            XCTAssertFalse((card?.accessibilityHint ?? "").isEmpty)
            XCTAssertNotNil(findView(GestureIllustrationView.self, id: "gestureDiagram-\(index)", in: normal.view))
        }
        XCTAssertTrue(labels(in: normal.view).contains { $0.contains("三指拖动") })
        XCTAssertTrue(labels(in: normal.view).contains("单指长按或双指轻点"))
        normalMode.selectedSegmentIndex = 2
        normalMode.sendActions(for: .valueChanged)
        let diagram = try XCTUnwrap(findView(MouseGuideView.self, id: "mouseGuide", in: normal.view))
        let preview = try XCTUnwrap(findView(Trackpad.self, id: "trackpad", in: diagram))
        XCTAssertTrue(preview.expanded)
        XCTAssertFalse(preview.isUserInteractionEnabled)
        XCTAssertTrue(labels(in: diagram).contains("变速滚轮"))

        let guide = LockedGestureGuideController(mode: .locked)
        guide.loadViewIfNeeded()
        XCTAssertTrue(labels(in: guide.view).contains("手势帮助"))
        XCTAssertNotNil(findView(UIButton.self, id: "lockedGuideClose", in: guide.view))
        let mode = try XCTUnwrap(findView(UISegmentedControl.self, id: "gestureHelpMode", in: guide.view))
        XCTAssertEqual(mode.numberOfSegments, 3)
        XCTAssertEqual(mode.selectedSegmentIndex, 1)
        for index in 0..<8 {
            let card = findView(UIView.self, id: "lockedGuideCard\(index)", in: guide.view)
            XCTAssertNotNil(card, "missing locked card \(index)")
            XCTAssertTrue(card?.isAccessibilityElement == true)
            XCTAssertFalse((card?.accessibilityLabel ?? "").isEmpty)
        }
        let expected = ["鼠标左键", "鼠标右键", "应用内容滚动", "缩放应用内容",
                        "多选与拖动", "展开所有应用", "显示桌面", "切换虚拟桌面"]
        for (index, title) in expected.enumerated() {
            let label = findView(UIView.self, id: "lockedGuideCard\(index)", in: guide.view)?
                .accessibilityLabel ?? ""
            XCTAssertTrue(label.hasPrefix(title), "card \(index): \(label)")
        }
        mode.selectedSegmentIndex = 0
        mode.sendActions(for: .valueChanged)
        XCTAssertNotNil(findView(UIView.self, id: "gestureGuideCard0", in: guide.view))
        XCTAssertNotNil(findView(GestureIllustrationView.self, id: "gestureDiagram-0", in: guide.view))
    }

    func testSystemKeyboardTranslatesCommittedTextWithoutPartialUnicode() {
        XCTAssertEqual(KeyboardInput.committedText("aB +!\n"), [
            ["KeyA"], ["ShiftLeft","KeyB"], ["Space"], ["ShiftLeft","Equal"],
            ["ShiftLeft","Digit1"], ["Enter"]
        ])
        for value in 32...126 {
            let ch = String(UnicodeScalar(value)!)
            XCTAssertEqual(KeyboardInput.committedText(ch)?.count, 1, ch)
        }
        XCTAssertNil(KeyboardInput.committedText("a中b"))
        XCTAssertNil(KeyboardInput.committedText("🙌"))
        XCTAssertEqual(KeyboardInput.chord("Ctrl+Alt+Del"), ["ControlLeft","AltLeft","Delete"])
        XCTAssertEqual(KeyboardInput.chord("+"), ["NumpadAdd"])
        XCTAssertEqual(KeyboardInput.chord("确认"), ["NumpadEnter"])
        XCTAssertEqual(KeyboardInput.chord("/"), ["Slash"])
        XCTAssertEqual(KeyboardInput.chord("÷"), ["NumpadDivide"])
    }

    func testCompactKeyboardUsesLowerEdgeAndKeepsPageControlsClear() throws {
        let keys = Keys(compact: true)
        let pager = try XCTUnwrap(findView(UIScrollView.self, id: "pcKeyPager", in: keys.view))
        let pageButton = try XCTUnwrap(findView(UIButton.self, id: "keyboardPage-0", in: keys.view))
        func button(_ name: String) throws -> UIButton {
            try XCTUnwrap(findView(UIButton.self, id: "compactKey-" + name, in: pager))
        }
        let tab = try button("Tab"), space = try button("空格"), enter = try button("回车")
        for size in [CGSize(width: 440, height: 956), CGSize(width: 568, height: 320),
                     CGSize(width: 320, height: 568), CGSize(width: 768, height: 1024)] {
            keys.view.frame = CGRect(x: 0, y: 0, width: size.width, height: Keys.compactPanelHeight(for: size))
            keys.view.layoutIfNeeded()
            let strip = pageButton.convert(pageButton.bounds, to: keys.view)
            let bottom = space.convert(space.bounds, to: keys.view)
            XCTAssertEqual(pager.frame.maxY, strip.minY, accuracy: 1)
            XCTAssertEqual(bottom.maxY, strip.minY, accuracy: 1)
            XCTAssertEqual(strip.maxY, keys.view.bounds.maxY, accuracy: 0.5)
            XCTAssertEqual(keys.view.bounds.maxY - bottom.maxY, 16, accuracy: 0.5)
            let mark = try XCTUnwrap(pageButton.subviews.first { $0.bounds.size == CGSize(width: 30, height: 4) })
            XCTAssertEqual(keys.view.bounds.maxY - mark.convert(mark.bounds, to: keys.view).maxY, 3, accuracy: 0.5)
            XCTAssertGreaterThan(tab.bounds.width, 40)
            XCTAssertEqual(space.bounds.width, tab.bounds.width * 2.5, accuracy: 2)
            XCTAssertEqual(enter.bounds.width, tab.bounds.width * 1.5, accuracy: 2)
            XCTAssertGreaterThanOrEqual(space.bounds.height, 16)
        }
        var sent: [[String]] = []
        keys.send = { sent.append($0) }
        for (digit, shifted) in KeyboardInput.digits {
            let number = try button(String(digit))
            XCTAssertEqual(number.accessibilityHint, "长按输入 " + String(shifted))
            try button("Shift").sendActions(for: .touchUpInside)
            number.sendActions(for: .touchUpInside)
            XCTAssertEqual(sent.last, ["ShiftLeft", "Digit" + String(digit)])
        }
        space.sendActions(for: .touchUpInside)
        enter.sendActions(for: .touchUpInside)
        XCTAssertEqual(Array(sent.suffix(2)), [["Space"], ["Enter"]])
    }

    func testKeyboardPagingPreservesChordsAndDoesNotSendCancelledPresses() throws {
        let keys = Keys(compact: true)
        var sent: [[String]] = []
        keys.send = { sent.append($0) }
        keys.view.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
        keys.view.layoutIfNeeded()
        let pager = try XCTUnwrap(findView(UIScrollView.self, id: "pcKeyPager", in: keys.view))
        XCTAssertTrue(pager.isPagingEnabled)
        XCTAssertEqual(pager.contentSize.width, pager.bounds.width * 2, accuracy: 1)
        let ctrl = try XCTUnwrap(findView(UIButton.self, id: "compactKey-Ctrl", in: pager))
        ctrl.sendActions(for: .touchUpInside)
        let q = try XCTUnwrap(findView(UIButton.self, id: "compactKey-q", in: pager))
        q.sendActions(for: .touchDown)
        q.sendActions(for: .touchCancel)
        pager.contentOffset = CGPoint(x: pager.bounds.width, y: 0)
        XCTAssertTrue(sent.isEmpty)
        let f = try XCTUnwrap(findView(UIButton.self, id: "compactKey-F12", in: pager))
        f.sendActions(for: .touchUpInside)
        f.sendActions(for: .touchUpInside)
        XCTAssertEqual(sent, [["ControlLeft","F12"], ["F12"]])
        keys.view.frame = CGRect(x: 0, y: 0, width: 800, height: 214)
        keys.view.layoutIfNeeded()
        XCTAssertEqual(pager.contentOffset.x, pager.bounds.width, accuracy: 1)
    }

    func testKeyboardPressFeedbackSendsOnlyOnTouchUpInsideAndKeepsModifiers() throws {
        let keys = Keys(compact: true)
        var sent: [[String]] = []
        keys.send = { sent.append($0) }
        keys.loadViewIfNeeded()
        keys.view.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
        keys.view.layoutIfNeeded()

        let q = try XCTUnwrap(findView(KeyboardPressButton.self, id: "compactKey-q", in: keys.view))
        let base = q.backgroundColor
        let brightBlue = UIColor(red: 0.16, green: 0.48, blue: 1.0, alpha: 1)
        let baseTransform = q.transform
        q.simulatePressDown()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(sameColor(q.backgroundColor, brightBlue))
        if UIAccessibility.isReduceMotionEnabled {
            XCTAssertEqual(q.transform.a, 1, accuracy: 0.001)
        } else {
            XCTAssertLessThan(q.transform.a, 1)
        }
        q.simulatePressMove(inside: false)
        XCTAssertTrue(sameColor(q.backgroundColor, base))
        XCTAssertEqual(q.transform.a, 1, accuracy: 0.001)
        q.simulatePressMove(inside: true)
        XCTAssertTrue(sameColor(q.backgroundColor, brightBlue))
        q.simulatePressEnd()
        XCTAssertTrue(sameColor(q.backgroundColor, base))
        XCTAssertEqual(q.transform.a, baseTransform.a, accuracy: 0.001)
        q.sendActions(for: .touchUpInside)
        XCTAssertEqual(sent, [["KeyQ"]])

        let ctrl = try XCTUnwrap(findView(KeyboardPressButton.self, id: "compactKey-Ctrl", in: keys.view))
        ctrl.sendActions(for: .touchUpInside)
        let selectedCtrl = try XCTUnwrap(findView(KeyboardPressButton.self, id: "compactKey-Ctrl", in: keys.view))
        XCTAssertFalse(sameColor(selectedCtrl.backgroundColor, UIColor(white: 0.20, alpha: 1)))
        let nextQ = try XCTUnwrap(findView(KeyboardPressButton.self, id: "compactKey-q", in: keys.view))
        nextQ.sendActions(for: .touchUpInside)
        XCTAssertEqual(sent.last, ["ControlLeft", "KeyQ"])
    }
}
