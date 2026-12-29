import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class TrackpadTests: XCTestCase {
    private func makeTrackpad(size: CGSize = CGSize(width: 390, height: 844)) -> Trackpad {
        let trackpad = Trackpad(frame: CGRect(origin: .zero, size: size))
        trackpad.configure(visibleDesktop: CGRect(origin: .zero, size: size))
        return trackpad
    }

    private func find<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == id { return match }
        for child in view.subviews {
            if let found = find(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func renderTestImage(color: UIColor = .cyan) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in
            color.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testMotionGainIsTimestampBasedAcceleratedAndBounded() {
        let slow = TrackpadMotion.gain(pointsPerSecond: 40)
        let medium = TrackpadMotion.gain(pointsPerSecond: 500)
        let fast = TrackpadMotion.gain(pointsPerSecond: 5000)
        XCTAssertGreaterThan(medium, slow)
        XCTAssertGreaterThan(fast, medium)
        XCTAssertGreaterThanOrEqual(slow, TrackpadMotion.minGain)
        XCTAssertLessThanOrEqual(fast, TrackpadMotion.maxGain)
        XCTAssertEqual(TrackpadMotion.gain(pointsPerSecond: -500), medium, accuracy: 0.0001)
        XCTAssertEqual(TrackpadMotion.gain(pointsPerSecond: .infinity),
                       TrackpadMotion.gain(pointsPerSecond: 0), accuracy: 0.0001)
        XCTAssertLessThanOrEqual(TrackpadMotion.gain(pointsPerSecond: 500, sensitivity: 99), TrackpadMotion.maxGain)
        let slowMove = TrackpadMotion.accelerated(delta: CGPoint(x: 20, y: 0), dt: 0.2, sensitivity: 1)
        let fastMove = TrackpadMotion.accelerated(delta: CGPoint(x: 20, y: 0), dt: 1.0 / 120.0, sensitivity: 1)
        XCTAssertGreaterThan(fastMove.x, slowMove.x)
        XCTAssertEqual(slowMove.y, 0)
        XCTAssertEqual(TrackpadMotion.accelerated(delta: .zero, dt: 0.016).x, 0)
        XCTAssertTrue(TrackpadMotion.accelerated(delta: CGPoint(x: 10, y: 10), dt: 0).x.isFinite)
        XCTAssertEqual(Motion.clamp(CGPoint(x: -10, y: 800), size: CGSize(width: 200, height: 190),
                                    to: CGRect(x: 0, y: 0, width: 390, height: 800)), CGPoint(x: 0, y: 610))
    }

    func testScrollDeadzoneRateReverseAndAccumulation() {
        XCTAssertEqual(TrackpadScroll.rate(displacement: 0), 0)
        XCTAssertEqual(TrackpadScroll.rate(displacement: 8), 0)
        let small = TrackpadScroll.rate(displacement: 10)
        let large = TrackpadScroll.rate(displacement: 48)
        XCTAssertGreaterThan(small, 0)
        XCTAssertGreaterThan(large, small)
        XCTAssertLessThanOrEqual(TrackpadScroll.rate(displacement: 100000), TrackpadScroll.maxRate)
        XCTAssertEqual(TrackpadScroll.sign(displacement: -8), 0)
        XCTAssertEqual(TrackpadScroll.sign(displacement: 9), 1)
        XCTAssertEqual(TrackpadScroll.sign(displacement: -9), -1)
        XCTAssertGreaterThan(TrackpadScroll.signedRate(displacement: 24), 0)
        XCTAssertLessThan(TrackpadScroll.signedRate(displacement: -24), 0)
        XCTAssertGreaterThan(TrackpadScroll.rate(displacement: 24, speed: 2),
                             TrackpadScroll.rate(displacement: 24, speed: 1))
    }

    func testPointerCoupledControllerTargetsExpansionAndLeftHandedMirror() throws {
        let trackpad = makeTrackpad()
        var pointer = CGPoint(x: 200, y: 300)
        trackpad.pointerLocation = { pointer }
        trackpad.configure(visibleDesktop: trackpad.bounds)
        XCTAssertFalse(trackpad.expanded)
        XCTAssertEqual(trackpad.capsuleFrame.midX, pointer.x + 71, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.midY, pointer.y + 53, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.minX - pointer.x, 13, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.minY - pointer.y, 17, accuracy: 0.5)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.controllerFrame))
        XCTAssertEqual(trackpad.occupiedControlFrame, trackpad.controllerFrame)
        let movePad = try XCTUnwrap(find(ThumbMovePad.self, id: "trackpadMovePad", in: trackpad))
        let expandButton = try XCTUnwrap(find(UIButton.self, id: "trackpadControllerExpand", in: trackpad))
        XCTAssertGreaterThanOrEqual(movePad.bounds.width, 48)
        XCTAssertGreaterThanOrEqual(movePad.bounds.height, 48)
        XCTAssertGreaterThanOrEqual(expandButton.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(expandButton.bounds.height, 44)
        XCTAssertTrue(trackpad.capsuleFrame.contains(trackpad.movementPadFrame))
        XCTAssertTrue(trackpad.capsuleFrame.contains(trackpad.expandButtonFrame))
        let closedImage = expandButton.image(for: .normal)?.pngData()
        expandButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(trackpad.expanded)
        XCTAssertNotEqual(expandButton.image(for: .normal)?.pngData(), closedImage)
        XCTAssertGreaterThan(trackpad.pillFrame.minY, trackpad.capsuleFrame.maxY)
        XCTAssertLessThan(trackpad.pillFrame.minY - trackpad.capsuleFrame.maxY, 8)
        XCTAssertEqual(trackpad.pillFrame.midX, trackpad.capsuleFrame.midX, accuracy: 0.5)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.controllerFrame))
        let left = try XCTUnwrap(find(TrackpadControlButton.self, id: "trackpadLeft", in: trackpad))
        let right = try XCTUnwrap(find(TrackpadControlButton.self, id: "trackpadRight", in: trackpad))
        let scroll = try XCTUnwrap(find(ThumbScrollPad.self, id: "trackpadScrollPad", in: trackpad))
        let wheel = try XCTUnwrap(scroll.subviews.compactMap { ($0 as? UIImageView)?.image }.first)
        XCTAssertEqual(wheel.size, CGSize(width: 16, height: 22))
        XCTAssertEqual(wheel.renderingMode, .alwaysOriginal)
        XCTAssertEqual(scroll.bounds.size, CGSize(width: 60, height: 44))
        for control in [left, right, scroll] {
            XCTAssertGreaterThanOrEqual(control.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(control.bounds.height, 44)
            let center = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY),
                                         to: trackpad)
            XCTAssertTrue(trackpad.hitTest(center, with: nil) === control)
        }
        XCTAssertTrue(trackpad.pillFrame.contains(trackpad.leftControlFrame))
        XCTAssertTrue(trackpad.pillFrame.contains(trackpad.rightControlFrame))
        XCTAssertTrue(trackpad.pillFrame.contains(trackpad.scrollControlFrame))
        XCTAssertEqual(left.layer.maskedCorners.rawValue,
                       CACornerMask.layerMinXMinYCorner.rawValue | CACornerMask.layerMinXMaxYCorner.rawValue)
        XCTAssertEqual(right.layer.maskedCorners.rawValue,
                       CACornerMask.layerMaxXMinYCorner.rawValue | CACornerMask.layerMaxXMaxYCorner.rawValue)
        XCTAssertEqual(scroll.accessibilityLabel, "滚动")

        trackpad.leftHanded = true
        XCTAssertEqual(trackpad.capsuleFrame.midX, pointer.x - 71, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.midY, pointer.y + 53, accuracy: 0.5)
        XCTAssertEqual(pointer.x - trackpad.capsuleFrame.maxX, 13, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.minY - pointer.y, 17, accuracy: 0.5)
        XCTAssertGreaterThan(trackpad.movementPadFrame.midX, trackpad.capsuleFrame.midX)
        XCTAssertLessThan(trackpad.expandButtonFrame.midX, trackpad.capsuleFrame.midX)
        XCTAssertLessThan(trackpad.scrollControlFrame.midX, trackpad.rightControlFrame.midX)
        XCTAssertLessThan(trackpad.rightControlFrame.midX, trackpad.leftControlFrame.midX)
        let mirroredLeftCenter = left.convert(
            CGPoint(x: left.bounds.midX, y: left.bounds.midY), to: trackpad)
        XCTAssertTrue(trackpad.hitTest(mirroredLeftCenter, with: nil) === left)
        trackpad.cancel(fold: true)
        XCTAssertFalse(trackpad.expanded)
    }

    func testPortraitMarginUsesPointerCoupledControllerQuietHintAndDirectTap() throws {
        let trackpad = Trackpad(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        var pointer = CGPoint(x: 100, y: 200)
        trackpad.pointerLocation = { pointer }
        let visible = CGRect(x: 0, y: 0, width: 390, height: 600)
        trackpad.configure(visibleDesktop: visible)
        XCTAssertTrue(trackpad.portraitMargin)
        XCTAssertTrue(trackpad.isHintVisible)
        XCTAssertFalse(trackpad.expanded)
        XCTAssertEqual(trackpad.capsuleFrame.midX, pointer.x + 71, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.midY, pointer.y + 53, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(trackpad.visibleDesktopFrame.maxY, visible.maxY - 0.5)
        XCTAssertTrue(trackpad.point(inside: CGPoint(x: 10, y: 10), with: nil))

        var directTaps: [(point: CGPoint, count: Int)] = []
        var clicks: [Int] = []
        trackpad.onDirectTap = { point, count in directTaps.append((point, count)) }
        trackpad.onClick = { clicks.append($0) }
        let desktopPoint = CGPoint(x: 40, y: 80)
        XCTAssertTrue(trackpad.visibleDesktopFrame.contains(desktopPoint))
        XCTAssertFalse(trackpad.controllerFrame.contains(desktopPoint))
        trackpad.simulateTap(at: desktopPoint)
        XCTAssertEqual(directTaps.count, 1)
        XCTAssertEqual(directTaps[0].point, desktopPoint)
        XCTAssertEqual(directTaps[0].count, 1)
        XCTAssertTrue(clicks.isEmpty)

        let controllerPoint = CGPoint(x: trackpad.controllerFrame.midX,
                                      y: trackpad.controllerFrame.midY)
        trackpad.simulateTap(at: controllerPoint)
        XCTAssertEqual(clicks, [1])
        XCTAssertEqual(directTaps.count, 1)

        trackpad.simulateTap(at: CGPoint(x: 20, y: 800))
        XCTAssertEqual(clicks, [1, 1])
        XCTAssertEqual(directTaps.count, 1)
        XCTAssertFalse(trackpad.expanded)

        pointer = CGPoint(x: 250, y: 400)
        trackpad.configure(visibleDesktop: visible)
        XCTAssertEqual(trackpad.capsuleFrame.midX, pointer.x + 71, accuracy: 0.5)
        XCTAssertEqual(trackpad.capsuleFrame.midY, pointer.y + 53, accuracy: 0.5)

        trackpad.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 390, height: 844))
        XCTAssertFalse(trackpad.portraitMargin)
        XCTAssertFalse(trackpad.isHintVisible)
        trackpad.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 390, height: 740))
        XCTAssertFalse(trackpad.portraitMargin)
        let landscape = Trackpad(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        landscape.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 844, height: 300))
        XCTAssertFalse(landscape.portraitMargin)
    }

    func testExpandedMouseTargetsVideoAndPassesThroughTransparentGaps() throws {
        let pad = makeTrackpad(size: CGSize(width: 844, height: 390))
        pad.onDock = {}
        pad.pointerLocation = { CGPoint(x: 270, y: 100) }
        pad.setControllerVisible(true)
        pad.toggleExpanded()
        XCTAssertFalse(pad.portraitMargin)
        let doubleTap = try XCTUnwrap(pad.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
            .first { $0.numberOfTapsRequired == 2 })
        XCTAssertFalse(doubleTap.isEnabled)
        var targets: [CGPoint] = []
        var clicks = 0
        pad.onDirectTap = { point, _ in targets.append(point) }
        pad.onClick = { clicks += $0 }
        for leftHanded in [false, true] {
            pad.leftHanded = leftHanded
            let gap = CGPoint(x: pad.controllerFrame.midX, y: (pad.capsuleFrame.maxY + pad.pillFrame.minY) / 2)
            XCTAssertTrue(pad.controllerFrame.contains(gap))
            XCTAssertTrue(pad.hitTest(gap, with: nil) === pad)
            pad.simulateTap(at: gap)
            XCTAssertEqual(targets.last, gap)
            for frame in [pad.movementPadFrame, pad.expandButtonFrame, pad.leftControlFrame,
                          pad.rightControlFrame, pad.scrollControlFrame] {
                let point = CGPoint(x: frame.midX, y: frame.midY)
                XCTAssertTrue(pad.isControllerTouch(pad.hitTest(point, with: nil)))
            }
        }
        let target = CGPoint(x: 720, y: 80)
        pad.pressButton(0)
        pad.simulateTap(at: target)
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(pad.heldButtons.contains(0))
        pad.releaseButton(0)
        pad.simulateTap(at: target)
        XCTAssertEqual(targets.last, target)
        XCTAssertEqual(clicks, 0)
        pad.handleTap(double: false) // Nine-dot pad clicks at the current pointer.
        XCTAssertEqual(clicks, 1)
        pad.toggleExpanded()
        pad.simulateTap(at: target)
        XCTAssertEqual(targets.count, 4)
        pad.setControllerVisible(false)
        XCTAssertTrue(doubleTap.isEnabled)
        pad.simulateTap(at: target)
        XCTAssertEqual(clicks, 2)
    }

    func testKeyboardHidesHintWithoutMovingTapsToTheOldCursor() throws {
        let pad = makeTrackpad(size: CGSize(width: 768, height: 1004))
        pad.setControllerVisible(false)
        pad.configure(visibleDesktop: CGRect(x: 0, y: 286, width: 768, height: 432))
        XCTAssertTrue(pad.isHintVisible)
        let doubleTap = try XCTUnwrap(pad.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }
            .first { $0.numberOfTapsRequired == 2 })
        var points: [CGPoint] = []
        var cursorClicks = 0
        pad.onDirectTap = { point, count in
            XCTAssertEqual(count, 1)
            points.append(point)
        }
        pad.onClick = { cursorClicks += $0 }
        pad.keyboardPresented = true
        XCTAssertFalse(doubleTap.isEnabled)
        pad.frame.size.height = 646
        pad.configure(visibleDesktop: CGRect(x: 0, y: 107, width: 768, height: 432))
        XCTAssertFalse(pad.isHintVisible)
        let first = CGPoint(x: 110, y: 150)
        let second = CGPoint(x: 550, y: 516)
        pad.simulateTap(at: first)
        pad.keyboardPresented = true // Switch from the PC panel to system input.
        pad.simulateTap(at: second)
        XCTAssertEqual(points, [first, second])
        XCTAssertEqual(cursorClicks, 0)
        pad.simulateTap(at: CGPoint(x: 110, y: 30))
        XCTAssertEqual(cursorClicks, 1)
        pad.keyboardPresented = false
        XCTAssertTrue(doubleTap.isEnabled)
        pad.configure(visibleDesktop: pad.bounds)
        pad.simulateTap(at: first)
        XCTAssertEqual(cursorClicks, 2)
    }

    func testTapLongPressDragButtonsScrollAndTwoFingerCallbacks() {
        let trackpad = makeTrackpad()
        var clicks: [Int] = []
        var buttons: [(button: Int, down: Bool)] = []
        var moves: [CGPoint] = []
        var scrollSteps = 0
        var scrollDeltas: [Int] = []
        var scrollSummary: (ticks: Int, duration: Int)?
        var rightClicks = 0
        var wheelBegan = 0
        var wheelEnded = 0
        var wheelSteps: [(x: Int, y: Int)] = []
        var pinch: [String] = []
        var pan: [String] = []
        var summaries: [(kind: TrackpadGestureKind, steps: Int, duration: Int)] = []
        trackpad.onClick = { clicks.append($0) }
        trackpad.onButton = { buttons.append((button: $0, down: $1)) }
        trackpad.onRelativeMove = { moves.append($0) }
        trackpad.onScrollStep = { scrollSteps += $0; scrollDeltas.append($0) }
        trackpad.onScrollSummary = { scrollSummary = (ticks: $0, duration: $1) }
        trackpad.onGestureSummary = { summaries.append((kind: $0, steps: $1, duration: $2)) }
        trackpad.onRightClick = { rightClicks += 1 }
        trackpad.onWheelBegan = { wheelBegan += 1 }
        trackpad.onWheel = { x, y in wheelSteps.append((x, y)) }
        trackpad.onWheelEnded = { wheelEnded += 1 }
        trackpad.onPinchBegan = { _ in pinch.append("begin") }
        trackpad.onPinchChanged = { _, _ in pinch.append("change") }
        trackpad.onPinchEnded = { pinch.append("end") }
        trackpad.onPanBegan = { pan.append("begin") }
        trackpad.onPanChanged = { _ in pan.append("change") }
        trackpad.onPanEnded = { pan.append("end") }

        trackpad.handleTap(double: false)
        trackpad.handleTap(double: true)
        XCTAssertEqual(clicks, [1, 2])
        trackpad.simulateTwoFingerTap()
        XCTAssertEqual(rightClicks, 1)
        XCTAssertEqual(clicks, [1, 2])
        trackpad.simulateTwoFingerScrollBegan()
        trackpad.simulateTwoFingerScroll(delta: CGPoint(x: 60, y: 0))
        trackpad.simulateTwoFingerScroll(delta: CGPoint(x: 0, y: 120))
        trackpad.simulateTwoFingerScrollEnded()
        XCTAssertEqual(wheelBegan, 1)
        XCTAssertEqual(wheelEnded, 1)
        XCTAssertTrue(wheelSteps.contains { $0.x > 0 && $0.y == 0 })
        XCTAssertFalse(wheelSteps.contains { $0.y != 0 })
        trackpad.simulateTwoFingerScrollBegan()
        trackpad.simulateTwoFingerScroll(delta: CGPoint(x: 0, y: 48))
        trackpad.simulateTwoFingerScrollEnded()
        XCTAssertTrue(wheelSteps.contains { $0.x == 0 && $0.y > 0 })
        trackpad.simulatePinchBegan(at: .zero)
        trackpad.simulatePinchChanged(scale: 1.4, at: CGPoint(x: 10, y: 10))
        trackpad.simulatePinchEnded()
        XCTAssertEqual(pinch, ["begin", "change", "end"])
        trackpad.simulatePanBegan()
        trackpad.simulatePanChanged(CGPoint(x: 5, y: 6))
        trackpad.simulatePanEnded()
        XCTAssertEqual(pan, ["begin", "change", "end"])
        XCTAssertEqual(summaries.map { $0.kind }, [.pinch, .pan])
        XCTAssertEqual(summaries.map { $0.steps }, [1, 1])
        XCTAssertTrue(summaries.allSatisfy { $0.duration >= 0 })

        trackpad.simulateRelative(delta: CGPoint(x: 12, y: -8), timestamp: 10.0)
        trackpad.simulateRelative(delta: CGPoint(x: 12, y: -8), timestamp: 10.1)
        trackpad.simulateRelative(delta: CGPoint(x: 12, y: -8), timestamp: 10.108)
        XCTAssertEqual(moves.count, 3)
        XCTAssertGreaterThan(moves[2].x, 0)
        XCTAssertLessThan(moves[2].y, 0)
        XCTAssertLessThan(abs(moves[1].x), abs(moves[2].x))

        trackpad.beginLongPress(at: CGPoint(x: 100, y: 300))
        XCTAssertTrue(trackpad.heldButtons.contains(0))
        XCTAssertEqual(buttons.last?.button, 0)
        XCTAssertEqual(buttons.last?.down, true)
        let moveBefore = moves.count
        trackpad.moveLongPress(to: CGPoint(x: 120, y: 310), timestamp: 11.0)
        XCTAssertEqual(moves.count, moveBefore + 1)
        trackpad.endLongPress()
        XCTAssertFalse(trackpad.heldButtons.contains(0))
        XCTAssertEqual(buttons.last?.button, 0)
        XCTAssertEqual(buttons.last?.down, false)
        XCTAssertEqual(summaries.last?.kind, .longPressDrag)

        trackpad.beginLongPress(at: CGPoint(x: 100, y: 300))
        trackpad.cancel(fold: false)
        XCTAssertFalse(trackpad.heldButtons.contains(0))
        XCTAssertEqual(buttons.last?.down, false)

        trackpad.pressButton(0)
        trackpad.pressButton(2)
        XCTAssertEqual(trackpad.heldButtons, Set([0, 2]))
        trackpad.releaseButton(0)
        trackpad.releaseButton(2)
        XCTAssertTrue(trackpad.heldButtons.isEmpty)
        trackpad.beginScroll(at: 50)
        XCTAssertTrue(trackpad.isScrollActive)
        let start = ProcessInfo.processInfo.systemUptime
        trackpad.moveScroll(to: 250)
        trackpad.tickScroll(now: start + 0.05)
        XCTAssertGreaterThan(scrollSteps, 0)
        XCTAssertTrue(scrollDeltas.contains { $0 > 0 })
        trackpad.moveScroll(to: 52)
        let pausedSteps = scrollSteps
        let pausedCount = scrollDeltas.count
        trackpad.tickScroll(now: start + 0.2)
        XCTAssertEqual(scrollSteps, pausedSteps)
        XCTAssertEqual(scrollDeltas.count, pausedCount)
        trackpad.moveScroll(to: -100)
        trackpad.tickScroll(now: start + 0.25)
        trackpad.tickScroll(now: start + 0.30)
        XCTAssertTrue(scrollDeltas.contains { $0 < 0 })
        trackpad.endScroll()
        XCTAssertFalse(trackpad.isScrollActive)
        XCTAssertGreaterThan(scrollSummary?.ticks ?? 0, 0)
    }

    func testButtonFeedbackOnlyOnDownAndWheelFeedbackFollowsSteps() throws {
        let trackpad = makeTrackpad()
        trackpad.toggleExpanded()
        var pulses = [Trackpad.ControlHaptic]()
        trackpad.onControlHaptic = { pulses.append($0) }
        for id in ["trackpadLeft", "trackpadRight"] {
            let key = try XCTUnwrap(find(TrackpadControlButton.self, id: id, in: trackpad))
            key.onDown?(.zero)
            key.onDown?(.zero)
            key.onMove?(.zero, .zero, ProcessInfo.processInfo.systemUptime)
            key.onUp?()
        }
        XCTAssertEqual(pulses, [.button, .button])
        pulses.removeAll()
        var commands = 0
        trackpad.onScrollStep = { _ in commands += 1 }
        trackpad.beginScroll(at: 0)
        let base = ProcessInfo.processInfo.systemUptime
        trackpad.moveScroll(to: 5)
        trackpad.tickScroll(now: base + 0.1)
        XCTAssertTrue(pulses.isEmpty)
        trackpad.moveScroll(to: 250)
        trackpad.tickScroll(now: base + 0.15)
        trackpad.tickScroll(now: base + 0.19)
        XCTAssertEqual(commands, 2)
        XCTAssertEqual(pulses, [.scroll])
        trackpad.moveScroll(to: -250)
        trackpad.tickScroll(now: base + 0.26)
        trackpad.moveScroll(to: 0)
        trackpad.tickScroll(now: base + 0.4)
        trackpad.endScroll()
        trackpad.tickScroll(now: base + 0.6)
        XCTAssertEqual(commands, 3)
        XCTAssertEqual(pulses, [.scroll, .scroll])
    }

    func testCancelReleasesHeldButtonsStopsScrollAndTimers() async throws {
        let trackpad = makeTrackpad()
        var released: [Int] = []
        var summaryTicks = 0
        trackpad.onButton = { button, down in if !down { released.append(button) } }
        trackpad.onScrollSummary = { ticks, _ in summaryTicks = ticks }
        trackpad.idleFoldDelay = 0.05
        trackpad.toggleExpanded()
        trackpad.pressButton(0)
        trackpad.pressButton(2)
        trackpad.beginScroll(at: 20)
        trackpad.moveScroll(to: 180)
        trackpad.tickScroll(now: ProcessInfo.processInfo.systemUptime + 0.1)
        trackpad.cancel(fold: true)
        XCTAssertTrue(trackpad.heldButtons.isEmpty)
        XCTAssertEqual(Set(released), Set([0, 2]))
        XCTAssertFalse(trackpad.isScrollActive)
        XCTAssertGreaterThan(summaryTicks, 0)
        XCTAssertFalse(trackpad.expanded)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(released.count, 2)
        XCTAssertFalse(trackpad.isInteracting)
    }

    func testLoupeUsesRealSnapshotClampsInsideDesktopDropsStaleAndHidesOnCancel() async throws {
        let trackpad = makeTrackpad()
        trackpad.configure(visibleDesktop: CGRect(x: 20, y: 100, width: 350, height: 240))
        var pointer = CGPoint(x: 24, y: 104)
        var callbacks: [(point: CGPoint, completion: (UIImage?) -> Void)] = []
        trackpad.pointerLocation = { pointer }
        trackpad.snapshotProvider = { point, completion in callbacks.append((point: point, completion: completion)) }
        trackpad.loupeEnabled = true
        trackpad.beginLongPress(at: CGPoint(x: 200, y: 300))
        XCTAssertFalse(trackpad.isLoupeVisible)
        XCTAssertNil(trackpad.loupeImage)
        XCTAssertEqual(callbacks.count, 1)
        XCTAssertEqual(callbacks[0].point.x, 24, accuracy: 0.01)
        let image = renderTestImage()
        let firstCompletion = callbacks[0].completion
        firstCompletion(image)
        await Task.yield()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(trackpad.isLoupeVisible)
        XCTAssertNotNil(trackpad.loupeImage)
        XCTAssertTrue(trackpad.visibleDesktopFrame.insetBy(dx: 3, dy: 3).contains(trackpad.loupeFrame))
        XCTAssertEqual(trackpad.loupeFrame.width, trackpad.loupeFrame.height)

        trackpad.endLongPress()
        XCTAssertFalse(trackpad.isLoupeVisible)
        XCTAssertNil(trackpad.loupeImage)
        firstCompletion(renderTestImage(color: .red))
        await Task.yield()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertFalse(trackpad.isLoupeVisible)
        XCTAssertNil(trackpad.loupeImage)

        pointer = CGPoint(x: 300, y: 300)
        callbacks.removeAll()
        trackpad.beginLongPress(at: CGPoint(x: 200, y: 300))
        XCTAssertEqual(callbacks.count, 1)
        let secondCompletion = callbacks[0].completion
        secondCompletion(nil)
        await Task.yield()
        XCTAssertFalse(trackpad.isLoupeVisible)
        XCTAssertNil(trackpad.loupeImage)
        trackpad.loupeEnabled = false
        trackpad.cancel(fold: false)
    }

    func testIdleFoldWaitsForHeldInteractionThenFolds() async throws {
        let trackpad = makeTrackpad()
        trackpad.idleFoldDelay = 0.06
        trackpad.toggleExpanded()
        XCTAssertTrue(trackpad.expanded)
        trackpad.pressButton(0)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(trackpad.expanded)
        XCTAssertTrue(trackpad.heldButtons.contains(0))
        trackpad.releaseButton(0)
        try await Task.sleep(nanoseconds: 240_000_000)
        XCTAssertFalse(trackpad.expanded)
    }

    func testControllerAvoidsReservedControlFramesAndClampsEdges() throws {
        let trackpad = Trackpad(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        var pointer = CGPoint(x: 320, y: 400)
        trackpad.pointerLocation = { pointer }
        trackpad.configure(visibleDesktop: trackpad.bounds)
        let avoid = CGRect(x: 340, y: 320, width: 44, height: 220)
        trackpad.avoidFrames = [avoid]
        XCTAssertFalse(trackpad.controllerFrame.insetBy(dx: -1, dy: -1).intersects(avoid))
        XCTAssertTrue(trackpad.bounds.contains(trackpad.controllerFrame))
        XCTAssertFalse(trackpad.controllerFrame.contains(pointer))

        trackpad.toggleExpanded()
        XCTAssertTrue(trackpad.expanded)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.controllerFrame))
        XCTAssertFalse(trackpad.controllerFrame.insetBy(dx: -1, dy: -1).intersects(avoid))

        let margin: CGFloat = 8
        pointer = CGPoint(x: 390, y: 844)
        trackpad.configure(visibleDesktop: trackpad.bounds)
        XCTAssertGreaterThanOrEqual(trackpad.controllerFrame.minX, margin - 0.5)
        XCTAssertGreaterThanOrEqual(trackpad.controllerFrame.minY, margin - 0.5)
        XCTAssertLessThanOrEqual(trackpad.controllerFrame.maxX, trackpad.bounds.width - margin + 0.5)
        XCTAssertLessThanOrEqual(trackpad.controllerFrame.maxY, trackpad.bounds.height - margin + 0.5)
        XCTAssertFalse(trackpad.controllerFrame.contains(pointer))

        pointer = CGPoint(x: 0, y: 0)
        trackpad.configure(visibleDesktop: trackpad.bounds)
        XCTAssertGreaterThanOrEqual(trackpad.controllerFrame.minX, margin - 0.5)
        XCTAssertGreaterThanOrEqual(trackpad.controllerFrame.minY, margin - 0.5)
        XCTAssertLessThanOrEqual(trackpad.controllerFrame.maxX, trackpad.bounds.width - margin + 0.5)
        XCTAssertLessThanOrEqual(trackpad.controllerFrame.maxY, trackpad.bounds.height - margin + 0.5)
        XCTAssertFalse(trackpad.controllerFrame.contains(pointer))

        pointer = CGPoint(x: 100, y: 760)
        trackpad.configure(visibleDesktop: trackpad.bounds)
        XCTAssertFalse(trackpad.controllerFrame.insetBy(dx: -2, dy: -2).contains(pointer))
        XCTAssertGreaterThanOrEqual(trackpad.controllerFrame.minY, margin - 0.5)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.controllerFrame))
    }
}
