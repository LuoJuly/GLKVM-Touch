import XCTest
import Foundation
import WebKit
@testable import GLKVMTouch

@MainActor
final class TouchTests: XCTestCase {
    func testCloudBoundaries() async {
        XCTAssertNotNil(Cloud.localURL("glkvm.local"))
        XCTAssertNotNil(Cloud.localURL("10.1.2.3:8443"))
        XCTAssertNil(Cloud.localURL("http://10.0.0.1"))
        XCTAssertNil(Cloud.localURL("host.local.example.com"))
        XCTAssertNil(Cloud.localURL("10.0.0.1@host.example"))
        for link in ["https://glkvm.cn", "https://desk.glkvm.cn/a", "https://id.gl-inet.cn"] {
            XCTAssertTrue(Cloud.allowed(URL(string: link)!))
        }
        for link in ["http://glkvm.cn", "https://evilglkvm.cn", "https://glkvm.cn.example.org",
                     "https://user@glkvm.cn", "https://glkvm.cn:9000"] {
            XCTAssertFalse(Cloud.allowed(URL(string: link)!))
        }
    }

    func testMotion() async {
        XCTAssertEqual(Motion.clamp(CGPoint(x: -10, y: 800), size: CGSize(width: 200, height: 190),
                                    to: CGRect(x: 0, y: 0, width: 390, height: 800)), CGPoint(x: 0, y: 610))
        XCTAssertLessThan(TrackpadMotion.gain(pointsPerSecond: 30),
                          TrackpadMotion.gain(pointsPerSecond: 1500))
        XCTAssertEqual(TrackpadScroll.rate(displacement: 4), 0)
        XCTAssertGreaterThan(TrackpadScroll.rate(displacement: 30), 0)
    }

    private func desktop() throws -> Desktop {
        try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? Desktop
        }.first)
    }

    private func loaded(_ site: Console) async throws -> WKWebView {
        let web = try XCTUnwrap(site.page)
        let timeout: TimeInterval = 180
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if site.ready && !site.loading && !web.isLoading {
                do {
                    let result = try await web.evaluateJavaScript("""
                    (() => {
                        const canvas = document.querySelector('#stream-canvas');
                        if (!canvas || document.readyState !== 'complete' || document.hidden ||
                            innerWidth <= 1 || innerHeight <= 1) return false;
                        const r = canvas.getBoundingClientRect();
                        return r.width > 1 && r.height > 1 &&
                            canvas.getContext('2d').getImageData(1,1,1,1).data[3] === 255;
                    })()
                    """)
                    if let painted = result as? Bool, painted { return web }
                } catch {}
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw NSError(domain: "PracticeTimeout", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "No rendered practice canvas after \(Int(timeout))s. " +
                "WebKit loading=\(web.isLoading), console loading=\(site.loading), surface=\(site.ready)"
        ])
    }

    private func waitUntil(_ timeout: TimeInterval = 8, _ condition: () async throws -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? await condition()) == true { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return (try? await condition()) == true
    }

    private func viewportSize(_ web: WKWebView) async throws -> CGSize {
        let value = try await web.evaluateJavaScript("({w:innerWidth,h:innerHeight})")
        let dict = value as? [String: Any]
        let w = (dict?["w"] as? NSNumber)?.doubleValue ?? 0
        let h = (dict?["h"] as? NSNumber)?.doubleValue ?? 0
        return CGSize(width: w, height: h)
    }

    private func inputEvents(_ web: WKWebView) async throws -> [[String: Any]] {
        let value = try await web.evaluateJavaScript("JSON.stringify(window.__inputEvents || [])") as? String ?? "[]"
        return (try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [[String: Any]]) ?? []
    }

    private func installInputFixture(_ web: WKWebView, fullBleed: Bool = false) async throws {
        let fixture = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            function layout() {
                c.style.setProperty('position', 'fixed', 'important');
                if (\(fullBleed ? "true" : "false")) {
                    c.style.setProperty('left', '0', 'important');
                    c.style.setProperty('top', '0', 'important');
                    c.style.setProperty('width', '100vw', 'important');
                    c.style.setProperty('height', '100vh', 'important');
                    c.width = Math.max(640, Math.round(innerWidth));
                    c.height = Math.max(360, Math.round(innerHeight));
                } else {
                    c.style.setProperty('left', '20px', 'important');
                    c.style.setProperty('top', '100px', 'important');
                    c.style.setProperty('width', '200px', 'important');
                    c.style.setProperty('height', '112.5px', 'important');
                    c.width = 1920; c.height = 1080;
                }
                const ctx = c.getContext('2d');
                ctx.setTransform(1, 0, 0, 1, 0, 0);
                ctx.fillStyle = '#0b5e67';
                ctx.fillRect(0, 0, c.width, c.height);
            }
            layout();
            addEventListener('resize', layout);
            window.__inputEvents = [];
            for (const t of ['mousedown', 'mousemove', 'mouseup', 'wheel']) {
                document.querySelector('#stream-box').addEventListener(t, e => {
                    window.__inputEvents.push({type:t, button:e.button, buttons:e.buttons,
                        x:e.clientX, y:e.clientY, deltaY:e.deltaY});
                }, true);
            }
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """) as? String
        XCTAssertEqual(fixture, "ok")
    }

    private func startLivePracticeDesktop(fullBleed: Bool = false) async throws -> (Desktop, Console, WKWebView, DesktopPresentation) {
        let root = try desktop()
        if let presented = root.presentedViewController { presented.dismiss(animated: false) }
        root.stop()
        root.start(true, desktopOverride: true)
        let site = try XCTUnwrap(root.console)
        let web = try await loaded(site)
        root.view.layoutIfNeeded()
        try await installInputFixture(web, fullBleed: fullBleed)
        let ready = await waitUntil(12) {
            guard let layout = site.desktopPresentation else { return false }
            let size = site.container.bounds.size
            if fullBleed {
                return site.isDesktopActive && layout.clippedRect.width > size.width * 0.8 &&
                    layout.clippedRect.height > size.height * 0.8
            }
            return site.isDesktopActive &&
                abs(layout.rawRect.width - 200) < 1 &&
                abs(layout.rawRect.height - 112.5) < 1 &&
                layout.clippedRect.width > 20 && layout.clippedRect.height > 20
        }
        XCTAssertTrue(ready)
        let layout = try XCTUnwrap(site.desktopPresentation)
        return (root, site, web, layout)
    }

    private func overlayTapPoint(root: Desktop, site: Console, layout: DesktopPresentation,
                                 requireOverlayHit: Bool = false,
                                 accept: ((CGPoint) -> Bool)? = nil) -> CGPoint? {
        let rect = layout.clippedRect
        guard rect.width > 4, rect.height > 4 else { return nil }
        let fractions: [CGFloat] = [0.12, 0.3, 0.5, 0.7, 0.88]
        for yf in fractions {
            for xf in fractions {
                let point = CGPoint(x: rect.minX + rect.width * xf, y: rect.minY + rect.height * yf)
                if let accept, !accept(point) { continue }
                if requireOverlayHit {
                    let rootPoint = site.container.convert(point, to: root.view)
                    guard root.view.hitTest(rootPoint, with: nil) === site.overlay else { continue }
                }
                return point
            }
        }
        return nil
    }

    private func findView<T: UIView>(_ type: T.Type, id: String, in root: UIView) -> T? {
        if root.accessibilityIdentifier == id, let view = root as? T { return view }
        for child in root.subviews {
            if let found = findView(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func clickCount(_ events: [[String: Any]]) -> Int {
        events.filter {
            let type = $0["type"] as? String
            return type == "mousedown" || type == "mouseup"
        }.count
    }

    private func clickEventCount(_ web: WKWebView) async throws -> Int {
        clickCount(try await inputEvents(web))
    }

    private func stableClickCount(_ web: WKWebView) async -> Int {
        try? await Task.sleep(nanoseconds: 150_000_000)
        return (try? await clickEventCount(web)) ?? 0
    }

    private func stableEventCount(_ web: WKWebView) async -> Int {
        try? await Task.sleep(nanoseconds: 150_000_000)
        return ((try? await inputEvents(web)) ?? []).count
    }

    private func captureHierarchy(_ name: String, view: UIView) {
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitSingleClick(_ web: WKWebView, since: Int, timeout: TimeInterval = 5) async -> [[String: Any]] {
        let matched = await waitUntil(timeout) {
            let events = try await self.inputEvents(web)
            let fresh = Array(events.dropFirst(since))
            return fresh.filter { ($0["type"] as? String) == "mousedown" }.count == 1 &&
                fresh.filter { ($0["type"] as? String) == "mouseup" }.count == 1
        }
        guard matched, let events = try? await inputEvents(web) else { return [] }
        return Array(events.dropFirst(since))
    }

    private func assertSingleClick(_ events: [[String: Any]], at expected: CGPoint,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let downs = events.filter { ($0["type"] as? String) == "mousedown" }
        let ups = events.filter { ($0["type"] as? String) == "mouseup" }
        XCTAssertEqual(downs.count, 1, "expected one mousedown at \(expected)", file: file, line: line)
        XCTAssertEqual(ups.count, 1, "expected one mouseup at \(expected)", file: file, line: line)
        for event in downs + ups {
            XCTAssertEqual((event["button"] as? NSNumber)?.intValue ?? -1, 0, file: file, line: line)
            let x = (event["x"] as? NSNumber)?.doubleValue ?? -9999
            let y = (event["y"] as? NSNumber)?.doubleValue ?? -9999
            XCTAssertEqual(x, Double(expected.x), accuracy: 2.0, file: file, line: line)
            XCTAssertEqual(y, Double(expected.y), accuracy: 2.0, file: file, line: line)
        }
    }

    private func mappedClientPoint(root: Desktop, site: Console, layout: DesktopPresentation) -> CGPoint {
        let container = site.container.bounds.size
        let containerPoint = CGPoint(x: root.pointer.x * container.width, y: root.pointer.y * container.height)
        return layout.inverseHost(containerPoint)
    }

    func testInterfaceTrackpadModeAndScreenshots() async throws {
        let root = try desktop()
        func capture(_ name: String, surface: UIImage? = nil) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.5
            let image = UIGraphicsImageRenderer(bounds: root.view.bounds, format: format).image { _ in
                if let surface, let container = root.console?.container {
                    UIColor.black.setFill()
                    UIRectFill(root.view.bounds)
                    surface.draw(in: container.frame)
                    for v in root.view.subviews where !v.isHidden && v !== container {
                        v.drawHierarchy(in: v.frame, afterScreenUpdates: true)
                    }
                } else {
                    root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
                }
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        root.stop()
        root.view.layoutIfNeeded()
        capture("Home")
        root.start(true, desktopOverride: true)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop(); root.view.layoutIfNeeded()
        }
        let site = try XCTUnwrap(root.console)
        let web = try await loaded(site)
        _ = try await web.evaluateJavaScript("""
        (() => {
            window.__inputEvents = [];
            for (const t of ['mousedown', 'mousemove', 'mouseup', 'wheel']) {
                document.querySelector('#stream-box').addEventListener(t, e => {
                    window.__inputEvents.push({type:t, button:e.button, buttons:e.buttons,
                        x:e.clientX, y:e.clientY, deltaY:e.deltaY});
                }, true);
            }
            return 'ok';
        })()
        """)
        root.view.layoutIfNeeded()
        root.toggleDirectTouch()
        let baseShown = await waitUntil { !root.cursor.isHidden && !root.trackpad.isHidden }
        XCTAssertTrue(baseShown)
        let container = site.container.frame
        XCTAssertEqual(root.trackpad.frame, site.container.frame)
        let trackpadIndex = root.view.subviews.firstIndex { $0 === root.trackpad } ?? -1
        let containerIndex = root.view.subviews.firstIndex { $0 === site.container } ?? -1
        let cursorIndex = root.view.subviews.firstIndex { $0 === root.cursor } ?? -1
        XCTAssertGreaterThan(trackpadIndex, containerIndex)
        XCTAssertGreaterThan(cursorIndex, trackpadIndex)
        XCTAssertEqual(root.cursor.inkSize, CGSize(width: 9, height: 15))
        XCTAssertEqual(root.cursor.pixelScale, 1)
        let initialBounds = site.visibleBounds
        XCTAssertEqual(root.pointer.x, initialBounds.midX, accuracy: 0.01)
        XCTAssertEqual(root.pointer.y, initialBounds.midY, accuracy: 0.01)
        XCTAssertEqual(root.cursor.tipPosition.x, container.minX + root.pointer.x * container.width, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y, container.minY + root.pointer.y * container.height, accuracy: 1)
        let preview = try await web.takeSnapshot(configuration: nil)
        capture("TrackpadControllerIdle", surface: preview)

        root.trackpad.setControllerVisible(true)
        root.trackpad.cancel(fold: true)
        let movePad = try XCTUnwrap(findView(ThumbMovePad.self, id: "trackpadMovePad", in: root.trackpad))
        let expandButton = try XCTUnwrap(findView(UIButton.self, id: "trackpadControllerExpand", in: root.trackpad))
        XCTAssertGreaterThanOrEqual(movePad.bounds.width, 48)
        XCTAssertGreaterThanOrEqual(movePad.bounds.height, 48)
        XCTAssertGreaterThanOrEqual(expandButton.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(expandButton.bounds.height, 44)
        XCTAssertTrue(root.trackpad.bounds.contains(root.trackpad.controllerFrame))
        XCTAssertTrue(root.trackpad.bounds.contains(root.trackpad.occupiedControlFrame))
        XCTAssertTrue(root.trackpad.capsuleFrame.contains(root.trackpad.movementPadFrame))
        XCTAssertTrue(root.trackpad.capsuleFrame.contains(root.trackpad.expandButtonFrame))
        let pointerLocal = CGPoint(x: root.pointer.x * container.width,
                                   y: root.pointer.y * container.height)
        XCTAssertEqual(root.trackpad.capsuleFrame.midX, pointerLocal.x + 71, accuracy: 1)
        XCTAssertEqual(root.trackpad.capsuleFrame.midY, pointerLocal.y + 53, accuracy: 1)
        XCTAssertEqual(root.trackpad.capsuleFrame.minX - pointerLocal.x, 13, accuracy: 1)
        XCTAssertEqual(root.trackpad.capsuleFrame.minY - pointerLocal.y, 17, accuracy: 1)
        let pointerInController = root.trackpad.convert(root.cursor.tipPosition, from: root.view)
        XCTAssertFalse(root.trackpad.controllerFrame.contains(pointerInController))

        let pointerBeforeMove = root.pointer
        let tipBeforeMove = root.cursor.tipPosition
        let controllerBeforeMove = root.trackpad.controllerFrame
        let beforeMoveEvents = await stableEventCount(web)
        root.trackpad.simulateRelative(delta: CGPoint(x: 4, y: 2), timestamp: ProcessInfo.processInfo.systemUptime)
        let moved = await waitUntil(3) {
            abs(root.pointer.x - pointerBeforeMove.x) > 0.0005 ||
                abs(root.pointer.y - pointerBeforeMove.y) > 0.0005
        }
        XCTAssertTrue(moved)
        let movedEvents = await waitUntil(3) {
            let events = try await self.inputEvents(web)
            return events.count > beforeMoveEvents &&
                events.last(where: { ($0["type"] as? String) == "mousemove" }) != nil
        }
        XCTAssertTrue(movedEvents)
        XCTAssertFalse(root.cursor.isHidden)
        XCTAssertEqual(root.cursor.tipPosition.x,
                       container.minX + root.pointer.x * container.width, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y,
                       container.minY + root.pointer.y * container.height, accuracy: 1)
        XCTAssertEqual(root.trackpad.controllerFrame.minX - controllerBeforeMove.minX,
                       root.cursor.tipPosition.x - tipBeforeMove.x, accuracy: 1)
        XCTAssertEqual(root.trackpad.controllerFrame.minY - controllerBeforeMove.minY,
                       root.cursor.tipPosition.y - tipBeforeMove.y, accuracy: 1)

        let pointerBeforeDrag = root.pointer
        let tipBeforeDrag = root.cursor.tipPosition
        let controllerBeforeDrag = root.trackpad.controllerFrame
        root.trackpad.simulateControllerDrag(delta: CGPoint(x: 30, y: 12),
                                             timestamp: ProcessInfo.processInfo.systemUptime)
        XCTAssertEqual(root.cursor.tipPosition.x - tipBeforeDrag.x, 30, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y - tipBeforeDrag.y, 12, accuracy: 1)
        XCTAssertGreaterThan(root.pointer.x, pointerBeforeDrag.x)
        XCTAssertEqual(root.trackpad.controllerFrame.minX - controllerBeforeDrag.minX,
                       root.cursor.tipPosition.x - tipBeforeDrag.x, accuracy: 1)
        XCTAssertEqual(root.trackpad.controllerFrame.minY - controllerBeforeDrag.minY,
                       root.cursor.tipPosition.y - tipBeforeDrag.y, accuracy: 1)
        XCTAssertFalse(root.trackpad.controllerFrame.contains(
            root.trackpad.convert(root.cursor.tipPosition, from: root.view)))

        let layout = try XCTUnwrap(site.desktopPresentation)
        let pointerForClick = root.pointer
        let before = await stableEventCount(web)
        root.trackpad.handleTap(double: false)
        let fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: mappedClientPoint(root: root, site: site, layout: layout))
        XCTAssertEqual(root.pointer.x, pointerForClick.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, pointerForClick.y, accuracy: 0.0001)

        let beforeDouble = await stableEventCount(web)
        root.trackpad.handleTap(double: true)
        let doubleSeen = await waitUntil(3) {
            let events = try await self.inputEvents(web)
            let freshEvents = Array(events.dropFirst(beforeDouble))
            return freshEvents.filter { ($0["type"] as? String) == "mousedown" }.count == 2 &&
                freshEvents.filter { ($0["type"] as? String) == "mouseup" }.count == 2
        }
        XCTAssertTrue(doubleSeen)

        root.centerPointer()
        let centeredPointer = root.pointer
        let capsuleBeforeExpand = root.trackpad.capsuleFrame
        root.trackpad.toggleExpanded()
        XCTAssertTrue(root.trackpad.expanded)
        root.view.layoutIfNeeded()
        XCTAssertEqual(root.pointer.x, centeredPointer.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, centeredPointer.y, accuracy: 0.0001)
        XCTAssertEqual(root.trackpad.capsuleFrame, capsuleBeforeExpand)
        capture("TrackpadControllerExpanded", surface: preview)
        XCTAssertTrue(root.trackpad.bounds.contains(root.trackpad.controllerFrame))
        XCTAssertGreaterThanOrEqual(root.trackpad.pillFrame.minY, root.trackpad.capsuleFrame.maxY - 1)
        XCTAssertLessThanOrEqual(abs(root.trackpad.pillFrame.midX - root.trackpad.capsuleFrame.midX), 1)
        let leftButton = try XCTUnwrap(findView(TrackpadControlButton.self, id: "trackpadLeft",
                                                in: root.trackpad))
        let rightButton = try XCTUnwrap(findView(TrackpadControlButton.self, id: "trackpadRight",
                                                 in: root.trackpad))
        let scrollPad = try XCTUnwrap(findView(ThumbScrollPad.self, id: "trackpadScrollPad",
                                               in: root.trackpad))
        for control in [leftButton, rightButton, scrollPad] {
            XCTAssertGreaterThanOrEqual(control.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(control.bounds.height, 44)
            XCTAssertTrue(root.trackpad.controllerFrame.contains(
                root.trackpad.convert(control.bounds, from: control)))
        }
        XCTAssertTrue(root.trackpad.pillFrame.contains(root.trackpad.leftControlFrame))
        XCTAssertTrue(root.trackpad.pillFrame.contains(root.trackpad.rightControlFrame))
        XCTAssertTrue(root.trackpad.pillFrame.contains(root.trackpad.scrollControlFrame))

        let beforeLong = root.pointer
        let longControllerBefore = root.trackpad.controllerFrame
        let longCenter = CGPoint(x: root.trackpad.movementPadFrame.midX,
                                 y: root.trackpad.movementPadFrame.midY)
        root.trackpad.beginLongPress(at: longCenter)
        XCTAssertTrue(root.trackpad.heldButtons.contains(0))
        let longMoved = await waitUntil(2) {
            let events = try await self.inputEvents(web)
            return events.contains { ($0["type"] as? String) == "mousedown" }
        }
        XCTAssertTrue(longMoved)
        root.trackpad.moveLongPress(to: CGPoint(x: longCenter.x + 30, y: longCenter.y + 10),
                                    timestamp: ProcessInfo.processInfo.systemUptime)
        XCTAssertNotEqual(root.pointer.x, beforeLong.x)
        XCTAssertNotEqual(root.pointer.y, beforeLong.y)
        XCTAssertGreaterThan(root.trackpad.controllerFrame.minX, longControllerBefore.minX)
        XCTAssertGreaterThan(root.trackpad.controllerFrame.minY, longControllerBefore.minY)
        XCTAssertTrue(root.trackpad.bounds.contains(root.trackpad.controllerFrame))
        root.trackpad.endLongPress()
        XCTAssertFalse(root.trackpad.heldButtons.contains(0))
        let longReleased = await waitUntil(3) {
            let events = try await self.inputEvents(web)
            return events.last(where: { ($0["type"] as? String) == "mouseup" }) != nil
        }
        XCTAssertTrue(longReleased)
        root.trackpad.cancel(fold: true)
        XCTAssertFalse(root.trackpad.expanded)

        let beforeWheel = await stableEventCount(web)
        root.trackpad.beginScroll(at: 10)
        let scrollNow = ProcessInfo.processInfo.systemUptime
        root.trackpad.moveScroll(to: 190)
        root.trackpad.tickScroll(now: scrollNow + 0.05)
        let wheelSeen = await waitUntil(3) {
            let events = try await self.inputEvents(web)
            return Array(events.dropFirst(beforeWheel)).contains { ($0["type"] as? String) == "wheel" }
        }
        XCTAssertTrue(wheelSeen)
        root.trackpad.endScroll()
        XCTAssertFalse(root.trackpad.isScrollActive)

        root.floating.setExpanded(true, animated: false)
        root.view.layoutIfNeeded()
        let moreButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMore", in: root.floating))
        moreButton.sendActions(for: .touchUpInside)
        let menuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(menuShown)
        let menu = try XCTUnwrap(root.presentedViewController as? MoreMenuController)
        XCTAssertNil(findView(UIButton.self, id: "liveMore-trackpad", in: menu.view))
        XCTAssertNotNil(findView(UIButton.self, id: "liveMore-tools", in: menu.view))
        XCTAssertNil(findView(UIButton.self, id: "liveMore-keyboard", in: menu.view))
        XCTAssertNil(findView(UIButton.self, id: "liveMore-full", in: menu.view))
        XCTAssertNil(findView(UIButton.self, id: "liveMore-lock", in: menu.view))
        XCTAssertNotNil(findView(UIButton.self, id: "liveMore-lockedGuide", in: menu.view))
        root.dismiss(animated: false)
        _ = await waitUntil(2) { root.presentedViewController == nil }

        let directLayout = try XCTUnwrap(site.desktopPresentation)
        root.toggleDirectTouch()
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        let directPoint = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: directLayout,
                                                        requireOverlayHit: true))
        let beforeDirect = await stableEventCount(web)
        let rootDirect = site.container.convert(directPoint, to: root.view)
        let overlayHit = root.view.hitTest(rootDirect, with: nil)
        XCTAssertTrue(overlayHit === site.overlay)
        site.overlay.onSingleTap?(directPoint)
        let directFresh = await waitSingleClick(web, since: beforeDirect)
        assertSingleClick(directFresh, at: directLayout.inverseHost(directPoint))
        XCTAssertEqual(root.pointer.x, directPoint.x / site.container.bounds.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, directPoint.y / site.container.bounds.height, accuracy: 0.002)
        XCTAssertTrue(root.cursor.isHidden)
        root.toggleDirectTouch()
        XCTAssertFalse(root.trackpad.isHidden)
        XCTAssertFalse(root.cursor.isHidden)

        let defaults = UserDefaults.standard
        let savedLoupe = defaults.object(forKey: "trackpadLoupe")
        defaults.set(true, forKey: "trackpadLoupe")
        defer {
            if let savedLoupe { defaults.set(savedLoupe, forKey: "trackpadLoupe") }
            else { defaults.removeObject(forKey: "trackpadLoupe") }
        }
        root.refresh()
        let loupeCenter = CGPoint(
            x: root.pointer.x * site.container.bounds.width,
            y: root.pointer.y * site.container.bounds.height)
        root.trackpad.beginLongPress(at: loupeCenter)
        let loupeShown = await waitUntil(5) { root.trackpad.isLoupeVisible && root.trackpad.loupeImage != nil }
        if loupeShown {
            XCTAssertTrue(root.trackpad.visibleDesktopFrame
                .insetBy(dx: 2, dy: 2).contains(root.trackpad.loupeFrame))
            root.view.layoutIfNeeded()
            capture("TrackpadLongPressLoupe", surface: preview)
        }
        root.trackpad.endLongPress()
        XCTAssertFalse(root.trackpad.isLoupeVisible)
    }

    func testLetterboxedCanvasNativeCursorClipping() async throws {
        let root = try desktop()
        root.stop()
        root.start(true, desktopOverride: true)
        defer { root.stop(); root.view.layoutIfNeeded() }
        let site = try XCTUnwrap(root.console)
        let web = try await loaded(site)
        root.view.layoutIfNeeded()
        root.toggleDirectTouch()
        let baseShown = await waitUntil { !root.cursor.isHidden && !root.trackpad.isHidden }
        XCTAssertTrue(baseShown)
        let baseInk = root.cursor.inkSize
        XCTAssertEqual(baseInk, CGSize(width: 9, height: 15))
        try await installInputFixture(web, fullBleed: false)
        _ = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            c.width = 2560; c.height = 1440;
            c.style.position = 'fixed';
            c.style.left = '-40px'; c.style.top = '90px';
            c.style.width = '500px'; c.style.height = '500px';
            c.style.objectFit = 'contain';
            window.dispatchEvent(new Event('scroll'));
            'ok';
        })()
        """)
        let size = try await viewportSize(web)
        let updated = await waitUntil {
            site.sourceSize == CGSize(width: 2560, height: 1440) &&
                abs(site.fullBounds.width - 500 / size.width) < 0.01 &&
                site.visibleBounds.width > 0.5
        }
        XCTAssertTrue(updated)
        root.view.layoutIfNeeded()
        let container = try XCTUnwrap(root.console?.container.frame)
        let bounds = site.visibleBounds
        let source = try XCTUnwrap(site.sourceSize)
        XCTAssertEqual(source.width, 2560)
        XCTAssertEqual(source.height, 1440)
        let desktop = CGRect(x: container.minX + bounds.minX * container.width,
                             y: container.minY + bounds.minY * container.height,
                             width: bounds.width * container.width,
                             height: bounds.height * container.height)
        XCTAssertEqual(desktop.width, container.width, accuracy: 2)
        XCTAssertEqual(desktop.height, 281.25 / size.height * container.height, accuracy: 2)
        let cursorShown = await waitUntil { !root.cursor.isHidden }
        XCTAssertTrue(cursorShown)
        XCTAssertEqual(root.cursor.frame.minX, desktop.minX, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.width, desktop.width, accuracy: 1)
        XCTAssertEqual(root.cursor.pixelScale, 1)
        XCTAssertEqual(root.cursor.inkSize.width, 9, accuracy: 0.02)
        XCTAssertEqual(root.cursor.inkSize.height, 15, accuracy: 0.02)
        XCTAssertEqual(root.cursor.tipPosition.x,
                       container.minX + root.pointer.x * container.width, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y,
                       container.minY + root.pointer.y * container.height, accuracy: 1)
        root.trackpad.simulateRelative(delta: CGPoint(x: 6000, y: 6000), timestamp: 0)
        XCTAssertEqual(root.pointer.x, bounds.maxX, accuracy: 0.001)
        XCTAssertEqual(root.pointer.y, bounds.maxY, accuracy: 0.001)
        XCTAssertEqual(root.cursor.tipPosition.x,
                       container.minX + bounds.maxX * container.width, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y,
                       container.minY + bounds.maxY * container.height, accuracy: 1)
        XCTAssertTrue(root.cursor.flippedX)
        XCTAssertTrue(root.cursor.flippedY)
        XCTAssertEqual(root.cursor.inkSize.width, 9, accuracy: 0.02)
        XCTAssertEqual(root.cursor.inkSize.height, 15, accuracy: 0.02)
        XCTAssertEqual(root.cursor.frame.minX, desktop.minX, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.width, desktop.width, accuracy: 1)
        XCTAssertTrue(root.cursor.frame.insetBy(dx: -2, dy: -2)
            .contains(root.cursor.tipPosition))
        let expectedRawRight = Double(min(size.width, 460) - 1)
        let expectedRawBottom = Double(min(size.height, 90 + 250 + 281.25 / 2) - 1)
        let edgeEvents = await waitUntil {
            let events = try await self.inputEvents(web)
            guard let last = events.last(where: { ($0["type"] as? String) == "mousemove" }),
                  let x = (last["x"] as? NSNumber)?.doubleValue,
                  let y = (last["y"] as? NSNumber)?.doubleValue else { return false }
            return abs(x - expectedRawRight) <= 3 && abs(y - expectedRawBottom) <= 3
        }
        XCTAssertTrue(edgeEvents)
    }

    func testSimulatorPinchZoomAndPanKeepsCursorAlignedWithDesktop() async throws {
        let root = try desktop()
        root.stop()
        root.start(true, desktopOverride: true)
        defer { root.stop(); root.view.layoutIfNeeded() }
        let site = try XCTUnwrap(root.console)
        let web = try await loaded(site)
        root.view.layoutIfNeeded()
        root.toggleDirectTouch()
        let baseShown = await waitUntil { !root.cursor.isHidden && !root.trackpad.isHidden }
        XCTAssertTrue(baseShown)
        let fixture = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            if (!c) return 'missing';
            function layout() {
                const w = innerWidth;
                const h = w * 9 / 16;
                c.style.setProperty('position', 'fixed', 'important');
                c.style.setProperty('left', '0', 'important');
                c.style.setProperty('top', ((innerHeight - h) / 2) + 'px', 'important');
                c.style.setProperty('width', w + 'px', 'important');
                c.style.setProperty('height', h + 'px', 'important');
                c.width = 1920; c.height = 1080;
                const ctx = c.getContext('2d');
                ctx.setTransform(1, 0, 0, 1, 0, 0);
                ctx.fillStyle = '#0b5e67';
                ctx.fillRect(0, 0, c.width, c.height);
            }
            layout();
            addEventListener('resize', layout);
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """) as? String
        XCTAssertEqual(fixture, "ok")
        let rawBase = try await web.evaluateJavaScript("""
        JSON.stringify((() => {
            const c = document.querySelector('#stream-canvas');
            const r = c.getBoundingClientRect();
            const vv = window.visualViewport;
            return {left:r.left, top:r.top, width:r.width, height:r.height,
                    vpWidth: vv ? vv.width : innerWidth, vpHeight: vv ? vv.height : innerHeight};
        })())
        """) as? String ?? "{}"
        let base = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rawBase.utf8)) as? [String: Any])
        func baseNumber(_ key: String) -> CGFloat {
            CGFloat((base[key] as? NSNumber)?.doubleValue ?? -1)
        }
        let baseLeft = baseNumber("left")
        let baseTop = baseNumber("top")
        let baseWidth = baseNumber("width")
        let baseHeight = baseNumber("height")
        let baseViewportWidth = baseNumber("vpWidth")
        let baseViewportHeight = baseNumber("vpHeight")
        XCTAssertGreaterThan(baseWidth, 200)
        XCTAssertGreaterThan(baseHeight, 100)
        XCTAssertGreaterThan(baseViewportHeight, baseHeight)
        let fixtureReady = await waitUntil(10) {
            site.sourceSize == CGSize(width: 1920, height: 1080) &&
                abs(site.fullBounds.width * baseViewportWidth - baseWidth) < 2 &&
                abs(site.fullBounds.height * baseViewportHeight - baseHeight) < 2
        }
        XCTAssertTrue(fixtureReady)
        XCTAssertEqual(site.visibleBounds.minX, baseLeft / baseViewportWidth, accuracy: 0.01)
        XCTAssertEqual(site.visibleBounds.minY, baseTop / baseViewportHeight, accuracy: 0.01)
        try await Task.sleep(nanoseconds: 300_000_000)
        root.view.layoutIfNeeded()
        let container = try XCTUnwrap(root.console?.container.frame)
        let scroll = web.scrollView
        let initialScrollZoom = scroll.zoomScale
        let initialScrollOffset = scroll.contentOffset
        let rawBounds = CGRect(x: baseLeft / baseViewportWidth, y: baseTop / baseViewportHeight,
                               width: baseWidth / baseViewportWidth, height: baseHeight / baseViewportHeight)
        XCTAssertEqual(rawBounds.width, 1, accuracy: 0.01)
        let fittedHeight = min(container.width * 9 / 16, container.height)
        let requestedZoom: CGFloat = 1.5
        let pinchCenter = CGPoint(x: container.width / 2, y: container.height / 2)
        root.trackpad.simulatePinchBegan(at: pinchCenter)
        root.trackpad.simulatePinchChanged(scale: requestedZoom, at: pinchCenter)
        root.trackpad.simulatePinchEnded()
        let zoomApplied = await waitUntil(5) {
            abs((site.desktopPresentation?.zoom ?? 0) - requestedZoom) < 0.001
        }
        XCTAssertTrue(zoomApplied)
        let zoomed = try XCTUnwrap(site.desktopPresentation)
        XCTAssertEqual(zoomed.zoom, requestedZoom, accuracy: 0.001)
        XCTAssertEqual(zoomed.effectivePan.x, 0, accuracy: 0.5)
        XCTAssertEqual(zoomed.effectivePan.y, 0, accuracy: 0.01)
        XCTAssertEqual(zoomed.displayedSize.width, fittedHeight * requestedZoom * 16 / 9, accuracy: 1)
        XCTAssertEqual(zoomed.displayedSize.height, fittedHeight * requestedZoom, accuracy: 1)
        XCTAssertEqual(zoomed.displayedRect.midY, container.height / 2, accuracy: 0.5)
        XCTAssertGreaterThan(zoomed.panLimit.x, 1)
        let panDelta = zoomed.panLimit.x * 0.5
        root.trackpad.simulatePanBegan()
        root.trackpad.simulatePanChanged(CGPoint(x: panDelta, y: 0))
        root.trackpad.simulatePanEnded()
        let panApplied = await waitUntil(5) {
            abs((site.desktopPresentation?.effectivePan.x ?? 0) - panDelta) < 0.5
        }
        XCTAssertTrue(panApplied)
        let expected = DesktopPresentation(rawBounds: rawBounds, viewSize: container.size,
                                           zoom: requestedZoom, pan: CGPoint(x: panDelta, y: 0))
        let panned = try XCTUnwrap(site.desktopPresentation)
        XCTAssertEqual(panned.zoom, expected.zoom, accuracy: 0.001)
        XCTAssertEqual(panned.effectivePan.x, panDelta, accuracy: 0.5)
        XCTAssertEqual(panned.effectivePan.y, 0, accuracy: 0.01)
        XCTAssertEqual(panned.displayedRect.midY, container.height / 2, accuracy: 0.5)
        XCTAssertEqual(panned.displayedSize.height, fittedHeight * requestedZoom, accuracy: 1)
        XCTAssertEqual(site.visibleBounds.minX, expected.normalizedBounds.minX, accuracy: 0.002)
        XCTAssertEqual(site.visibleBounds.minY, expected.normalizedBounds.minY, accuracy: 0.002)
        XCTAssertEqual(site.visibleBounds.width, expected.normalizedBounds.width, accuracy: 0.002)
        XCTAssertEqual(site.visibleBounds.height, expected.normalizedBounds.height, accuracy: 0.002)
        let expectedClipRoot = CGRect(x: container.minX + expected.clippedRect.minX,
                                      y: container.minY + expected.clippedRect.minY,
                                      width: expected.clippedRect.width,
                                      height: expected.clippedRect.height)
        let aligned = await waitUntil(5) {
            guard site.ready, !root.cursor.isHidden, !root.trackpad.isHidden else { return false }
            let clip = root.cursor.frame
            return abs(clip.minX - expectedClipRoot.minX) < 2 && abs(clip.minY - expectedClipRoot.minY) < 2 &&
                abs(clip.width - expectedClipRoot.width) < 2 && abs(clip.height - expectedClipRoot.height) < 2
        }
        XCTAssertTrue(aligned)
        XCTAssertEqual(root.cursor.frame.minX, expectedClipRoot.minX, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.minY, expectedClipRoot.minY, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.width, expectedClipRoot.width, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.height, expectedClipRoot.height, accuracy: 2)
        let bounds = site.visibleBounds
        root.trackpad.simulateRelative(delta: CGPoint(x: 8000, y: 8000), timestamp: 0)
        XCTAssertTrue(site.ready)
        XCTAssertEqual(root.pointer.x, bounds.maxX, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, bounds.maxY, accuracy: 0.002)
        let maxTip = CGPoint(x: container.minX + root.pointer.x * container.width,
                             y: container.minY + root.pointer.y * container.height)
        XCTAssertEqual(root.cursor.tipPosition.x, maxTip.x, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y, maxTip.y, accuracy: 1)
        XCTAssertTrue(root.cursor.frame.insetBy(dx: -2, dy: -2).contains(root.cursor.tipPosition))
        root.trackpad.simulateRelative(delta: CGPoint(x: -16000, y: -16000), timestamp: 0.05)
        XCTAssertEqual(root.pointer.x, bounds.minX, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, bounds.minY, accuracy: 0.002)
        let minTip = CGPoint(x: container.minX + root.pointer.x * container.width,
                             y: container.minY + root.pointer.y * container.height)
        XCTAssertEqual(root.cursor.tipPosition.x, minTip.x, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y, minTip.y, accuracy: 1)
        XCTAssertTrue(root.cursor.frame.insetBy(dx: -2, dy: -2).contains(root.cursor.tipPosition))
        XCTAssertEqual(root.cursor.frame.minX, expectedClipRoot.minX, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.minY, expectedClipRoot.minY, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.width, expectedClipRoot.width, accuracy: 2)
        XCTAssertEqual(root.cursor.frame.height, expectedClipRoot.height, accuracy: 2)
        XCTAssertEqual(scroll.zoomScale, initialScrollZoom, accuracy: 0.001)
        XCTAssertEqual(scroll.contentOffset.x, initialScrollOffset.x, accuracy: 0.5)
        XCTAssertEqual(scroll.contentOffset.y, initialScrollOffset.y, accuracy: 0.5)
    }

    func testOptInLiveDesktopPresentationZoomMaskInverseAndRecovery() async throws {
        let root = try desktop()
        root.stop()
        let site = Console(practice: true, desktopOverride: true)
        site.container.frame = CGRect(x: 0, y: 0, width: 402, height: 600)
        root.view.addSubview(site.container)
        root.view.layoutIfNeeded()
        site.containerDidResize()
        site.open()
        defer {
            site.close()
            root.view.layoutIfNeeded()
            root.stop()
        }
        let web = try await loaded(site)
        XCTAssertTrue(site.isDesktopActive)
        XCTAssertTrue(site.container.clipsToBounds)
        XCTAssertEqual(site.container.backgroundColor, .black)
        let fixture = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            function layout() {
                c.style.setProperty('position', 'fixed', 'important');
                c.style.setProperty('left', '20px', 'important');
                c.style.setProperty('top', '100px', 'important');
                c.style.setProperty('width', '200px', 'important');
                c.style.setProperty('height', '112.5px', 'important');
                c.width = 1920; c.height = 1080;
                const ctx = c.getContext('2d');
                ctx.setTransform(1, 0, 0, 1, 0, 0);
                ctx.fillStyle = '#0b5e67';
                ctx.fillRect(0, 0, c.width, c.height);
            }
            layout();
            addEventListener('resize', layout);
            window.__inputEvents = [];
            for (const t of ['mousedown', 'mousemove', 'mouseup', 'wheel']) {
                document.querySelector('#stream-box').addEventListener(t, e => {
                    window.__inputEvents.push({type:t, button:e.button, buttons:e.buttons,
                        x:e.clientX, y:e.clientY, deltaY:e.deltaY});
                }, true);
            }
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """) as? String
        XCTAssertEqual(fixture, "ok")
        let expectedMinY: CGFloat = 186.9375 / 600
        let expectedHeight: CGFloat = 226.125 / 600
        let rotatedMinY: CGFloat = 32.25 / 402
        let rotatedHeight: CGFloat = 337.5 / 402
        let fitted = await waitUntil(10) {
            site.isDesktopActive &&
                abs(site.visibleBounds.minX) < 0.002 &&
                abs(site.visibleBounds.width - 1) < 0.002 &&
                abs(site.visibleBounds.minY - expectedMinY) < 0.002 &&
                abs(site.visibleBounds.height - expectedHeight) < 0.002
        }
        XCTAssertTrue(fitted)
        let layout = try XCTUnwrap(site.desktopPresentation)
        XCTAssertEqual(layout.rawRect.minX, 20, accuracy: 0.01)
        XCTAssertEqual(layout.rawRect.minY, 100, accuracy: 0.01)
        XCTAssertEqual(layout.rawRect.width, 200, accuracy: 0.01)
        XCTAssertEqual(layout.rawRect.height, 112.5, accuracy: 0.01)
        XCTAssertEqual(layout.displayScale, 2.01, accuracy: 0.001)
        XCTAssertEqual(site.stage.transform.a, layout.displayScale, accuracy: 0.001)
        XCTAssertEqual(site.stage.center.x, layout.hostCenter.x, accuracy: 0.01)
        XCTAssertEqual(site.stage.center.y, layout.hostCenter.y, accuracy: 0.01)
        let mask = try XCTUnwrap(site.stage.layer.mask)
        XCTAssertEqual(mask.frame.minX, 20, accuracy: 0.01)
        XCTAssertEqual(mask.frame.minY, 100, accuracy: 0.01)
        XCTAssertEqual(mask.frame.width, 200, accuracy: 0.01)
        XCTAssertEqual(mask.frame.height, 112.5, accuracy: 0.01)
        XCTAssertFalse(site.overlay.isHidden)
        XCTAssertTrue(site.overlay.isUserInteractionEnabled)
        XCTAssertEqual(site.overlay.frame, site.container.bounds)
        XCTAssertTrue(site.container.hitTest(CGPoint(x: 201, y: 300), with: nil) === site.overlay)
        root.view.layoutIfNeeded()
        site.container.layoutIfNeeded()
        let captured = UIGraphicsImageRenderer(bounds: site.container.bounds).image { _ in
            site.container.drawHierarchy(in: site.container.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: captured)
        attachment.name = "DesktopPresentationMasked"
        attachment.lifetime = .keepAlways
        add(attachment)

        site.applyDesktopView(zoom: 4, pan: CGPoint(x: 9999, y: -9999))
        let zoomed = try XCTUnwrap(site.desktopPresentation)
        XCTAssertEqual(zoomed.zoom, 4, accuracy: 0.001)
        XCTAssertEqual(zoomed.effectivePan.x, zoomed.panLimit.x, accuracy: 0.01)
        XCTAssertEqual(zoomed.effectivePan.y, -zoomed.panLimit.y, accuracy: 0.01)
        XCTAssertEqual(site.visibleBounds.minX, 0, accuracy: 0.001)
        XCTAssertEqual(site.visibleBounds.minY, 0, accuracy: 0.001)
        XCTAssertEqual(site.visibleBounds.width, 1, accuracy: 0.001)
        XCTAssertEqual(site.visibleBounds.height, 1, accuracy: 0.001)
        XCTAssertEqual(site.stage.transform.a, zoomed.displayScale, accuracy: 0.001)
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 402, y: 0),
                       CGPoint(x: 402, y: 600), CGPoint(x: 0, y: 600)] {
            let expected = zoomed.inverseHost(corner)
            XCTAssertTrue(zoomed.rawRect.insetBy(dx: -0.5, dy: -0.5).contains(expected))
            let existingEvents = try await inputEvents(web)
            let before = existingEvents.count
            site.send(Command(op: "point", x: corner.x / 402, y: corner.y / 600))
            let mapped = await waitUntil(4) {
                let events = try await self.inputEvents(web)
                guard events.count > before,
                      let last = events.last(where: { ($0["type"] as? String) == "mousemove" }),
                      let x = (last["x"] as? NSNumber)?.doubleValue,
                      let y = (last["y"] as? NSNumber)?.doubleValue else { return false }
                return abs(x - Double(expected.x)) < 2 && abs(y - Double(expected.y)) < 2
            }
            XCTAssertTrue(mapped, "corner \(corner) expected \(expected)")
        }
        site.resetViewing()
        let reset = await waitUntil(4) {
            site.desktopPresentation?.zoom == 1 &&
                abs(site.visibleBounds.minY - expectedMinY) < 0.002
        }
        XCTAssertTrue(reset)
        XCTAssertEqual(web.scrollView.zoomScale, 1, accuracy: 0.01)
        XCTAssertEqual(web.scrollView.contentOffset.x, 0, accuracy: 0.5)
        XCTAssertEqual(web.scrollView.contentOffset.y, 0, accuracy: 0.5)
        site.container.frame = CGRect(x: 0, y: 0, width: 600, height: 402)
        root.view.layoutIfNeeded()
        site.containerDidResize()
        let rotated = await waitUntil(10) {
            guard let layout = site.desktopPresentation else { return false }
            return abs(layout.viewSize.width - 600) < 0.5 && abs(layout.viewSize.height - 402) < 0.5 &&
                abs(layout.rawRect.width - 200) < 1 && abs(layout.rawRect.height - 112.5) < 1 &&
                abs(site.stage.transform.a - 3) < 0.02 &&
                abs(site.visibleBounds.minY - rotatedMinY) < 0.005 &&
                abs(site.visibleBounds.height - rotatedHeight) < 0.005
        }
        XCTAssertTrue(rotated)
        let rotatedMask = try XCTUnwrap(site.stage.layer.mask).frame
        XCTAssertEqual(rotatedMask.minX, 20, accuracy: 0.5)
        XCTAssertEqual(rotatedMask.minY, 100, accuracy: 0.5)
        XCTAssertEqual(rotatedMask.width, 200, accuracy: 0.5)
        XCTAssertEqual(rotatedMask.height, 112.5, accuracy: 0.5)
        site.applyDesktopView(zoom: 3, pan: .zero)
        _ = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            c.style.setProperty('display', 'none', 'important');
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """)
        let lost = await waitUntil(4) { !site.isDesktopActive && !site.ready }
        XCTAssertTrue(lost)
        XCTAssertTrue(site.overlay.isHidden)
        XCTAssertFalse(site.overlay.isUserInteractionEnabled)
        XCTAssertNil(site.stage.layer.mask)
        XCTAssertTrue(site.stage.transform.isIdentity)
        let scroll = web.scrollView
        scroll.setZoomScale(1.2, animated: false)
        scroll.setContentOffset(CGPoint(x: 30, y: 40), animated: false)
        site.resetViewing()
        let pageReset = await waitUntil(4) {
            abs(scroll.zoomScale - 1) < 0.01 && abs(scroll.contentOffset.x) < 0.5 && abs(scroll.contentOffset.y) < 0.5
        }
        XCTAssertTrue(pageReset)
        _ = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            c.style.removeProperty('display');
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """)
        let recovered = await waitUntil(10) {
            site.isDesktopActive && site.ready && !site.overlay.isHidden &&
                site.desktopPresentation?.zoom == 1 &&
                abs(site.visibleBounds.height - rotatedHeight) < 0.005
        }
        XCTAssertTrue(recovered)
        XCTAssertNotNil(site.stage.layer.mask)
    }

    func testDirectTouchRoutesLiveDesktopWithZoomTrimAndBlockedInputs() async throws {
        let (root, site, web, layout) = try await startLivePracticeDesktop(fullBleed: false)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        XCTAssertTrue(root.menu.isHidden)
        XCTAssertTrue(root.exit.isHidden)
        let containerSize = site.container.bounds.size

        let point = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: layout,
                                                  requireOverlayHit: true))
        let rootPoint = site.container.convert(point, to: root.view)
        XCTAssertTrue(root.view.hitTest(rootPoint, with: nil) === site.overlay)
        var before = await stableEventCount(web)
        site.overlay.onSingleTap?(point)
        var fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: layout.inverseHost(point))
        XCTAssertEqual(root.pointer.x, point.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, point.y / containerSize.height, accuracy: 0.002)
        XCTAssertTrue(root.cursor.isHidden)
        XCTAssertNil(root.presentedViewController)

        let repeatedHit = try XCTUnwrap(root.view.hitTest(rootPoint, with: nil) as? DesktopTouchOverlay)
        before = await stableEventCount(web)
        repeatedHit.onSingleTap?(point)
        fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: layout.inverseHost(point))

        site.applyDesktopView(zoom: 4, pan: CGPoint(x: 9999, y: -9999))
        let zoomed = try XCTUnwrap(site.desktopPresentation)
        let zoomPoint = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: zoomed,
                                                      requireOverlayHit: true))
        before = await stableEventCount(web)
        site.overlay.onSingleTap?(zoomPoint)
        fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: zoomed.inverseHost(zoomPoint))
        let afterZoom = try XCTUnwrap(site.desktopPresentation)
        XCTAssertEqual(afterZoom.zoom, zoomed.zoom, accuracy: 0.001)
        XCTAssertEqual(afterZoom.effectivePan.x, zoomed.effectivePan.x, accuracy: 0.01)
        XCTAssertEqual(afterZoom.effectivePan.y, zoomed.effectivePan.y, accuracy: 0.01)
        XCTAssertEqual(root.pointer.x, zoomPoint.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, zoomPoint.y / containerSize.height, accuracy: 0.002)

        let restore = try XCTUnwrap(findView(UIButton.self, id: "liveRestoreFit", in: root.pointerTools))
        XCTAssertFalse(restore.isHidden)
        let hostBeforeFit = afterZoom.inverseHost(zoomPoint)
        restore.sendActions(for: .touchUpInside)
        let fitted = try XCTUnwrap(site.desktopPresentation)
        XCTAssertTrue(restore.isHidden)
        XCTAssertEqual(fitted.zoom, 1)
        XCTAssertEqual(fitted.effectivePan, .zero)
        XCTAssertTrue(root.trackpad.isHidden)
        let restoredPoint = CGPoint(x: root.pointer.x * fitted.viewSize.width, y: root.pointer.y * fitted.viewSize.height)
        XCTAssertEqual(fitted.inverseHost(restoredPoint).x, hostBeforeFit.x, accuracy: 0.1)
        XCTAssertEqual(fitted.inverseHost(restoredPoint).y, hostBeforeFit.y, accuracy: 0.1)

        root.centerPointer()
        let reset = await waitUntil(3) {
            guard let current = site.desktopPresentation else { return false }
            return current.zoom == 1 && abs(current.effectivePan.x) < 0.01 && abs(current.effectivePan.y) < 0.01
        }
        XCTAssertTrue(reset)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        let visible = site.visibleBounds
        let trim = CGRect(x: visible.minX + visible.width * 0.25,
                          y: visible.minY + visible.height * 0.25,
                          width: visible.width * 0.5, height: visible.height * 0.5)
        root.applyTrim(trim)
        let trimmedLayout = try XCTUnwrap(site.desktopPresentation)
        let normalized: (CGPoint) -> CGPoint = {
            CGPoint(x: $0.x / containerSize.width, y: $0.y / containerSize.height)
        }
        let outsideTrim = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: trimmedLayout,
            requireOverlayHit: true, accept: { !trim.contains(normalized($0)) }))
        let clickBaseline = await stableClickCount(web)
        let pointerBeforeTrim = root.pointer
        site.overlay.onSingleTap?(outsideTrim)
        XCTAssertEqual(root.pointer.x, pointerBeforeTrim.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, pointerBeforeTrim.y, accuracy: 0.0001)
        let outsideTrimClicks = try await clickEventCount(web)
        XCTAssertEqual(outsideTrimClicks, clickBaseline)
        let insideTrim = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: trimmedLayout,
            requireOverlayHit: true, accept: { trim.contains(normalized($0)) }))
        before = await stableEventCount(web)
        site.overlay.onSingleTap?(insideTrim)
        fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: trimmedLayout.inverseHost(insideTrim))
        XCTAssertEqual(root.pointer.x, insideTrim.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, insideTrim.y / containerSize.height, accuracy: 0.002)
        root.applyTrim(nil)

        root.beginTrim()
        XCTAssertTrue(root.trackpad.isHidden)
        let trimPoint = CGPoint(x: layout.clippedRect.midX, y: layout.clippedRect.midY)
        let pointerBeforeEditor = root.pointer
        site.overlay.onSingleTap?(trimPoint)
        XCTAssertEqual(root.pointer.x, pointerBeforeEditor.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, pointerBeforeEditor.y, accuracy: 0.0001)
        root.applyTrim(nil)
        XCTAssertTrue(root.trackpad.isHidden)

        let currentLiveLayout = try XCTUnwrap(site.desktopPresentation)
        let livePoint = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: currentLiveLayout,
                                                      requireOverlayHit: true))
        root.toggleHardware()
        XCTAssertFalse(root.hardware.isHidden)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.hardware.passesTouchesThrough)
        XCTAssertFalse(root.hardware.point(inside: CGPoint(x: root.hardware.bounds.midX,
                                                           y: root.hardware.bounds.midY), with: nil))
        XCTAssertFalse(root.hardware.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
        XCTAssertTrue(site.overlay.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
        let beforeHardwareTouch = await stableEventCount(web)
        site.overlay.onSingleTap?(livePoint)
        let hardwareFresh = await waitSingleClick(web, since: beforeHardwareTouch)
        assertSingleClick(hardwareFresh, at: currentLiveLayout.inverseHost(livePoint))
        XCTAssertEqual(root.pointer.x, livePoint.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, livePoint.y / containerSize.height, accuracy: 0.002)
        root.toggleHardware()
        XCTAssertTrue(root.hardware.isHidden)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertFalse(site.overlay.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)

        let blackPoint = CGPoint(x: containerSize.width / 2, y: 2)
        let blackRootPoint = site.container.convert(blackPoint, to: root.view)
        XCTAssertTrue(root.view.hitTest(blackRootPoint, with: nil) === site.overlay)
        let pointerBeforeMenu = root.pointer
        let baselineMenu = await stableClickCount(web)
        site.overlay.onSingleTap?(blackPoint)
        let menuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(menuShown)
        XCTAssertEqual(root.pointer.x, pointerBeforeMenu.x, accuracy: 0.0001)
        let menuClicks = try await clickEventCount(web)
        XCTAssertEqual(menuClicks, baselineMenu)
        root.dismiss(animated: false)
        _ = await waitUntil(2) { root.presentedViewController == nil }

        let pointerBeforeLost = root.pointer
        let baselineLost = await stableClickCount(web)
        _ = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            c.style.setProperty('display', 'none', 'important');
            dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """)
        let lost = await waitUntil(4) { !site.isDesktopActive && !site.ready }
        XCTAssertTrue(lost)
        site.overlay.onSingleTap?(blockedPoint)
        XCTAssertEqual(root.pointer.x, pointerBeforeLost.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, pointerBeforeLost.y, accuracy: 0.0001)
        let lostClicks = try await clickEventCount(web)
        XCTAssertEqual(lostClicks, baselineLost)
    }

    func testDirectTouchWithCompactKeyboardPanelKeepsDesktopInteractive() async throws {
        let (root, site, web, _) = try await startLivePracticeDesktop(fullBleed: false)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        site.applyDesktopView(zoom: 3, pan: CGPoint(x: 160, y: 0))
        let zoomed = await waitUntil(3) {
            guard let layout = site.desktopPresentation else { return false }
            return layout.zoom == 3 && abs(layout.effectivePan.x - 160) < 0.5 &&
                abs(layout.effectivePan.y) < 0.5
        }
        XCTAssertTrue(zoomed)
        let taps = (site.overlay.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
        let single = try XCTUnwrap(taps.first { $0.numberOfTapsRequired == 1 && $0.numberOfTouchesRequired == 1 })
        let double = try XCTUnwrap(taps.first { $0.numberOfTapsRequired == 2 })
        let right = try XCTUnwrap(taps.first { $0.numberOfTouchesRequired == 2 })
        XCTAssertTrue(site.overlay.gestureRecognizer(single, shouldRequireFailureOf: double))
        let oldLayout = try XCTUnwrap(site.desktopPresentation)
        let oldPoint = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: oldLayout))
        site.overlay.simulateScrollBegan(at: oldPoint)
        root.keyboard()
        XCTAssertFalse(double.isEnabled)
        XCTAssertTrue(single.isEnabled && right.isEnabled)
        XCTAssertFalse(site.overlay.gestureRecognizer(single, shouldRequireFailureOf: double))
        XCTAssertTrue(root.trackpad.keyboardPresented)
        let opened = await waitUntil(12) {
            guard let keys = root.keyboardPanel, keys.isViewLoaded, keys.view.window != nil,
                  let layout = site.desktopPresentation else { return false }
            let expectedHeight = Keys.compactPanelHeight(for: root.view.bounds.size)
            let frame = keys.view.frame
            let container = site.container.bounds.size
            let usable = root.view.safeAreaLayoutGuide.layoutFrame
            return abs(frame.height - expectedHeight) < 1 &&
                abs(frame.minY - (root.view.bounds.maxY - expectedHeight)) < 1 &&
                abs(frame.maxY - root.view.bounds.maxY) < 0.5 &&
                abs(container.height - (root.view.bounds.maxY - expectedHeight - usable.minY)) < 1 &&
                abs(layout.viewSize.width - container.width) < 0.5 &&
                abs(layout.viewSize.height - container.height) < 0.5 &&
                abs(layout.rawRect.width - 200) < 1 && abs(layout.rawRect.height - 112.5) < 1 &&
                layout.zoom == 3 && abs(layout.effectivePan.x - 160) < 0.5 &&
                site.container.frame.maxY <= frame.minY + 0.5
        }
        XCTAssertTrue(opened)
        let keys = try XCTUnwrap(root.keyboardPanel)
        XCTAssertNil(root.presentedViewController)
        XCTAssertTrue(keys.parent === root)
        let keysFrame = keys.view.frame
        XCTAssertGreaterThan(keysFrame.height, root.view.bounds.height * 0.32)
        XCTAssertLessThan(keysFrame.height, root.view.bounds.height * 0.36)
        let page = try XCTUnwrap(findView(UIButton.self, id: "keyboardPage-0", in: keys.view))
        let strip = page.convert(page.bounds, to: keys.view)
        let space = try XCTUnwrap(findView(UIButton.self, id: "compactKey-空格", in: keys.view))
        XCTAssertEqual(space.convert(space.bounds, to: keys.view).maxY, strip.minY, accuracy: 1)
        if keys.view.safeAreaInsets.bottom >= 14 {
            XCTAssertEqual(keys.view.bounds.maxY - strip.maxY, 14, accuracy: 1)
        }
        XCTAssertEqual(root.hardware.frame, site.container.frame)
        XCTAssertEqual(root.trackpad.frame, site.container.frame)
        XCTAssertEqual(site.container.frame.maxY, keysFrame.minY, accuracy: 1)
        XCTAssertTrue(root.cursor.isHidden)
        XCTAssertTrue(root.trackpad.isHidden)
        let currentLayout = try XCTUnwrap(site.desktopPresentation)
        let desktopPoint = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: currentLayout,
            requireOverlayHit: true))
        let rootPoint = site.container.convert(desktopPoint, to: root.view)
        XCTAssertLessThan(rootPoint.y, keysFrame.minY)
        XCTAssertTrue(root.view.hitTest(rootPoint, with: nil) === site.overlay)
        let keyButton = try XCTUnwrap(findView(UIButton.self, id: "compactKey-q", in: root.view))
        let keyPoint = keyButton.convert(CGPoint(x: keyButton.bounds.midX, y: keyButton.bounds.midY),
                                         to: root.view)
        let keyHit = try XCTUnwrap(root.view.hitTest(keyPoint, with: nil))
        XCTAssertTrue(keyHit.isDescendant(of: keys.view))
        XCTAssertFalse(keyHit === site.overlay)
        captureHierarchy("LiveCompactKeyboard", view: root.view)
        let containerSize = site.container.bounds.size
        _ = try await web.evaluateJavaScript("""
        window.addEventListener('keydown', e => window.__inputEvents.push({type:'keydown', code:e.code}),
                                {capture:true, once:true});
        true
        """)
        let before = await stableEventCount(web)
        site.overlay.onSingleTap?(desktopPoint)
        keyButton.sendActions(for: .touchUpInside)
        let typed = await waitUntil(3) {
            let events = try await self.inputEvents(web)
            return events.dropFirst(before).contains { ($0["code"] as? String) == "KeyQ" }
        }
        XCTAssertTrue(typed)
        let fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: currentLayout.inverseHost(desktopPoint))
        XCTAssertEqual(fresh.compactMap { $0["type"] as? String }.filter { $0 != "mousemove" },
                       ["mousedown", "mouseup", "keydown"])
        XCTAssertEqual(root.pointer.x, desktopPoint.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, desktopPoint.y / containerSize.height, accuracy: 0.002)
        XCTAssertTrue(root.keyboardPanel === keys)
        let pointerBeforeKey = root.pointer
        let clicksBeforeKey = await stableClickCount(web)
        keyButton.sendActions(for: .touchUpInside)
        let clicksAfterKey = await stableClickCount(web)
        XCTAssertEqual(clicksAfterKey, clicksBeforeKey)
        XCTAssertEqual(root.pointer.x, pointerBeforeKey.x, accuracy: 0.0001)
        XCTAssertEqual(root.pointer.y, pointerBeforeKey.y, accuracy: 0.0001)
        let close = try XCTUnwrap(findView(UIButton.self, id: "compactKeyboardClose", in: root.view))
        let beforeDrag = await stableClickCount(web)
        site.overlay.simulateLongPressBegan(at: desktopPoint)
        close.sendActions(for: .touchUpInside)
        let closed = await waitUntil(12) {
            guard root.keyboardPanel == nil, let layout = site.desktopPresentation else { return false }
            let usable = root.view.safeAreaLayoutGuide.layoutFrame
            let container = site.container.bounds.size
            return abs(site.container.frame.height - usable.height) < 1 &&
                abs(site.container.frame.maxY - usable.maxY) < 1 &&
                abs(layout.viewSize.width - container.width) < 0.5 &&
                abs(layout.viewSize.height - container.height) < 0.5 &&
                abs(layout.rawRect.width - 200) < 1 && abs(layout.rawRect.height - 112.5) < 1 &&
                layout.zoom == 3 && abs(layout.effectivePan.x - 160) < 0.5 &&
                abs(layout.effectivePan.y) < 0.5
        }
        XCTAssertTrue(closed)
        XCTAssertTrue(double.isEnabled)
        XCTAssertTrue(site.overlay.gestureRecognizer(single, shouldRequireFailureOf: double))
        XCTAssertFalse(root.trackpad.keyboardPresented)
        let afterDrag = await stableClickCount(web)
        XCTAssertEqual(afterDrag - beforeDrag, 2, "Closing the keyboard must release a held drag exactly once")
        XCTAssertEqual(root.trackpad.frame, site.container.frame)
        XCTAssertEqual(root.hardware.frame, site.container.frame)
        XCTAssertNil(root.presentedViewController)
    }

    func testLockedKeyboardAllowsDesktopTapsBetweenFloatingButtons() async throws {
        let (root, site, _, _) = try await startLivePracticeDesktop(fullBleed: true)
        defer { root.stop() }
        root.keyboard()
        root.toggleLockedDisplay()
        root.view.layoutIfNeeded()
        let rail = root.floating
        let surface = root.lockedSurface
        let allowed = try XCTUnwrap(surface.isPointAllowed)
        let buttons = rail.subviews.compactMap { $0 as? UIButton }.filter { !$0.isHidden }
        for button in buttons {
            XCTAssertFalse(allowed(surface.convert(button.center, from: rail)))
        }
        let layout = try XCTUnwrap(site.desktopPresentation)
        let gaps = stride(from: CGFloat(1), to: rail.bounds.height, by: 1).map {
            CGPoint(x: rail.bounds.maxX - 22, y: $0)
        }
        let gap = try XCTUnwrap(gaps.first { point in
            rail.hitTest(point, with: nil) == nil &&
                layout.contains(site.container.convert(point, from: rail)) &&
                root.view.hitTest(root.view.convert(point, from: rail), with: nil) === surface
        })
        XCTAssertTrue(allowed(surface.convert(gap, from: rail)))
    }

    func testFloatingActionsWrapWhenKeyboardReducesHeight() throws {
        let rail = LiveFloatingControl()
        rail.isHidden = false
        rail.sessionAvailable = true
        rail.setExpanded(true, animated: false)
        for height in [640, 280, 140, 80] {
            let available = CGSize(width: 560, height: CGFloat(height))
            rail.frame = CGRect(origin: .zero, size: rail.expandedSize(in: available))
            rail.layoutIfNeeded()
            XCTAssertLessThanOrEqual(rail.frame.height, available.height)
            let buttons = rail.subviews.compactMap { $0 as? UIButton }.filter { !$0.isHidden }
            XCTAssertEqual(buttons.count, 5)
            XCTAssertNil(findView(UIButton.self, id: "liveFloatingTouch", in: rail))
            for button in buttons {
                XCTAssertTrue(rail.bounds.contains(button.frame))
                XCTAssertEqual(button.bounds.width, 44)
                XCTAssertTrue(rail.hitTest(button.center, with: nil) === button)
                XCTAssertFalse(buttons.contains { $0 !== button && $0.frame.intersects(button.frame) })
            }
        }
        rail.sessionAvailable = false
        let session = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingSession", in: rail))
        XCTAssertTrue(session.isHidden)
        rail.setExpanded(false, animated: false)
        XCTAssertEqual(rail.subviews.filter { !$0.isHidden }.count, 1)
    }

    func testPointerToolsPinRightAndAvoidBottomRail() throws {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 700))
        let tools = PointerTools()
        tools.isHidden = false
        host.addSubview(tools)
        let area = CGRect(x: 20, y: 40, width: 320, height: 600)
        let rail = CGRect(x: area.maxX - 50, y: area.maxY - 50, width: 44, height: 44)
        tools.place(in: area, locked: false, mouseVisible: false, needsFit: false, avoiding: rail)
        tools.layoutIfNeeded()
        let lock = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingLock", in: tools))
        let mouse = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMouse", in: tools))
        let rightX = area.maxX - 28
        XCTAssertEqual(tools.frame, area)
        XCTAssertEqual(tools.convert(lock.center, to: host).x, rightX, accuracy: 0.5)
        XCTAssertEqual(tools.convert(mouse.center, to: host).x, rightX, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 28, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 80, accuracy: 0.5)
        XCTAssertEqual(lock.bounds.size, CGSize(width: 44, height: 44))
        XCTAssertEqual(mouse.bounds.size, CGSize(width: 44, height: 44))

        tools.moveButton(mouse, from: mouse.center.y, by: 120)
        XCTAssertEqual(tools.convert(mouse.center, to: host).x, rightX, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 28, accuracy: 0.5)
        XCTAssertGreaterThan(mouse.center.y, 80)
        tools.resetPositions()
        tools.place(in: area, locked: false, mouseVisible: false, needsFit: false, avoiding: rail)
        XCTAssertEqual(lock.center.y, 28, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 80, accuracy: 0.5)

        let shortArea = CGRect(x: 12, y: 30, width: 300, height: 140)
        let shortRail = CGRect(x: shortArea.maxX - 290, y: shortArea.maxY - 50, width: 284, height: 44)
        tools.place(in: shortArea, locked: false, mouseVisible: false, needsFit: false, avoiding: shortRail)
        tools.layoutIfNeeded()
        let localRailMinY = shortRail.minY - shortArea.minY
        XCTAssertEqual(tools.convert(lock.center, to: host).x, shortArea.maxX - 28, accuracy: 0.5)
        XCTAssertEqual(tools.convert(mouse.center, to: host).x, shortArea.maxX - 28, accuracy: 0.5)
        XCTAssertLessThan(lock.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(lock.frame.minY, 6 - 0.5)
        XCTAssertFalse(lock.frame.intersects(mouse.frame))
        XCTAssertGreaterThan(mouse.frame.minY, lock.frame.maxY)
        XCTAssertLessThanOrEqual(mouse.frame.maxY, localRailMinY - 6 + 0.5)

        let landscapeArea = CGRect(x: 10, y: 20, width: 560, height: 90)
        let landscapeRail = CGRect(x: landscapeArea.maxX - 58 - 236, y: landscapeArea.maxY - 6 - 44,
                                   width: 236, height: 44)
        tools.resetPositions()
        tools.place(in: landscapeArea, locked: false, mouseVisible: false, needsFit: false,
                    avoiding: landscapeRail)
        tools.layoutIfNeeded()
        let localLandscapeRail = landscapeRail.offsetBy(dx: -landscapeArea.minX, dy: -landscapeArea.minY)
        XCTAssertGreaterThan(lock.bounds.width, 32)
        XCTAssertGreaterThan(mouse.bounds.width, 32)
        XCTAssertFalse(lock.frame.intersects(mouse.frame))
        XCTAssertFalse(lock.frame.intersects(localLandscapeRail))
        XCTAssertFalse(mouse.frame.intersects(localLandscapeRail))
    }

    func testPointerToolsFreeDragSnapsRightAndReorders() async throws {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 700))
        let tools = PointerTools()
        tools.isHidden = false
        host.addSubview(tools)
        let area = CGRect(x: 20, y: 40, width: 320, height: 600)
        let rail = CGRect(x: area.maxX - 50, y: area.maxY - 50, width: 44, height: 44)
        func place() {
            tools.place(in: area, locked: false, mouseVisible: false, needsFit: false, avoiding: rail)
            tools.layoutIfNeeded()
        }
        place()
        let lock = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingLock", in: tools))
        let mouse = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMouse", in: tools))
        let rightX = tools.bounds.maxX - 28

        XCTAssertTrue(tools.beginDrag(mouse))
        tools.updateDrag(mouse, translation: CGPoint(x: -80, y: 100))
        XCTAssertEqual(mouse.center.x, rightX - 80, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)
        XCTAssertEqual(lock.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 28, accuracy: 0.5)
        place()
        XCTAssertEqual(mouse.center.x, rightX - 80, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)
        tools.endDrag(mouse)
        XCTAssertEqual(mouse.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 28, accuracy: 0.5)
        try await Task.sleep(nanoseconds: 250_000_000)
        place()
        XCTAssertEqual(mouse.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)

        XCTAssertTrue(tools.beginDrag(lock))
        tools.updateDrag(lock, translation: CGPoint(x: 0, y: 142))
        XCTAssertEqual(lock.center.y, 170, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)
        tools.endDrag(lock)
        XCTAssertEqual(lock.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 128, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)
        try await Task.sleep(nanoseconds: 250_000_000)
        place()
        XCTAssertEqual(lock.center.y, 128, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 180, accuracy: 0.5)

        XCTAssertTrue(tools.beginDrag(mouse))
        tools.updateDrag(mouse, translation: CGPoint(x: -60, y: -100))
        XCTAssertEqual(mouse.center.x, rightX - 60, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 80, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 128, accuracy: 0.5)
        tools.endDrag(mouse)
        XCTAssertEqual(mouse.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(mouse.center.y, 76, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 128, accuracy: 0.5)
        try await Task.sleep(nanoseconds: 250_000_000)
        place()
        XCTAssertEqual(mouse.center.y, 76, accuracy: 0.5)
        XCTAssertEqual(lock.center.y, 128, accuracy: 0.5)
        XCTAssertLessThan(mouse.center.y, lock.center.y)
    }

    func testMovePadDotsLayerReadyOnFirstOpen() throws {
        let trackpad = Trackpad()
        trackpad.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        trackpad.setControllerVisible(true)
        trackpad.layoutIfNeeded()
        let pad = try XCTUnwrap(findView(ThumbMovePad.self, id: "trackpadMovePad", in: trackpad))
        XCTAssertGreaterThan(pad.bounds.width, 0)
        XCTAssertGreaterThan(pad.bounds.height, 0)
        let path = try XCTUnwrap(pad.dotsLayer.path)
        XCTAssertGreaterThan(path.boundingBoxOfPath.width, 20)
        XCTAssertGreaterThan(path.boundingBoxOfPath.height, 20)
        XCTAssertEqual(pad.dotsLayer.frame.size, pad.bounds.size)
        XCTAssertNotNil(pad.dotsLayer.fillColor)
        XCTAssertNotEqual(pad.backgroundColor, UIColor.clear)
        XCTAssertGreaterThan(pad.layer.borderWidth, 0)
    }

    func testDesktopNoticeAvoidsControlsAndKeyboard() throws {
        let notice = DesktopNotice()
        notice.font = .systemFont(ofSize: 14, weight: .medium)
        notice.numberOfLines = 0
        notice.text = "已锁定显示：直接触摸与 Windows 手势生效\n本地缩放和平移已冻结，点锁图标可解锁"
        for (area, toolbar) in [
            (CGRect(x: 0, y: 59, width: 393, height: 759), CGRect(x: 343, y: 576, width: 44, height: 236)),
            (CGRect(x: 59, y: 0, width: 734, height: 372), CGRect(x: 743, y: 130, width: 44, height: 236)),
            (CGRect(x: 44, y: 0, width: 579, height: 102), CGRect(x: 329, y: 52, width: 236, height: 44)),
            (CGRect(x: 0, y: 20, width: 320, height: 186), CGRect(x: 78, y: 156, width: 236, height: 44))
        ] {
            let restore = CGRect(x: area.minX + 8, y: area.minY + 6, width: 86, height: 44)
            notice.place(in: area, beside: toolbar, restore: restore)
            XCTAssertFalse(notice.frame.isEmpty)
            XCTAssertTrue(area.contains(notice.frame))
            XCTAssertFalse(notice.frame.intersects(toolbar))
            XCTAssertFalse(notice.frame.intersects(restore))
            XCTAssertLessThanOrEqual(notice.frame.maxX, area.maxX - 60)
            if notice.frame.maxX > toolbar.minX {
                XCTAssertEqual(notice.frame.maxY, toolbar.minY - 8, accuracy: 1)
            } else {
                XCTAssertGreaterThanOrEqual(notice.frame.maxY, area.maxY - 21)
            }
            let background = try XCTUnwrap(notice.backgroundColor)
            XCTAssertEqual(background.resolvedColor(with: notice.traitCollection).cgColor.alpha, 0.65, accuracy: 0.01)
        }
    }

    private func openTouchSettings(_ root: Desktop) async throws -> UISegmentedControl {
        let more = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMore", in: root.floating))
        more.sendActions(for: .touchUpInside)
        let menuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(menuShown)
        let menu = try XCTUnwrap(root.presentedViewController as? MoreMenuController)
        XCTAssertNil(findView(UIButton.self, id: "liveMore-trackpad", in: menu.view))
        let tools = try XCTUnwrap(findView(UIButton.self, id: "liveMore-tools", in: menu.view))
        tools.sendActions(for: .touchUpInside)
        let settingsShown = await waitUntil(3) {
            guard let sheet = root.presentedViewController as? Preferences else { return false }
            return !sheet.isBeingPresented && sheet.view.window != nil
        }
        XCTAssertTrue(settingsShown)
        let sheet = try XCTUnwrap(root.presentedViewController as? Preferences)
        return try XCTUnwrap(findView(UISegmentedControl.self, id: "sessionTouchMode", in: sheet.view))
    }

    private func dismissTouchSettings(_ root: Desktop) async {
        root.dismiss(animated: false)
        let dismissed = await waitUntil(2) { root.presentedViewController == nil }
        XCTAssertTrue(dismissed)
    }

    func testLiveFloatingControlStaysOpenUntilManuallyCollapsed() async throws {
        let (root, site, web, layout) = try await startLivePracticeDesktop(fullBleed: false)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        root.toggleDirectTouch()
        let trackpadShown = await waitUntil(3) { !root.trackpad.isHidden && !root.cursor.isHidden }
        XCTAssertTrue(trackpadShown)
        let visible = await waitUntil(3) { !root.floating.isHidden }
        XCTAssertTrue(visible)
        XCTAssertTrue(root.floating.isExpanded)
        let toggle = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingToggle", in: root.floating))
        let keyboardButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingKeyboard", in: root.floating))
        let lockButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingLock", in: root.pointerTools))
        let mouseButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMouse", in: root.pointerTools))
        let moreButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMore", in: root.floating))
        XCTAssertEqual(lockButton.accessibilityValue, "已解锁")
        XCTAssertEqual(mouseButton.accessibilityLabel, "打开虚拟鼠标")
        XCTAssertFalse(root.trackpad.controllerVisible)
        let initialMousePosition = mouseButton.center
        let initialMenuFrame = root.floating.frame
        mouseButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(root.trackpad.controllerVisible)
        XCTAssertFalse(root.trackpad.expanded)
        XCTAssertTrue(mouseButton.isHidden)
        let expandButton = try XCTUnwrap(findView(UIButton.self, id: "trackpadControllerExpand", in: root.trackpad))
        expandButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(root.trackpad.expanded)
        let dock = try XCTUnwrap(findView(UIButton.self, id: "trackpadDock", in: root.trackpad))
        dock.sendActions(for: .touchUpInside)
        XCTAssertFalse(root.trackpad.controllerVisible)
        XCTAssertFalse(mouseButton.isHidden)
        XCTAssertEqual(mouseButton.center, initialMousePosition)
        XCTAssertEqual(root.floating.frame, initialMenuFrame)
        mouseButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(root.trackpad.controllerVisible)
        XCTAssertFalse(root.trackpad.expanded)
        dock.sendActions(for: .touchUpInside)
        XCTAssertFalse(root.trackpad.controllerVisible)
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(lockButton.accessibilityValue, "已锁定")
        XCTAssertFalse(root.message.isHidden)
        XCTAssertFalse(root.message.isUserInteractionEnabled)
        XCTAssertFalse(root.message.frame.intersects(root.floating.frame))
        for button in [lockButton, mouseButton] {
            XCTAssertFalse(root.message.frame.intersects(button.convert(button.bounds, to: root.view)))
        }
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(lockButton.accessibilityValue, "已解锁")
        XCTAssertFalse(root.trackpad.isHidden)
        XCTAssertFalse(root.cursor.isHidden)
        let togglePoint = toggle.convert(CGPoint(x: toggle.bounds.midX, y: toggle.bounds.midY), to: root.view)
        let toggleHit = try XCTUnwrap(root.view.hitTest(togglePoint, with: nil))
        XCTAssertTrue(toggleHit.isDescendant(of: root.floating))
        XCTAssertFalse(keyboardButton.isHidden)
        root.floating.setExpanded(false, animated: false)
        XCTAssertTrue(keyboardButton.isHidden)
        let usable = root.view.safeAreaLayoutGuide.layoutFrame
        XCTAssertGreaterThan(root.floating.frame.minY, usable.minY)
        XCTAssertLessThanOrEqual(root.floating.frame.maxY, usable.maxY + 0.5)
        XCTAssertLessThanOrEqual(root.floating.frame.maxX, usable.maxX + 0.5)
        XCTAssertEqual(root.floating.frame.height, 44, accuracy: 1)
        let occupied = root.trackpad.convert(root.trackpad.occupiedControlFrame, to: root.view)
        if !occupied.isEmpty {
            XCTAssertFalse(root.floating.frame.insetBy(dx: 1, dy: 1).intersects(occupied.insetBy(dx: -1, dy: -1)))
        }
        captureHierarchy("LiveFloatingCollapsed", view: root.view)

        toggle.sendActions(for: .touchUpInside)
        let expanded = await waitUntil(2) {
            root.floating.isExpanded && !keyboardButton.isHidden && keyboardButton.alpha > 0.9 &&
                abs(root.floating.frame.height - root.floating.expandedSize(in: usable.insetBy(dx: 6, dy: 6).size).height) < 1
        }
        XCTAssertTrue(expanded)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let keyboardPoint = keyboardButton.convert(
            CGPoint(x: keyboardButton.bounds.midX, y: keyboardButton.bounds.midY), to: root.view)
        let keyboardHit = try XCTUnwrap(root.view.hitTest(keyboardPoint, with: nil))
        XCTAssertTrue(keyboardHit.isDescendant(of: root.floating))
        let mousePoint = mouseButton.convert(
            CGPoint(x: mouseButton.bounds.midX, y: mouseButton.bounds.midY), to: root.view)
        let mouseHit = try XCTUnwrap(root.view.hitTest(mousePoint, with: nil))
        XCTAssertTrue(mouseHit.isDescendant(of: root.pointerTools))
        let gapPoint = root.floating.convert(CGPoint(x: root.floating.bounds.midX, y: 47), to: root.view)
        let gapHit = root.view.hitTest(gapPoint, with: nil)
        XCTAssertFalse(gapHit?.isDescendant(of: root.floating) == true)
        let status = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingStatus", in: root.floating))
        let session = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingSession", in: root.floating))
        XCTAssertFalse(status.isHidden)
        XCTAssertTrue(session.isHidden)
        XCTAssertNil(findView(UIButton.self, id: "liveFloatingTouch", in: root.floating))
        captureHierarchy("LiveFloatingExpanded", view: root.view)

        let pointerBeforeTap = root.pointer
        let before = await stableEventCount(web)
        root.trackpad.handleTap(double: false)
        let fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: mappedClientPoint(root: root, site: site, layout: layout))
        XCTAssertEqual(root.pointer.x, pointerBeforeTap.x, accuracy: 0.0001)
        XCTAssertTrue(root.floating.isExpanded)

        try await Task.sleep(nanoseconds: 4_300_000_000)
        XCTAssertTrue(root.floating.isExpanded)
        XCTAssertFalse(moreButton.isHidden)
        moreButton.sendActions(for: .touchUpInside)
        let menuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(menuShown)
        XCTAssertTrue(root.floating.isExpanded)
        let menu = try XCTUnwrap(root.presentedViewController as? MoreMenuController)
        if let window = root.view.window { captureHierarchy("LiveMoreMenu", view: window) }
        for id in ["tools", "lockedGuide", "reset", "exit"] {
            XCTAssertNotNil(findView(UIButton.self, id: "liveMore-\(id)", in: menu.view), "missing \(id)")
        }
        for id in ["trackpad", "keyboard", "lock", "logs", "status", "session", "full", "snapshot", "back", "reload"] {
            XCTAssertNil(findView(UIButton.self, id: "liveMore-\(id)", in: menu.view),
                         "unexpected More menu row: \(id)")
        }
        let menuTitle = try XCTUnwrap(findView(UILabel.self, id: "liveMoreTitle", in: menu.view))
        XCTAssertEqual(menuTitle.text, "更多操作")
        let toolsRow = try XCTUnwrap(findView(UIButton.self, id: "liveMore-tools", in: menu.view))
        XCTAssertEqual(toolsRow.accessibilityLabel, "触控设置")
        let close = try XCTUnwrap(findView(UIButton.self, id: "liveMoreClose", in: menu.view))
        close.sendActions(for: .touchUpInside)
        let dismissed = await waitUntil(3) { root.presentedViewController == nil }
        XCTAssertTrue(dismissed)

        XCTAssertTrue(root.floating.isExpanded)
        let modePicker = try await openTouchSettings(root)
        XCTAssertTrue(modePicker.isEnabled)
        XCTAssertEqual(modePicker.titleForSegment(at: 0), "直接触摸")
        XCTAssertEqual(modePicker.titleForSegment(at: 1), "触控板")
        XCTAssertEqual(modePicker.selectedSegmentIndex, 1)
        modePicker.selectedSegmentIndex = 0
        modePicker.sendActions(for: .valueChanged)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        await dismissTouchSettings(root)
        XCTAssertTrue(root.trackpad.isHidden)

        root.toggleHardware()
        let hardwarePicker = try await openTouchSettings(root)
        XCTAssertTrue(hardwarePicker.isEnabled)
        XCTAssertEqual(hardwarePicker.selectedSegmentIndex, 0)
        hardwarePicker.selectedSegmentIndex = 1
        hardwarePicker.sendActions(for: .valueChanged)
        await dismissTouchSettings(root)
        XCTAssertFalse(root.hardware.isHidden)
        XCTAssertFalse(root.trackpad.isHidden)
        XCTAssertTrue(root.trackpad.physicalCaptureActive)
        XCTAssertTrue(root.hardware.passesTouchesThrough)
        XCTAssertTrue(root.trackpad.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
        XCTAssertFalse(root.hardware.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
        let beforeHardwareTap = await stableEventCount(web)
        root.trackpad.handleTap(double: false)
        let hardwareTap = await waitSingleClick(web, since: beforeHardwareTap)
        assertSingleClick(hardwareTap, at: mappedClientPoint(root: root, site: site,
                                                             layout: try XCTUnwrap(site.desktopPresentation)))
        XCTAssertTrue(root.floating.isExpanded)
        moreButton.sendActions(for: .touchUpInside)
        let hardwareMenuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(hardwareMenuShown)
        let hardwareMenu = try XCTUnwrap(root.presentedViewController as? MoreMenuController)
        XCTAssertNotNil(findView(UIButton.self, id: "liveMore-hardware", in: hardwareMenu.view))
        XCTAssertNil(findView(UIButton.self, id: "liveMore-trackpad", in: hardwareMenu.view))
        XCTAssertNotNil(findView(UIButton.self, id: "liveMore-tools", in: hardwareMenu.view))
        XCTAssertNil(findView(UIButton.self, id: "liveMore-logs", in: hardwareMenu.view))
        XCTAssertFalse(root.trackpad.controllerVisible)
        let backdrop = try XCTUnwrap(findView(UIControl.self, id: "liveMoreBackdrop", in: hardwareMenu.view))
        backdrop.sendActions(for: .touchUpInside)
        let hardwareMenuGone = await waitUntil(3) { root.presentedViewController == nil }
        XCTAssertTrue(hardwareMenuGone)
        root.toggleHardware()
        XCTAssertTrue(root.hardware.isHidden)
        XCTAssertFalse(root.trackpad.isHidden)
        XCTAssertFalse(root.trackpad.physicalCaptureActive)
        XCTAssertTrue(root.hardware.gestureRecognizers?.contains {
            $0 is IndirectPointerGestureRecognizer
        } ?? false)
    }

    func testTrimSelectionNormalizedAndDirections() {
        let viewport = CGRect(x: 20, y: 40, width: 400, height: 300)
        let visible = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
        let view = ScreenTrimView(viewport: viewport, visibleBounds: visible, existing: nil)
        view.frame = CGRect(x: 0, y: 0, width: 440, height: 400)
        var applied = CGRect.null
        view.onApply = { applied = $0 }
        view.begin(at: CGPoint(x: 65, y: 104))
        XCTAssertFalse(view.canApply)
        view.move(to: CGPoint(x: 374, y: 276))
        view.end(at: CGPoint(x: 374, y: 276))
        XCTAssertTrue(view.canApply)
        let snapped = view.normalizedSelection ?? .null
        XCTAssertEqual(snapped.minX, 0.1, accuracy: 0.001)
        XCTAssertEqual(snapped.minY, 0.2, accuracy: 0.001)
        XCTAssertEqual(snapped.width, 0.8, accuracy: 0.001)
        XCTAssertEqual(snapped.height, 0.6, accuracy: 0.001)
        view.applySelection()
        XCTAssertEqual(applied.minX, 0.1, accuracy: 0.001)
        XCTAssertEqual(applied.width, 0.8, accuracy: 0.001)
        let forward = ScreenTrimView(viewport: viewport, visibleBounds: visible, existing: nil)
        let backward = ScreenTrimView(viewport: viewport, visibleBounds: visible, existing: nil)
        forward.begin(at: CGPoint(x: 100, y: 130))
        forward.end(at: CGPoint(x: 300, y: 220))
        backward.begin(at: CGPoint(x: 300, y: 220))
        backward.end(at: CGPoint(x: 100, y: 130))
        let f = forward.normalizedSelection ?? .null
        let b = backward.normalizedSelection ?? .null
        XCTAssertEqual(f.minX, b.minX, accuracy: 0.001)
        XCTAssertEqual(f.minY, b.minY, accuracy: 0.001)
        XCTAssertEqual(f.width, b.width, accuracy: 0.001)
        XCTAssertEqual(f.height, b.height, accuracy: 0.001)
        let tiny = ScreenTrimView(viewport: viewport, visibleBounds: visible, existing: nil)
        var ignored: CGRect?
        tiny.onApply = { ignored = $0 }
        tiny.begin(at: CGPoint(x: 200, y: 150))
        tiny.end(at: CGPoint(x: 205, y: 155))
        XCTAssertFalse(tiny.canApply)
        tiny.applySelection()
        XCTAssertNil(ignored)
    }

    func testFixedCursorSizeAndTrimClearing() async throws {
        let root = try desktop()
        root.stop()
        root.start(true, desktopOverride: true)
        defer { root.stop(); root.view.layoutIfNeeded() }
        let site = try XCTUnwrap(root.console)
        let web = try await loaded(site)
        root.view.layoutIfNeeded()
        root.toggleDirectTouch()
        let usable = await waitUntil { !root.cursor.isHidden && !root.trackpad.isHidden }
        XCTAssertTrue(usable)
        let visible = site.visibleBounds
        XCTAssertGreaterThan(visible.width, 0)
        let shown = await waitUntil { !root.cursor.isHidden }
        XCTAssertTrue(shown)
        XCTAssertEqual(root.cursor.inkSize, CGSize(width: 9, height: 15))
        XCTAssertEqual(root.cursor.pixelScale, 1)
        let tip = root.cursor.tipPosition
        root.trackpad.toggleExpanded()
        root.refresh()
        XCTAssertEqual(root.cursor.tipPosition.x, tip.x, accuracy: 0.01)
        XCTAssertEqual(root.cursor.tipPosition.y, tip.y, accuracy: 0.01)
        XCTAssertEqual(root.cursor.inkSize, CGSize(width: 9, height: 15))
        root.trackpad.cancel(fold: true)
        XCTAssertFalse(root.trackpad.expanded)
        root.applyTrim(CGRect(x: -0.5, y: -0.5, width: 2, height: 2))
        let clipped = try XCTUnwrap(root.manualBounds)
        XCTAssertEqual(clipped.minX, visible.minX, accuracy: 0.001)
        XCTAssertEqual(clipped.minY, visible.minY, accuracy: 0.001)
        XCTAssertEqual(clipped.width, visible.width, accuracy: 0.001)
        XCTAssertEqual(clipped.height, visible.height, accuracy: 0.001)
        root.applyTrim(nil)
        XCTAssertNil(root.manualBounds)
        let trim = CGRect(x: visible.minX + visible.width * 0.1,
                          y: visible.minY + visible.height * 0.1,
                          width: visible.width * 0.8, height: visible.height * 0.8)
        root.applyTrim(trim)
        let applied = try XCTUnwrap(root.manualBounds)
        XCTAssertEqual(applied.minX, trim.minX, accuracy: 0.001)
        XCTAssertEqual(applied.width, trim.width, accuracy: 0.001)
        root.view.layoutIfNeeded()
        let container = try XCTUnwrap(root.console?.container.frame)
        let desktopRect = CGRect(x: container.minX + applied.minX * container.width,
                                 y: container.minY + applied.minY * container.height,
                                 width: applied.width * container.width,
                                 height: applied.height * container.height)
        XCTAssertEqual(root.cursor.frame.minX, desktopRect.minX, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.minY, desktopRect.minY, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.width, desktopRect.width, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.height, desktopRect.height, accuracy: 1)
        let cornerTrim = CGRect(x: visible.minX + visible.width * 0.6,
                                y: visible.minY + visible.height * 0.6,
                                width: visible.width * 0.3, height: visible.height * 0.3)
        root.applyTrim(cornerTrim)
        XCTAssertEqual(root.pointer.x, cornerTrim.minX, accuracy: 0.001)
        XCTAssertEqual(root.pointer.y, cornerTrim.minY, accuracy: 0.001)
        let cornerDesktop = CGRect(x: container.minX + cornerTrim.minX * container.width,
                                   y: container.minY + cornerTrim.minY * container.height,
                                   width: cornerTrim.width * container.width,
                                   height: cornerTrim.height * container.height)
        XCTAssertEqual(root.cursor.frame.minX, cornerDesktop.minX, accuracy: 1)
        XCTAssertEqual(root.cursor.frame.width, cornerDesktop.width, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.x, cornerDesktop.minX, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y, cornerDesktop.minY, accuracy: 1)
        root.centerPointer()
        XCTAssertNil(root.manualBounds)
        XCTAssertEqual(root.pointer.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(root.pointer.y, 0.5, accuracy: 0.001)
        root.applyTrim(trim)
        XCTAssertNotNil(root.manualBounds)
        let revision = site.boundsRevision
        _ = try await web.evaluateJavaScript("""
        (() => {
            const c = document.querySelector('#stream-canvas');
            c.style.position = 'fixed';
            c.style.left = '12px'; c.style.top = '24px';
            c.style.width = '80vw'; c.style.height = '80vh';
            window.dispatchEvent(new Event('scroll'));
            return 'ok';
        })()
        """)
        let changed = await waitUntil { site.boundsRevision != revision }
        XCTAssertTrue(changed)
        let cleared = await waitUntil { root.manualBounds == nil }
        XCTAssertTrue(cleared)
        root.applyTrim(trim)
        XCTAssertNotNil(root.manualBounds)
        root.stop()
        XCTAssertNil(root.manualBounds)
    }

    func testNativeCursorScaledGeometryAndNewEdgeFlips() {
        let cursor = NativeCursorView(frame: .zero)
        let clip = CGRect(x: 0, y: 0, width: 100, height: 100)
        cursor.update(clip: clip, tip: CGPoint(x: 50, y: 50), pixelScale: 1)
        XCTAssertEqual(cursor.inkSize, CGSize(width: 9, height: 15))
        XCTAssertEqual(cursor.pixelScale, 1)
        XCTAssertFalse(cursor.isHidden)
        XCTAssertFalse(cursor.flippedX)
        XCTAssertFalse(cursor.flippedY)
        // The old 12x20 reach would flip at (90, 85); the 9x15 arrow still fits.
        cursor.update(clip: clip, tip: CGPoint(x: 90, y: 85), pixelScale: 1)
        XCTAssertFalse(cursor.flippedX)
        XCTAssertFalse(cursor.flippedY)
        // The actual new extent crosses both edges with room to reflect.
        cursor.update(clip: clip, tip: CGPoint(x: 92, y: 86), pixelScale: 1)
        XCTAssertTrue(cursor.flippedX)
        XCTAssertTrue(cursor.flippedY)
        // Near the origin the reflected side would leave the clip, so stay unflipped.
        cursor.update(clip: clip, tip: CGPoint(x: 4, y: 4), pixelScale: 1)
        XCTAssertFalse(cursor.flippedX)
        XCTAssertFalse(cursor.flippedY)
        cursor.update(clip: clip, tip: CGPoint(x: 50, y: 50), pixelScale: 2)
        XCTAssertEqual(cursor.inkSize, CGSize(width: 18, height: 30))
        cursor.update(clip: clip, tip: CGPoint(x: 50, y: 50), pixelScale: 0)
        XCTAssertEqual(cursor.inkSize, .zero)
        XCTAssertTrue(cursor.isHidden)
    }

    private func dockVisualRects(_ trackpad: Trackpad, _ dock: UIButton) -> (disk: CGRect, mark: CGRect)? {
        let shapes = (dock.layer.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
        guard let diskLayer = shapes.first(where: { ($0.path?.boundingBoxOfPath.width ?? 0) > 15 }),
              let markLayer = shapes.first(where: { layer in
                  guard layer !== diskLayer, let path = layer.path else { return false }
                  let box = path.boundingBoxOfPath
                  return box.width > 0 && box.width <= 15 && box.height <= 15
              }),
              let diskPath = diskLayer.path,
              let markPath = markLayer.path else { return nil }
        let diskInDock = diskPath.boundingBoxOfPath.offsetBy(dx: diskLayer.frame.minX,
                                                             dy: diskLayer.frame.minY)
        let markInDock = markPath.boundingBoxOfPath.offsetBy(dx: markLayer.frame.minX,
                                                             dy: markLayer.frame.minY)
        return (dock.convert(diskInDock, to: trackpad), dock.convert(markInDock, to: trackpad))
    }

    private func assertWhiteFill(_ color: UIColor?, alpha expected: CGFloat,
                                 file: StaticString = #filePath, line: UInt = #line) {
        guard let color else {
            XCTFail("missing fill color", file: file, line: line)
            return
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            XCTAssertEqual(red, 1, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(green, 1, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(blue, 1, accuracy: 0.001, file: file, line: line)
        } else {
            var white: CGFloat = 0
            var whiteAlpha: CGFloat = 0
            guard color.getWhite(&white, alpha: &whiteAlpha) else {
                XCTFail("fill is not white", file: file, line: line)
                return
            }
            XCTAssertEqual(white, 1, accuracy: 0.001, file: file, line: line)
            alpha = whiteAlpha
        }
        XCTAssertEqual(alpha, expected, accuracy: 0.001, file: file, line: line)
    }

    private func assertDockClearOfSurfaces(_ trackpad: Trackpad, leftHanded: Bool,
                                           file: StaticString = #filePath, line: UInt = #line) {
        trackpad.leftHanded = leftHanded
        guard let dock = findView(UIButton.self, id: "trackpadDock", in: trackpad) else {
            XCTFail("missing trackpadDock button", file: file, line: line)
            return
        }
        XCTAssertEqual(dock.bounds.size, CGSize(width: 44, height: 44), file: file, line: line)
        XCTAssertEqual(dock.backgroundColor, UIColor.clear, file: file, line: line)
        XCTAssertNotNil(dock.accessibilityLabel, file: file, line: line)
        XCTAssertTrue(dock.accessibilityTraits.contains(.button), file: file, line: line)
        let dockFrame = trackpad.convert(dock.bounds, from: dock)
        XCTAssertTrue(trackpad.occupiedControlFrame.contains(dockFrame), file: file, line: line)
        XCTAssertTrue(dockFrame.intersection(trackpad.movementPadFrame).isEmpty, file: file, line: line)
        let overlap = dockFrame.intersection(trackpad.expandButtonFrame)
        XCTAssertFalse(overlap.isEmpty, file: file, line: line)
        let chevronPoint = CGPoint(x: overlap.midX, y: overlap.midY)
        XCTAssertEqual(trackpad.hitTest(chevronPoint, with: nil)?.accessibilityIdentifier,
                       "trackpadControllerExpand", file: file, line: line)
        guard let visuals = dockVisualRects(trackpad, dock) else {
            XCTFail("missing dock shape layers", file: file, line: line)
            return
        }
        let diskFrame = visuals.disk
        let markFrame = visuals.mark
        XCTAssertEqual(diskFrame.width, 20, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(diskFrame.height, 20, accuracy: 0.5, file: file, line: line)
        let diskCenter = CGPoint(x: diskFrame.midX, y: diskFrame.midY)
        let markCenter = CGPoint(x: markFrame.midX, y: markFrame.midY)
        XCTAssertEqual(markCenter.x, diskCenter.x, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(markCenter.y, diskCenter.y, accuracy: 0.01, file: file, line: line)
        XCTAssertTrue(dockFrame.insetBy(dx: -0.01, dy: -0.01).contains(diskFrame), file: file, line: line)
        let expectedX = leftHanded ? trackpad.capsuleFrame.minX - 12 : trackpad.capsuleFrame.maxX + 12
        XCTAssertEqual(diskCenter.x, expectedX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(diskCenter.y, trackpad.capsuleFrame.minY - 6, accuracy: 0.5, file: file, line: line)
        XCTAssertTrue(diskFrame.intersection(trackpad.capsuleFrame).isEmpty, file: file, line: line)
        XCTAssertTrue(trackpad.hitTest(diskCenter, with: nil) === dock, file: file, line: line)
        let upperEdge = CGPoint(x: diskCenter.x, y: diskFrame.minY + 1)
        XCTAssertTrue(trackpad.hitTest(upperEdge, with: nil) === dock, file: file, line: line)
        XCTAssertTrue(diskFrame.intersection(trackpad.expandButtonFrame).isEmpty, file: file, line: line)
        XCTAssertTrue(diskFrame.intersection(trackpad.movementPadFrame).isEmpty, file: file, line: line)
    }

    func testVirtualMouseDockHitAreaClearOfControlsAndTranslucentSurface() throws {
        let trackpad = Trackpad(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        trackpad.pointerLocation = { CGPoint(x: 195, y: 422) }
        trackpad.onDock = {}
        trackpad.configure(visibleDesktop: trackpad.bounds)
        trackpad.setControllerVisible(true)
        trackpad.cancel(fold: true)
        let pointer = CGPoint(x: 195, y: 422)
        for leftHanded in [false, true] {
            assertDockClearOfSurfaces(trackpad, leftHanded: leftHanded)
            XCTAssertEqual(trackpad.controllerFrame.size, CGSize(width: 192, height: 72))
            XCTAssertEqual(trackpad.capsuleFrame.size, CGSize(width: 116, height: 72))
            let dock = try XCTUnwrap(findView(UIButton.self, id: "trackpadDock", in: trackpad))
            let before = try XCTUnwrap(dockVisualRects(trackpad, dock))
            XCTAssertEqual(trackpad.capsuleFrame.midX,
                           pointer.x + (leftHanded ? -71 : 71), accuracy: 0.5)
            XCTAssertEqual(trackpad.capsuleFrame.midY, pointer.y + 53, accuracy: 0.5)
            let capsuleBeforeExpand = trackpad.capsuleFrame
            trackpad.toggleExpanded()
            assertDockClearOfSurfaces(trackpad, leftHanded: leftHanded)
            XCTAssertEqual(trackpad.controllerFrame.size, CGSize(width: 192, height: 129))
            XCTAssertEqual(trackpad.pillFrame.size, CGSize(width: 166, height: 52))
            XCTAssertEqual(trackpad.pillFrame.midX, trackpad.capsuleFrame.midX, accuracy: 0.5)
            XCTAssertEqual(trackpad.leftControlFrame.size, CGSize(width: 44, height: 44))
            XCTAssertEqual(trackpad.rightControlFrame.size, CGSize(width: 44, height: 44))
            let wheel = trackpad.scrollControlFrame
            XCTAssertEqual(wheel.size, CGSize(width: 60, height: 44))
            let right = trackpad.rightControlFrame
            XCTAssertEqual(leftHanded ? right.minX - wheel.maxX : wheel.minX - right.maxX, 5, accuracy: 0.5)
            let after = try XCTUnwrap(dockVisualRects(trackpad, dock))
            XCTAssertEqual(trackpad.capsuleFrame, capsuleBeforeExpand)
            XCTAssertEqual(after.disk, before.disk)
            XCTAssertEqual(after.mark, before.mark)
            trackpad.cancel(fold: true)
        }

        let movePad = try XCTUnwrap(findView(ThumbMovePad.self, id: "trackpadMovePad", in: trackpad))
        let leftButton = try XCTUnwrap(findView(TrackpadControlButton.self, id: "trackpadLeft", in: trackpad))
        let rightButton = try XCTUnwrap(findView(TrackpadControlButton.self, id: "trackpadRight", in: trackpad))
        let scrollPad = try XCTUnwrap(findView(ThumbScrollPad.self, id: "trackpadScrollPad", in: trackpad))
        let capsule = try XCTUnwrap(movePad.superview)
        let pill = try XCTUnwrap(leftButton.superview)
        assertWhiteFill(capsule.backgroundColor, alpha: 0.68)
        assertWhiteFill(pill.backgroundColor, alpha: 0.68)
        XCTAssertEqual(capsule.backgroundColor, pill.backgroundColor)
        let expectedText = ThemePalette.text.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        for style in [UIUserInterfaceStyle.light, .dark] {
            trackpad.overrideUserInterfaceStyle = style
            let traits = UITraitCollection(userInterfaceStyle: style)
            for button in [leftButton, rightButton] {
                let label = try XCTUnwrap(button.subviews.compactMap { $0 as? UILabel }.first)
                XCTAssertEqual(label.textColor.resolvedColor(with: traits), expectedText)
            }
        }
        let controls: [UIView] = [movePad, leftButton, rightButton, scrollPad]
        for control in controls {
            XCTAssertEqual(control.backgroundColor?.cgColor.alpha ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(control.alpha, 1)
        }
        leftButton.isHighlighted = true
        XCTAssertEqual(leftButton.alpha, 1)
        XCTAssertGreaterThan(leftButton.backgroundColor?.cgColor.alpha ?? 0, 0.10)
        leftButton.isHighlighted = false
        scrollPad.isHighlighted = true
        XCTAssertEqual(scrollPad.alpha, 1)
        XCTAssertGreaterThan(scrollPad.backgroundColor?.cgColor.alpha ?? 0, 0.10)
        scrollPad.isHighlighted = false
        func hasVisualEffectView(_ view: UIView) -> Bool {
            if view is UIVisualEffectView { return true }
            return view.subviews.contains(where: hasVisualEffectView)
        }
        XCTAssertFalse(hasVisualEffectView(trackpad))
    }

    func testExpandedVirtualMouseFollowsFullScreenTapsWithAndWithoutKeyboard() async throws {
        let (root, site, web, _) = try await startLivePracticeDesktop(fullBleed: true)
        defer { root.stop() }
        let mouse = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMouse", in: root.pointerTools))
        mouse.sendActions(for: .touchUpInside)
        let pad = root.trackpad
        for typing in [false, true] {
            if typing { root.keyboard() }
            root.view.layoutIfNeeded()
            let fitted = await waitUntil(5) {
                guard let layout = site.desktopPresentation else { return false }
                return pad.controllerVisible && !pad.isHidden && !pad.portraitMargin &&
                    layout.clippedRect.height > site.container.bounds.height * 0.9
            }
            XCTAssertTrue(fitted)
            XCTAssertEqual(root.keyboardPanel != nil, typing)
            if !pad.expanded { pad.toggleExpanded() }
            let layout = try XCTUnwrap(site.desktopPresentation)
            let oldTip = root.cursor.tipPosition
            let point = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: layout, accept: { point in
                let screen = site.container.convert(point, to: root.view)
                return root.view.hitTest(screen, with: nil) === pad &&
                    hypot(screen.x - oldTip.x, screen.y - oldTip.y) > 60
            }))
            let before = await stableEventCount(web)
            pad.simulateTap(at: pad.convert(point, from: site.container))
            let events = await waitSingleClick(web, since: before)
            assertSingleClick(events, at: layout.inverseHost(point))
            let expected = site.container.convert(point, to: root.view)
            XCTAssertEqual(root.cursor.tipPosition.x, expected.x, accuracy: 1)
            XCTAssertEqual(root.cursor.tipPosition.y, expected.y, accuracy: 1)
            XCTAssertTrue(pad.expanded)
            XCTAssertEqual(root.keyboardPanel != nil, typing)
        }
    }

    func testPortraitMarginControllerKeepsDesktopDirectTapAndFullTracking() async throws {
        let (root, site, web, layout) = try await startLivePracticeDesktop(fullBleed: false)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        root.toggleDirectTouch()
        let interactiveTrackpad = await waitUntil {
            !root.trackpad.isHidden && !root.cursor.isHidden && root.trackpad.portraitMargin
        }
        XCTAssertTrue(interactiveTrackpad)
        XCTAssertTrue(root.trackpad.portraitMargin)
        XCTAssertTrue(root.trackpad.isHintVisible)
        XCTAssertFalse(root.trackpad.isHidden)
        let controller = root.trackpad.controllerFrame
        let desktop = root.trackpad.visibleDesktopFrame
        let point = try XCTUnwrap(overlayTapPoint(root: root, site: site, layout: layout,
                                                  requireOverlayHit: false) { point in
            let rootPoint = site.container.convert(point, to: root.view)
            let local = root.trackpad.convert(rootPoint, from: root.view)
            return desktop.contains(local) && !controller.contains(local)
        })
        let rootPoint = site.container.convert(point, to: root.view)
        let localPoint = root.trackpad.convert(rootPoint, from: root.view)
        XCTAssertTrue(root.trackpad.point(inside: localPoint, with: nil))
        XCTAssertTrue(root.view.hitTest(rootPoint, with: nil) === root.trackpad)
        let containerSize = site.container.bounds.size
        let before = await stableEventCount(web)
        root.trackpad.simulateTap(at: localPoint)
        let fresh = await waitSingleClick(web, since: before)
        assertSingleClick(fresh, at: layout.inverseHost(point))
        XCTAssertEqual(root.pointer.x, point.x / containerSize.width, accuracy: 0.002)
        XCTAssertEqual(root.pointer.y, point.y / containerSize.height, accuracy: 0.002)
        XCTAssertEqual(root.cursor.tipPosition.x, rootPoint.x, accuracy: 1)
        XCTAssertEqual(root.cursor.tipPosition.y, rootPoint.y, accuracy: 1)
        XCTAssertFalse(root.trackpad.isHidden)
        let beforeSwipe = root.pointer
        root.trackpad.simulateRelative(delta: CGPoint(x: 60, y: 30),
                                       timestamp: ProcessInfo.processInfo.systemUptime)
        XCTAssertNotEqual(root.pointer.x, beforeSwipe.x)
        XCTAssertNotEqual(root.pointer.y, beforeSwipe.y)
        root.floating.setExpanded(true, animated: false)
        root.view.layoutIfNeeded()
        let moreButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMore", in: root.floating))
        moreButton.sendActions(for: .touchUpInside)
        let menuShown = await waitUntil(3) {
            guard let menu = root.presentedViewController as? MoreMenuController else { return false }
            return !menu.isBeingPresented && menu.view.window != nil
        }
        XCTAssertTrue(menuShown)
        root.dismiss(animated: false)
        _ = await waitUntil(2) { root.presentedViewController == nil }
    }

    func testTrackpadControllerMirrorsLeftHandedClampsEdgesAndSummarizesGestures() async throws {
        let (root, _, _, _) = try await startLivePracticeDesktop(fullBleed: true)
        defer { root.stop(); root.view.layoutIfNeeded() }
        root.toggleDirectTouch()
        let trackpadShown = await waitUntil { !root.trackpad.isHidden && !root.cursor.isHidden }
        XCTAssertTrue(trackpadShown)
        root.centerPointer()
        root.refresh()
        let container = try XCTUnwrap(root.console?.container).bounds.size
        let center = CGPoint(x: root.pointer.x * container.width,
                             y: root.pointer.y * container.height)
        root.trackpad.setControllerVisible(true)
        root.trackpad.cancel(fold: true)
        XCTAssertEqual(root.trackpad.capsuleFrame.midX, center.x + 71, accuracy: 1)
        XCTAssertEqual(root.trackpad.capsuleFrame.midY, center.y + 53, accuracy: 1)
        root.trackpad.leftHanded = true
        root.refresh()
        XCTAssertEqual(root.trackpad.capsuleFrame.midX, center.x - 71, accuracy: 1)
        XCTAssertEqual(root.trackpad.capsuleFrame.midY, center.y + 53, accuracy: 1)
        XCTAssertTrue(root.trackpad.controllerFrame.contains(root.trackpad.movementPadFrame))
        XCTAssertGreaterThan(root.trackpad.movementPadFrame.midX, root.trackpad.capsuleFrame.midX)
        XCTAssertLessThan(root.trackpad.expandButtonFrame.midX, root.trackpad.capsuleFrame.midX)
        let leftCapsuleBeforeExpand = root.trackpad.capsuleFrame
        root.trackpad.toggleExpanded()
        root.view.layoutIfNeeded()
        XCTAssertEqual(root.trackpad.capsuleFrame, leftCapsuleBeforeExpand)
        XCTAssertLessThan(root.trackpad.scrollControlFrame.midX, root.trackpad.rightControlFrame.midX)
        XCTAssertLessThan(root.trackpad.rightControlFrame.midX, root.trackpad.leftControlFrame.midX)
        root.trackpad.cancel(fold: true)
        XCTAssertFalse(root.trackpad.expanded)
        root.trackpad.leftHanded = false
        root.trackpad.simulateRelative(delta: CGPoint(x: 9000, y: 9000), timestamp: 0)
        root.view.layoutIfNeeded()
        let margin: CGFloat = 8
        XCTAssertTrue(root.trackpad.controllerFrame.minX >= margin - 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.minY >= margin - 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.maxX <= root.trackpad.bounds.width - margin + 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.maxY <= root.trackpad.bounds.height - margin + 0.5)
        let tipAtEdge = root.trackpad.convert(root.cursor.tipPosition, from: root.view)
        XCTAssertFalse(root.trackpad.controllerFrame.contains(tipAtEdge))
        root.trackpad.toggleExpanded()
        root.view.layoutIfNeeded()
        XCTAssertTrue(root.trackpad.controllerFrame.maxX <= root.trackpad.bounds.width - margin + 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.maxY <= root.trackpad.bounds.height - margin + 0.5)
        if !root.floating.isHidden {
            let floating = root.trackpad.convert(root.floating.frame, from: root.view)
            XCTAssertFalse(floating.insetBy(dx: 1, dy: 1)
                .intersects(root.trackpad.controllerFrame.insetBy(dx: -1, dy: -1)))
        }
        root.trackpad.simulateRelative(delta: CGPoint(x: -12000, y: -12000), timestamp: 0.05)
        root.view.layoutIfNeeded()
        XCTAssertTrue(root.trackpad.controllerFrame.minX >= margin - 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.minY >= margin - 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.maxX <= root.trackpad.bounds.width - margin + 0.5)
        XCTAssertTrue(root.trackpad.controllerFrame.maxY <= root.trackpad.bounds.height - margin + 0.5)
        XCTAssertFalse(root.trackpad.controllerFrame.contains(
            root.trackpad.convert(root.cursor.tipPosition, from: root.view)))

        let previousSummary = root.trackpad.onGestureSummary
        var summaryKind: TrackpadGestureKind?
        var summarySteps = -1
        var summaryDuration = -1
        root.trackpad.onGestureSummary = { kind, steps, duration in
            previousSummary?(kind, steps, duration)
            summaryKind = kind
            summarySteps = steps
            summaryDuration = duration
        }
        defer { root.trackpad.onGestureSummary = previousSummary }
        let pinchPoint = CGPoint(x: root.trackpad.bounds.midX, y: root.trackpad.bounds.midY)
        root.trackpad.simulatePinchBegan(at: pinchPoint)
        XCTAssertTrue(root.trackpad.isInteracting)
        root.trackpad.simulatePinchChanged(scale: 1.05, at: pinchPoint)
        root.trackpad.simulatePinchEnded()
        XCTAssertEqual(summaryKind, .pinch)
        XCTAssertEqual(summarySteps, 1)
        XCTAssertGreaterThanOrEqual(summaryDuration, 0)
        XCTAssertFalse(root.trackpad.isInteracting)
        root.trackpad.cancel(fold: true)

        root.trackpad.idleFoldDelay = 0.08
        root.trackpad.toggleExpanded()
        XCTAssertTrue(root.trackpad.expanded)
        root.trackpad.simulatePinchBegan(at: pinchPoint)
        root.trackpad.simulatePinchChanged(scale: 1.0, at: pinchPoint)
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertTrue(root.trackpad.expanded)
        XCTAssertTrue(root.trackpad.isInteracting)
        root.trackpad.simulatePinchEnded()
        let folded = await waitUntil(1.5) { !root.trackpad.expanded }
        XCTAssertTrue(folded)
        XCTAssertFalse(root.trackpad.isInteracting)
    }

    func testHomePracticeStartsDirectTouchAndSwitchesToTrackpad() async throws {
        let root = try desktop()
        root.stop()
        root.view.layoutIfNeeded()
        root.home.practice()
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        let site = try XCTUnwrap(root.console)
        XCTAssertTrue(site.practice)
        _ = try await loaded(site)
        root.view.layoutIfNeeded()
        let direct = await waitUntil {
            site.isDesktopActive && root.trackpad.isHidden && root.cursor.isHidden
        }
        XCTAssertTrue(direct)
        root.toggleDirectTouch()
        let trackpad = await waitUntil { !root.trackpad.isHidden && !root.cursor.isHidden }
        XCTAssertTrue(trackpad)
    }

    func testDirectTouchCursorVirtualMouseLockAndSessionReset() async throws {
        let homeSettings = Preferences()
        XCTAssertNil(findView(UISegmentedControl.self, id: "sessionTouchMode", in: homeSettings.view))
        let (root, _, _, _) = try await startLivePracticeDesktop(fullBleed: false)
        defer {
            if let presented = root.presentedViewController { presented.dismiss(animated: false) }
            root.stop()
            root.view.layoutIfNeeded()
        }
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        XCTAssertFalse(root.trackpad.controllerVisible)

        root.toggleDirectTouch()
        let trackpadShown = await waitUntil(3) { !root.trackpad.isHidden && !root.cursor.isHidden }
        XCTAssertTrue(trackpadShown)
        root.toggleDirectTouch()
        let directRestored = await waitUntil(3) { root.trackpad.isHidden && root.cursor.isHidden }
        XCTAssertTrue(directRestored)

        root.view.layoutIfNeeded()
        let mouseButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingMouse",
                                                 in: root.pointerTools))
        mouseButton.sendActions(for: .touchUpInside)
        let mouseOpened = await waitUntil(3) {
            root.trackpad.controllerVisible && !root.trackpad.isHidden && !root.cursor.isHidden
        }
        XCTAssertTrue(mouseOpened)
        XCTAssertFalse(root.trackpad.expanded)
        let mousePicker = try await openTouchSettings(root)
        XCTAssertFalse(mousePicker.isEnabled)
        XCTAssertEqual(mousePicker.selectedSegmentIndex, 1)
        await dismissTouchSettings(root)
        XCTAssertTrue(root.trackpad.controllerVisible)
        let dockButton = try XCTUnwrap(findView(UIButton.self, id: "trackpadDock", in: root.trackpad))
        dockButton.sendActions(for: .touchUpInside)
        let mouseDocked = await waitUntil(3) {
            !root.trackpad.controllerVisible && root.trackpad.isHidden && root.cursor.isHidden
        }
        XCTAssertTrue(mouseDocked)

        root.toggleDirectTouch()
        let trackpadAgain = await waitUntil(3) { !root.trackpad.isHidden && !root.cursor.isHidden }
        XCTAssertTrue(trackpadAgain)
        mouseButton.sendActions(for: .touchUpInside)
        let mouseOpenedFromTrackpad = await waitUntil(3) {
            root.trackpad.controllerVisible && !root.cursor.isHidden
        }
        XCTAssertTrue(mouseOpenedFromTrackpad)
        dockButton.sendActions(for: .touchUpInside)
        let trackpadPreserved = await waitUntil(3) {
            !root.trackpad.controllerVisible && !root.trackpad.isHidden && !root.cursor.isHidden
        }
        XCTAssertTrue(trackpadPreserved)

        let lockButton = try XCTUnwrap(findView(UIButton.self, id: "liveFloatingLock",
                                                in: root.pointerTools))
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(root.lockedDisplay)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        let lockedPicker = try await openTouchSettings(root)
        XCTAssertFalse(lockedPicker.isEnabled)
        XCTAssertEqual(lockedPicker.selectedSegmentIndex, 0)
        await dismissTouchSettings(root)
        XCTAssertTrue(root.lockedDisplay)
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertFalse(root.lockedDisplay)
        let trackpadAfterUnlock = await waitUntil(3) {
            !root.trackpad.isHidden && !root.cursor.isHidden
        }
        XCTAssertTrue(trackpadAfterUnlock)

        root.toggleDirectTouch()
        let directAfterUnlock = await waitUntil(3) {
            root.trackpad.isHidden && root.cursor.isHidden
        }
        XCTAssertTrue(directAfterUnlock)
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(root.lockedDisplay)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        lockButton.sendActions(for: .touchUpInside)
        XCTAssertFalse(root.lockedDisplay)
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)

        root.toggleDirectTouch()
        let trackpadBeforeStop = await waitUntil(3) {
            !root.trackpad.isHidden && !root.cursor.isHidden
        }
        XCTAssertTrue(trackpadBeforeStop)
        root.stop()
        root.view.layoutIfNeeded()
        XCTAssertTrue(root.trackpad.isHidden)
        XCTAssertTrue(root.cursor.isHidden)
        root.start(true, desktopOverride: true)
        let nextSite = try XCTUnwrap(root.console)
        _ = try await loaded(nextSite)
        root.view.layoutIfNeeded()
        let newSessionDirect = await waitUntil(5) {
            nextSite.isDesktopActive && root.trackpad.isHidden && root.cursor.isHidden
        }
        XCTAssertTrue(newSessionDirect)
    }

    func testPractice() async throws {
        let site = Console(practice: true)
        let root = try desktop()
        site.container.frame = root.view.bounds
        root.view.addSubview(site.container)
        defer { site.close() }
        site.open()
        let web = try await loaded(site)
        func probe(_ expr: String) async throws -> String {
            try await web.evaluateJavaScript(expr) as? String ?? "?"
        }
        site.send(Command(op: "down", button: 2))
        site.send(Command(op: "up", button: 2))
        let right = try await probe("document.body.dataset.result")
        XCTAssertEqual(right, "右键成功")
        site.send(Command(op: "wheel", y: 120))
        let scroll = try await probe("document.body.dataset.result")
        XCTAssertEqual(scroll, "滚轮刻度  1")
        site.send(Command(op: "wheel", x: 120))
        let horizontal = try await probe("document.body.dataset.result")
        XCTAssertEqual(horizontal, "水平滚轮  1")
        site.send(Command(op: "wheel", x: -240, y: 120))
        let both = try await probe("document.body.dataset.result")
        XCTAssertEqual(both, "滚轮 X -1 · Y 2")
        let width = try await web.evaluateJavaScript("innerWidth") as? Double ?? 0
        site.send(Command(op: "move", x: -0.16 * width))
        site.send(Command(op: "down"))
        let held = try await probe("document.body.dataset.held")
        XCTAssertEqual(held, "true")
        site.send(Command(op: "move", x: 0.46 * width))
        site.send(Command(op: "up"))
        let drag = try await probe("document.body.dataset.result")
        XCTAssertTrue(drag.contains("拖放成功"), drag)
        site.send(Command(op: "hide"))
        let released = try await probe("document.body.dataset.held")
        XCTAssertEqual(released, "false")
    }
}
