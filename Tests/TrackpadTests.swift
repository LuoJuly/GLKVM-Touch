import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class TrackpadTests: XCTestCase {
    private func makeTrackpad(size: CGSize = CGSize(width: 390, height: 844)) -> Trackpad {
        let trackpad = Trackpad(frame: CGRect(origin: .zero, size: size))
        trackpad.configure(visibleDesktop: CGRect(origin: .zero, size: size), docked: false)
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

    func testCompactLayoutHandleStripMinimumTargetsIdleFoldAndLeftHandedMirror() async throws {
        let trackpad = makeTrackpad()
        XCTAssertEqual(trackpad.mode, .compact)
        XCTAssertEqual(trackpad.handleFrame.width, 44)
        XCTAssertEqual(trackpad.handleFrame.height, 68)
        XCTAssertEqual(trackpad.handleFrame.maxX, trackpad.bounds.maxX)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.handleFrame))
        let handle = try XCTUnwrap(find(UIButton.self, id: "trackpadHandle", in: trackpad))
        XCTAssertFalse(handle.isHidden)
        let closedHandleImage = handle.image(for: .normal)?.pngData()
        trackpad.toggleCompact()
        XCTAssertTrue(trackpad.compactExpanded)
        XCTAssertNotEqual(handle.image(for: .normal)?.pngData(), closedHandleImage)
        let strip = try XCTUnwrap(find(TrackpadStripView.self, id: "trackpadStrip", in: trackpad))
        XCTAssertFalse(strip.isHidden)
        XCTAssertLessThanOrEqual(trackpad.compactFrame.height, 70)
        XCTAssertGreaterThanOrEqual(trackpad.compactFrame.width, 150)
        XCTAssertLessThanOrEqual(trackpad.compactFrame.width, 380)
        XCTAssertTrue(trackpad.bounds.contains(trackpad.compactFrame))
        let compactLeft = try XCTUnwrap(find(TrackpadControlButton.self, id: "trackpadCompactLeft", in: trackpad))
        let compactRight = try XCTUnwrap(find(TrackpadControlButton.self, id: "trackpadCompactRight", in: trackpad))
        XCTAssertEqual(compactLeft.layer.maskedCorners.rawValue,
                       CACornerMask.layerMinXMinYCorner.rawValue | CACornerMask.layerMinXMaxYCorner.rawValue)
        XCTAssertEqual(compactRight.layer.maskedCorners.rawValue,
                       CACornerMask.layerMaxXMinYCorner.rawValue | CACornerMask.layerMaxXMaxYCorner.rawValue)
        let leftCenter = compactLeft.convert(CGPoint(x: compactLeft.bounds.midX, y: compactLeft.bounds.midY),
                                             to: trackpad)
        XCTAssertTrue(trackpad.hitTest(leftCenter, with: nil) === compactLeft)
        for id in ["trackpadCompactLeft", "trackpadCompactRight", "trackpadCompactScroll"] {
            var found: UIView?
            if let button: TrackpadControlButton = find(TrackpadControlButton.self, id: id, in: trackpad) {
                found = button
            } else if let rail: TrackpadScrollRail = find(TrackpadScrollRail.self, id: id, in: trackpad) {
                found = rail
            }
            let control = try XCTUnwrap(found)
            XCTAssertGreaterThanOrEqual(control.bounds.width, 44, id)
            XCTAssertGreaterThanOrEqual(control.bounds.height, 44, id)
        }
        trackpad.idleFoldDelay = 0.05
        trackpad.toggleCompact()
        trackpad.toggleCompact()
        try await Task.sleep(nanoseconds: 260_000_000)
        XCTAssertFalse(trackpad.compactExpanded)
        XCTAssertTrue(strip.isHidden)

        trackpad.leftHanded = true
        trackpad.toggleCompact()
        XCTAssertEqual(trackpad.handleFrame.minX, 0)
        XCTAssertTrue(strip.leftHanded)
        let rail = try XCTUnwrap(find(TrackpadScrollRail.self, id: "trackpadCompactScroll", in: trackpad))
        XCTAssertEqual(rail.frame.minX, 4, accuracy: 0.5)
        XCTAssertEqual(trackpad.compactFrame.minX, 10, accuracy: 0.5)
        XCTAssertEqual(compactLeft.frame.midX > compactRight.frame.midX, true)
        let mirroredLeftCenter = compactLeft.convert(
            CGPoint(x: compactLeft.bounds.midX, y: compactLeft.bounds.midY), to: trackpad)
        XCTAssertTrue(trackpad.hitTest(mirroredLeftCenter, with: nil) === compactLeft)
        trackpad.cancel(fold: true)
        XCTAssertFalse(trackpad.compactExpanded)
    }

    func testDockedLayoutOnlyUsesPortraitBottomBlackMargin() throws {
        let trackpad = Trackpad(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let visible = CGRect(x: 0, y: 0, width: 390, height: 600)
        trackpad.configure(visibleDesktop: visible)
        XCTAssertEqual(trackpad.mode, .docked)
        XCTAssertGreaterThanOrEqual(trackpad.dockedFrame.minY, visible.maxY)
        XCTAssertLessThanOrEqual(trackpad.dockedFrame.maxY, trackpad.bounds.maxY)
        let pad = find(TrackpadDottedView.self, id: "trackpadDockedPad", in: trackpad)
        XCTAssertNotNil(pad)
        XCTAssertFalse(pad?.isHidden ?? true)
        for id in ["trackpadDockedLeft", "trackpadDockedRight"] {
            let button = try XCTUnwrap(find(TrackpadControlButton.self, id: id, in: trackpad))
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            XCTAssertGreaterThanOrEqual(button.bounds.width, 80)
            XCTAssertTrue(trackpad.dockedFrame.contains(button.frame))
            let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: trackpad)
            XCTAssertTrue(trackpad.dockedFrame.contains(center))
            XCTAssertTrue(trackpad.hitTest(center, with: nil) === button)
        }
        let rail = try XCTUnwrap(find(TrackpadScrollRail.self, id: "trackpadDockedScroll", in: trackpad))
        XCTAssertGreaterThanOrEqual(rail.bounds.width, 44)
        XCTAssertTrue(trackpad.dockedFrame.contains(rail.frame))
        let railCenter = rail.convert(CGPoint(x: rail.bounds.midX, y: rail.bounds.midY), to: trackpad)
        XCTAssertTrue(trackpad.hitTest(railCenter, with: nil) === rail)
        XCTAssertFalse(trackpad.point(inside: CGPoint(x: 10, y: 60), with: nil))
        XCTAssertTrue(trackpad.point(inside: CGPoint(x: trackpad.dockedFrame.midX,
                                                     y: trackpad.dockedFrame.midY), with: nil))
        XCTAssertEqual(trackpad.occupiedControlFrame.minX, trackpad.dockedFrame.minX, accuracy: 0.01)
        XCTAssertEqual(trackpad.occupiedControlFrame.minY, trackpad.dockedFrame.minY, accuracy: 0.01)
        XCTAssertEqual(trackpad.occupiedControlFrame.width, trackpad.dockedFrame.width, accuracy: 0.01)
        XCTAssertEqual(trackpad.occupiedControlFrame.height, trackpad.dockedFrame.height, accuracy: 0.01)

        trackpad.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 390, height: 844))
        XCTAssertEqual(trackpad.mode, .compact)
        trackpad.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 390, height: 740))
        XCTAssertEqual(trackpad.mode, .compact)
        let landscape = Trackpad(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        landscape.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 844, height: 390))
        XCTAssertEqual(landscape.mode, .compact)
        landscape.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 844, height: 300))
        XCTAssertEqual(landscape.mode, .compact)
        trackpad.configure(visibleDesktop: visible, docked: false)
        XCTAssertEqual(trackpad.mode, .compact)
    }

    func testTapLongPressDragButtonsScrollAndTwoFingerCallbacks() {
        let trackpad = makeTrackpad()
        var clicks: [Int] = []
        var buttons: [(button: Int, down: Bool)] = []
        var moves: [CGPoint] = []
        var scrollSteps = 0
        var scrollDeltas: [Int] = []
        var scrollSummary: (ticks: Int, duration: Int)?
        var menuCount = 0
        var pinch: [String] = []
        var pan: [String] = []
        trackpad.onClick = { clicks.append($0) }
        trackpad.onButton = { buttons.append((button: $0, down: $1)) }
        trackpad.onRelativeMove = { moves.append($0) }
        trackpad.onScrollStep = { scrollSteps += $0; scrollDeltas.append($0) }
        trackpad.onScrollSummary = { scrollSummary = (ticks: $0, duration: $1) }
        trackpad.onMenu = { menuCount += 1 }
        trackpad.onPinchBegan = { _ in pinch.append("begin") }
        trackpad.onPinchChanged = { _, _ in pinch.append("change") }
        trackpad.onPinchEnded = { pinch.append("end") }
        trackpad.onPanBegan = { pan.append("begin") }
        trackpad.onPanChanged = { _ in pan.append("change") }
        trackpad.onPanEnded = { pan.append("end") }

        trackpad.handleTap(double: false)
        trackpad.handleTap(double: true)
        XCTAssertEqual(clicks, [1, 2])
        trackpad.simulateTwoFingerMenu()
        XCTAssertEqual(menuCount, 1)
        trackpad.simulatePinchBegan(at: .zero)
        trackpad.simulatePinchChanged(scale: 1.4, at: CGPoint(x: 10, y: 10))
        trackpad.simulatePinchEnded()
        XCTAssertEqual(pinch, ["begin", "change", "end"])
        trackpad.simulatePanBegan()
        trackpad.simulatePanChanged(CGPoint(x: 5, y: 6))
        trackpad.simulatePanEnded()
        XCTAssertEqual(pan, ["begin", "change", "end"])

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

    func testCancelReleasesHeldButtonsStopsScrollAndTimers() async throws {
        let trackpad = makeTrackpad()
        var released: [Int] = []
        var summaryTicks = 0
        trackpad.onButton = { button, down in if !down { released.append(button) } }
        trackpad.onScrollSummary = { ticks, _ in summaryTicks = ticks }
        trackpad.idleFoldDelay = 0.05
        trackpad.toggleCompact()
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
        XCTAssertFalse(trackpad.compactExpanded)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(released.count, 2)
        XCTAssertFalse(trackpad.isInteracting)
    }

    func testLoupeUsesRealSnapshotClampsInsideDesktopDropsStaleAndHidesOnCancel() async throws {
        let trackpad = makeTrackpad()
        trackpad.configure(visibleDesktop: CGRect(x: 20, y: 100, width: 350, height: 240), docked: false)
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
        trackpad.toggleCompact()
        XCTAssertTrue(trackpad.compactExpanded)
        trackpad.pressButton(0)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(trackpad.compactExpanded)
        XCTAssertTrue(trackpad.heldButtons.contains(0))
        trackpad.releaseButton(0)
        try await Task.sleep(nanoseconds: 240_000_000)
        XCTAssertFalse(trackpad.compactExpanded)
    }

    func testHandleAvoidsReservedControlFrames() {
        let trackpad = Trackpad(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let avoid = CGRect(x: 346, y: 320, width: 44, height: 220)
        trackpad.configure(visibleDesktop: CGRect(x: 0, y: 0, width: 390, height: 844), docked: false)
        trackpad.avoidFrames = [avoid]
        XCTAssertFalse(trackpad.handleFrame.intersects(avoid.insetBy(dx: -2, dy: -2)))
        XCTAssertTrue(trackpad.bounds.contains(trackpad.handleFrame))
        XCTAssertGreaterThanOrEqual(trackpad.handleFrame.width, 44)
    }
}
