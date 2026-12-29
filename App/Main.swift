import UIKit
import VisionKit
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        Diagnostics.shared.record(.memoryWarning)
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let access = AppAccess()
    func applyTheme(_ theme: AppTheme) {
        ThemeManager.apply(theme, to: window)
    }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        Diagnostics.shared.record(.launch)
        let win = UIWindow(windowScene: scene)
        win.rootViewController = Desktop()
        ThemeManager.apply(ThemeManager.current, to: win)
        win.makeKeyAndVisible()
        window = win
        access.attach(win)
    }
    func sceneWillResignActive(_ scene: UIScene) {
        Diagnostics.shared.record(.sceneInactive)
        (window?.rootViewController as? Desktop)?.sceneInactive()
    }
    func sceneDidEnterBackground(_ scene: UIScene) {
        access.lockIfNeeded()
        (window?.rootViewController as? Desktop)?.sceneBackground()
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        Diagnostics.shared.record(.sceneActive)
        access.activate()
    }
}

func textLabel(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular, _ color: UIColor = ThemePalette.text) -> UILabel {
    let v = UILabel()
    v.font = .systemFont(ofSize: size, weight: weight)
    v.textColor = color
    v.text = text
    v.numberOfLines = 0
    return v
}
func action(_ icon: String, _ title: String, _ callback: @escaping () -> Void) -> UIButton {
    var style = UIButton.Configuration.plain()
    style.image = UIImage(systemName: icon)
    style.baseForegroundColor = .white
    style.contentInsets = .zero
    let button = UIButton(configuration: style, primaryAction: UIAction { _ in callback() })
    button.accessibilityLabel = title
    return button
}

final class DesktopNotice: UILabel {
    private var padding: CGFloat = 0

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: padding, dy: 0))
    }

    func place(in area: CGRect, beside toolbar: CGRect?, restore: CGRect?) {
        textColor = ThemePalette.text
        backgroundColor = ThemePalette.card.withAlphaComponent(toolbar == nil ? 0.96 : 0.65)
        layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        guard let toolbar else {
            padding = 0
            frame = CGRect(x: area.minX + 10, y: area.minY + 12, width: max(0, area.width - 20), height: 65)
            return
        }
        padding = 12
        // Leave room for the entire toolbar, including extra columns above a keyboard.
        var right = toolbar.minX - 10
        var bottom = area.maxY
        var bottomMargin: CGFloat = 20
        if right - area.minX < 210 && toolbar.minY - area.minY >= 90 {
            right = area.maxX - 60
            bottom = toolbar.minY - 8
            bottomMargin = 0
        }
        func fit(from left: CGFloat) -> CGRect {
            let maxWidth = min(360, right - left)
            guard maxWidth > 2 * padding, area.height > 0 else { return .zero }
            let size = sizeThatFits(CGSize(width: maxWidth - 2 * padding, height: .greatestFiniteMagnitude))
            let width = min(maxWidth, ceil(size.width) + 2 * padding)
            let height = min(bottom - area.minY, ceil(size.height) + 20)
            return CGRect(x: (left + right - width) / 2, y: max(area.minY, bottom - bottomMargin - height),
                          width: width, height: height)
        }
        let proposed = fit(from: area.minX + 10)
        if let restore, proposed.intersects(restore) {
            frame = fit(from: restore.maxX + 8)
        } else {
            frame = proposed
        }
    }
}

final class Desktop: UIViewController, UIGestureRecognizerDelegate {
    private var profile = RemotePreferences()
    private var wideLayout: Bool?
    private var connectionMarked = false
    private let monitor = SessionMonitor()
    private let metrics = UILabel()
    private let stopRecording = UIButton(type: .system)
    private var foreground = true
    var configureLock: () -> Void = {}

    func openSavedDevice(_ url: URL) -> Bool {
        guard foreground, console == nil, presentedViewController == nil else { return false }
        return home.openSavedDevice(url)
    }

    private func saveButtons() {
        guard let wideLayout, profile.key != nil else { return }
        var saved = profile.layout(wide: wideLayout)
        saved.lockY = pointerTools.positions.lock
        saved.mouseY = pointerTools.positions.mouse
        profile.save(saved, wide: wideLayout)
    }

    private func selectLayout() {
        guard let console, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let wide = view.bounds.width > view.bounds.height
        guard wideLayout != wide else { return }
        saveButtons()
        wideLayout = wide
        console.useLayout(profile, wide: wide)
        if profile.key != nil { pointerTools.restorePositions(profile.layout(wide: wide)) }
    }
    let trackpad = Trackpad()
    let lockedSurface = LockedTouchSurface()
    let cursor = NativeCursorView()
    let hardware = Hardware(frame:.zero)
    let floating = LiveFloatingControl()
    let pointerTools = PointerTools()
    private var restoreDirectAfterMouse = false
    private var capturing = false
    private weak var snapshotPreview: DesktopSnapshotController?
    private var nativeModeSent: Bool?
    let home = Home()
    let message = DesktopNotice()
    private let mouseFeedback = MouseFeedback(frame: .zero)

    private func indicateMouse(_ action: MouseAction) {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading,
              trimView == nil, presentedViewController == nil, message.isHidden else { return }
        mouseFeedback.show(action, in: feedbackArea)
    }
    private var feedbackArea: CGRect {
        guard let frame = pointerTools.restoreFrame else { return usable }
        let start = pointerTools.convert(frame, to: view).maxX + 4
        return CGRect(x: start, y: usable.minY, width: max(0, usable.maxX - start), height: usable.height)
    }
    let loader = UIActivityIndicatorView(style: .medium)
    private(set) var console: Console?
    private var directTouch = true
    private(set) var lockedDisplay = false
    private var directTouchBeforeLock = false
    private var directLongPressActive = false
    private var directWheelActive = false
    private var directWheelTracker = DesktopWheelTracker()
    private var lockedDragActive = false
    private var lockedWheelActive = false
    private var lockedWheelTracker = DesktopWheelTracker()
    private var lockedZoomActive = false
    private var lockedZoomAccumulator = LockedZoomAccumulator()
    private(set) var pointer = CGPoint(x: 0.5, y: 0.5)
    private var initialPointerPending = false
    private(set) var manualBounds: CGRect?
    private var manualRevision: Int?
    private var manualViewport: CGSize?
    private var trimView: ScreenTrimView?
    private var editorRevision: Int?
    private var editorViewport: CGSize?
    private var lastPreview: (point: CGPoint, viewport: CGRect, bounds: CGRect, revision: Int)?
    private var dismissTask: DispatchWorkItem?
    private var externalInputEvents = 0
    private var lastLoggedViewportSize = CGSize.zero
    private var blankMenuGesture: UITapGestureRecognizer?
    private var embeddedKeys: Keys?
    private var refreshing = false
    private var refreshAgain = false
    private let prefs = UserDefaults.standard
    var keyboardPanel: Keys? { embeddedKeys }
    lazy var exit = action("rectangle.portrait.and.arrow.right", "退出控制台") { [weak self] in self?.stop() }
    lazy var menu = action("line.3.horizontal", "菜单") { [weak self] in self?.showMenu() }
    override var prefersStatusBarHidden: Bool { console != nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        prefs.register(defaults: ["trackpadSpeed": 1.0,"trackpadScrollSpeed": 1.0,
                                  "trackpadLeftHanded": false,"trackpadLoupe": true])
        view.addSubview(home)
        home.portal = { [weak self] in self?.start(false) }
        home.relay = { [weak self] url in
            guard let self else { return }
            self.start(false, relay: url, deviceIdentity: self.home.cloudHome.openedIdentity)
        }
        home.practice = { [weak self] in self?.start(true, desktopOverride: true) }
        home.local = { [weak self] url in
            self?.start(false, local: url, deviceIdentity: DeviceCredentialIdentity.local(url: url))
        }
        home.clear = { [weak self] in self?.confirmClear() }
        home.prefs = { [weak self] in self?.settings() }
        home.configureLock = { [weak self] in self?.configureLock() }
        home.help = { [weak self] in self?.showGestureHelp() }
        home.logs = { [weak self] in self?.showLogs() }
        home.coffee = { [weak self] in
            let sheet = UINavigationController(rootViewController: CoffeeController())
            sheet.sheetPresentationController?.prefersGrabberVisible = true
            self?.present(sheet, animated: true)
        }
        home.onLogoutWeb = { [weak self] in self?.clearCloudWebData() }
        for b in [exit, menu] {
            b.layer.cornerRadius = 22; b.layer.cornerCurve = .circular; b.clipsToBounds = true
            b.backgroundColor = UIColor(white:0.14,alpha:0.86)
        }
        exit.configuration?.baseForegroundColor = ThemePalette.danger
        message.font = .systemFont(ofSize: 14, weight: .medium)
        message.numberOfLines = 0
        message.textAlignment = .center
        message.layer.cornerRadius = 14
        message.layer.borderWidth = 0.7
        message.isOpaque = false
        message.clipsToBounds = true
        message.isHidden = true
        message.isUserInteractionEnabled = false
        loader.color = mint
        floating.onKeyboard = { [weak self] in self?.keyboard() }
        pointerTools.onRestore = { [weak self] in
            guard let self, self.trimView == nil, !self.lockedDisplay,
                  let restored = self.console?.fitDesktop(keeping: self.pointer) else { return }
            self.pointer = restored
            self.refresh()
        }
        pointerTools.onMouse = { [weak self] in self?.openVirtualMouse() }
        pointerTools.onMove = { [weak self] in self?.layoutTrackpad() }
        trackpad.onDock = { [weak self] in self?.dockVirtualMouse() }
        trackpad.setControllerVisible(false)
        floating.onStatus = { [weak self] in
            guard let self, self.presentedViewController == nil else { return }
            self.showStatus()
        }
        floating.onSession = { [weak self] in self?.showSessionSettings() }
        floating.onMore = { [weak self] in self?.showMenu() }
        pointerTools.onLock = { [weak self] in self?.toggleLockedDisplay() }
        floating.onExpansionChanged = { [weak self] _ in self?.layoutFloating(animated: true) }
        [hardware, trackpad, cursor, exit, menu, message, pointerTools, floating, mouseFeedback, loader].forEach(view.addSubview)
        metrics.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        metrics.textColor = .white
        metrics.textAlignment = .center
        metrics.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        metrics.layer.cornerRadius = 12
        metrics.clipsToBounds = true
        metrics.adjustsFontSizeToFitWidth = true
        metrics.isHidden = true
        view.addSubview(metrics)
        monitor.onUpdate = { [weak self] value in
            self?.metrics.text = value
            self?.metrics.isHidden = value == nil
        }
        monitor.onNotice = { [weak self] text in self?.toast(text) }
        stopRecording.setTitle("◼ 停止录屏", for: .normal)
        stopRecording.setTitleColor(.white, for: .normal)
        stopRecording.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        stopRecording.backgroundColor = .systemRed
        stopRecording.layer.cornerRadius = 18
        stopRecording.isHidden = true
        stopRecording.addAction(UIAction { [weak self] _ in
            guard let self, let video = self.console?.deviceSession?.remoteVideo, video.isRecording else { return }
            video.toggleRecording(from: self)
        }, for: .touchUpInside)
        view.addSubview(stopRecording)
        hardware.send = { [weak self] c in
            guard let self else { return }
            self.externalInputEvents += 1
            guard let site = self.console else { return }
            if c.op == "point", site.isDesktopActive, site.ready, !site.loading, self.trimView == nil {
                let bounds = self.pointerBounds
                self.pointer = CGPoint(x: min(bounds.maxX, max(bounds.minX, c.x)),
                                       y: min(bounds.maxY, max(bounds.minY, c.y)))
                self.lastPreview = nil
                self.layoutTrackpad()
                self.updateNativeCursor()
                site.send(Command(op: "point", x: self.pointer.x, y: self.pointer.y))
                return
            }
            site.send(c)
        }
        hardware.allowsTouch = { [weak self] view in
            guard let self, let view, view.isDescendant(of: self.trackpad) else { return true }
            return !self.trackpad.isControllerTouch(view)
        }
        trackpad.mouseFeedback = { [weak self] action in self?.indicateMouse(action) }
        lockedSurface.onHoldReady = { [weak self] in self?.indicateMouse(.rightClick) }
        trackpad.onRelativeMove = { [weak self] delta in self?.follow(delta) }
        trackpad.onButton = { [weak self] button, down in
            self?.trackpadButton(button, down: down)
        }
        trackpad.onClick = { [weak self] count in self?.clickCurrent(count: count) }
        trackpad.onScrollStep = { [weak self] steps in self?.scrollBy(steps: steps) }
        trackpad.onScrollSummary = { ticks, durationMs in
            Diagnostics.shared.record(.trackpadScroll(ticks: ticks, durationMs: durationMs))
        }
        trackpad.onGestureSummary = { kind, steps, durationMs in
            Diagnostics.shared.record(.trackpadGesture(kind: kind, steps: steps, durationMs: durationMs))
        }
        trackpad.onDirectTap = { [weak self] point, count in
            self?.directTapFromTrackpad(at: point, count: count)
        }
        trackpad.onRightClick = { [weak self] in self?.rightClickCurrent() }
        trackpad.onWheel = { [weak self] x, y in self?.scrollBy(x: x, y: y) }
        trackpad.onWheelEnded = {}
        trackpad.onPinchBegan = { [weak self] point in
            guard let self, let site = self.console else { return }
            site.trackpadPinchBegan(at: site.container.convert(point, from: self.trackpad))
        }
        trackpad.onPinchChanged = { [weak self] scale, point in
            guard let self, let site = self.console else { return }
            site.trackpadPinchChanged(scale, at: site.container.convert(point, from: self.trackpad))
        }
        trackpad.onPinchEnded = { [weak self] in self?.console?.trackpadPinchEnded() }
        trackpad.onPanBegan = { [weak self] in self?.console?.trackpadPanBegan() }
        trackpad.onPanChanged = { [weak self] translation in self?.console?.trackpadPanChanged(translation) }
        trackpad.onPanEnded = { [weak self] in self?.console?.trackpadPanEnded() }
        trackpad.pointerLocation = { [weak self] in self?.pointerInTrackpad() ?? .zero }
        trackpad.snapshotProvider = { [weak self] point, completion in
            guard let self, let site = self.console else { completion(nil); return }
            let containerPoint = site.container.convert(point, from: self.trackpad)
            site.snapshotForLoupe(atContainerPoint: containerPoint, completion: completion)
        }
        let blank = UITapGestureRecognizer(target: self, action: #selector(blankMenu(_:)))
        blank.numberOfTapsRequired = 1
        blank.numberOfTouchesRequired = 1
        blank.cancelsTouchesInView = false
        blank.delegate = self
        view.addGestureRecognizer(blank)
        blankMenuGesture = blank
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged(_:)),
                                               name: .appThemeChanged, object: nil)
        lockedSurface.isHidden = true
        lockedSurface.isUserInteractionEnabled = false
        lockedSurface.isPointAllowed = { [weak self] point in self?.lockedPointAllowed(point) ?? false }
        lockedSurface.onTap = { [weak self] point in self?.lockedTap(at: point) }
        lockedSurface.onRightTap = { [weak self] point in self?.lockedRightTap(at: point) }
        lockedSurface.onDragBegan = { [weak self] point in self?.lockedDragBegan(at: point) }
        lockedSurface.onDragMoved = { [weak self] point in self?.lockedDragMoved(to: point) }
        lockedSurface.onDragEnded = { [weak self] in self?.lockedDragEnded() }
        lockedSurface.onScrollBegan = { [weak self] point in self?.lockedScrollBegan(at: point) }
        lockedSurface.onScrollDelta = { [weak self] delta in self?.lockedScrollDelta(delta) }
        lockedSurface.onScrollEnded = { [weak self] in self?.lockedScrollEnded() }
        lockedSurface.onZoomBegan = { [weak self] point in self?.lockedZoomBegan(at: point) }
        lockedSurface.onZoomChanged = { [weak self] scale, point in self?.lockedZoomChanged(scale: scale, at: point) }
        lockedSurface.onZoomEnded = { [weak self] in self?.lockedZoomEnded() }
        lockedSurface.onThreeSwipe = { [weak self] swipe in self?.lockedThreeSwipe(swipe) }
        lockedSurface.onFourSwipe = { [weak self] swipe in self?.lockedFourSwipe(swipe) }
        refresh()
    }
    @objc private func themeChanged(_ notification: Notification) {
        refresh()
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .direct || touch.type == .pencil else { return false }
        guard !lockedDisplay else { return false }
        guard let site = console, site.isDesktopActive, presentedViewController == nil else { return false }
        let location = touch.location(in: view)
        if let keys = embeddedKeys, keys.view.frame.contains(location) { return false }
        if !floating.isHidden, floating.frame.contains(location) { return false }
        if !pointerTools.isHidden, pointerTools.point(inside: pointerTools.convert(location, from: view), with: nil) { return false }
        if gestureRecognizer === blankMenuGesture {
            return !usable.contains(location)
        }
        return true
    }
    @objc private func blankMenu(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, console?.isDesktopActive == true else { return }
        showMenu()
    }
    private func clearCloudWebData(completion: (() -> Void)? = nil) {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {
            DispatchQueue.main.async { completion?() }
        }
    }
    private func confirmClear() {
        let dialog = UIAlertController(title: "清除本机云登录数据？",
            message: "将退出原生登录、删除保存的账号、会话令牌、已记住的云密码和设备管理员密码，并清除此 App 的网页缓存、Cookie 和登录信息。再次连接需要重新登录，不会解绑 RM10。", preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "取消", style: .cancel))
        dialog.addAction(UIAlertAction(title: "清除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.home.isUserInteractionEnabled = false
            let cleared = self.home.cloudHome.forgetSession()
            Diagnostics.shared.record(.clearLocalData(cleared))
            self.clearCloudWebData { [weak self] in
                self?.home.isUserInteractionEnabled = true
                self?.toast(cleared ? "已清除本机云登录数据" : "云网页数据已清除，但钥匙串中的登录信息可能未删除")
            }
        })
        present(dialog, animated: true)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.safeAreaLayoutGuide.layoutFrame
        let loggedSize = CGSize(width: CGFloat(Int(bounds.width.rounded())), height: CGFloat(Int(bounds.height.rounded())))
        if loggedSize != lastLoggedViewportSize {
            lastLoggedViewportSize = loggedSize
            Diagnostics.shared.record(.viewport(width: Int(loggedSize.width), height: Int(loggedSize.height),
                                                landscape: bounds.width > bounds.height))
        }
        home.frame = bounds
        exit.frame = CGRect(x:bounds.minX+12,y:bounds.minY+4,width:44,height:44)
        menu.frame = CGRect(x:bounds.maxX-56,y:bounds.minY+4,width:44,height:44)
        loader.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if let keys = embeddedKeys, !keys.usesSystemInput { keys.view.frame = keyboardFrame }
        selectLayout()
        stopRecording.frame = CGRect(x: bounds.midX - 48, y: bounds.minY + 6, width: 96, height: 36)
        let hudWidth = max(0, min(210, bounds.width - 126))
        metrics.frame = CGRect(x: bounds.midX - hudWidth / 2, y: bounds.minY + 56, width: hudWidth, height: 24)
        console?.container.frame = contentFrame
        lockedSurface.frame = contentFrame
        trackpad.frame = contentFrame
        hardware.frame = contentFrame
        console?.containerDidResize()
        clearTrimIfStale()
        guard trimView == nil else { return }
        applyInitialPointerIfNeeded()
        layoutTrackpad()
        layoutFloating()
        layoutTrackpad()
        updateNativeCursor()
    }
    private var usable: CGRect {
        view.safeAreaLayoutGuide.layoutFrame
    }
    private var compactKeyboardHeight: CGFloat {
        Keys.compactPanelHeight(for: view.bounds.size)
    }
    private var keyboardFrame: CGRect {
        guard embeddedKeys != nil else { return .zero }
        let height = compactKeyboardHeight
        return CGRect(x: view.bounds.minX, y: view.bounds.maxY - height, width: view.bounds.width, height: height)
    }
    private var contentFrame: CGRect {
        guard let keys = embeddedKeys else { return usable }
        let bottom = min(usable.maxY, keys.usesSystemInput ? keys.view.frame.minY : keyboardFrame.minY)
        return CGRect(x: usable.minX, y: usable.minY, width: usable.width, height: max(0, bottom - usable.minY))
    }
    private var activeViewport: CGRect {
        if let frame = console?.container.frame, frame.width > 1, frame.height > 1 { return frame }
        return contentFrame
    }
    private var visibleDesktopRect: CGRect {
        let viewport = activeViewport
        let bounds = pointerBounds
        return CGRect(x: viewport.minX + bounds.minX * viewport.width,
                      y: viewport.minY + bounds.minY * viewport.height,
                      width: bounds.width * viewport.width,
                      height: bounds.height * viewport.height)
    }
    private var reportedBounds: CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard let raw = console?.visibleBounds else { return unit }
        let x = raw.minX, y = raw.minY, w = raw.width, h = raw.height
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite, w > 0, h > 0 else { return unit }
        let left = min(1, max(0, x)), top = min(1, max(0, y))
        let width = min(w, 1 - left), height = min(h, 1 - top)
        guard width > 0, height > 0 else { return unit }
        return CGRect(x: left, y: top, width: width, height: height)
    }
    private var pointerBounds: CGRect {
        let visible = reportedBounds
        guard let trim = manualBounds else { return visible }
        let clipped = trim.intersection(visible)
        return clipped.isNull || clipped.width <= 0.0001 || clipped.height <= 0.0001 ? visible : clipped
    }
    private func clearTrimIfStale() {
        let revision = console?.boundsRevision
        let size = activeViewport.size
        let ready = console?.ready == true
        if manualBounds != nil && (!ready || manualRevision != revision || manualViewport != size) {
            manualBounds = nil
            manualRevision = nil
            manualViewport = nil
            lastPreview = nil
        }
        if trimView != nil && (!ready || editorRevision != revision || editorViewport != size) {
            closeTrim()
            lastPreview = nil
        }
    }
    private func clearManualTrim() {
        manualBounds = nil
        manualRevision = nil
        manualViewport = nil
        lastPreview = nil
        closeTrim()
    }
    private func closeTrim() {
        guard let editor = trimView else { return }
        editor.removeFromSuperview()
        trimView = nil
        editorRevision = nil
        editorViewport = nil
    }
    private func clampPointer() {
        let bounds = pointerBounds
        pointer.x = min(bounds.maxX, max(bounds.minX, pointer.x))
        pointer.y = min(bounds.maxY, max(bounds.minY, pointer.y))
    }
    private func applyInitialPointerIfNeeded() {
        guard initialPointerPending, console != nil else { return }
        let viewport = activeViewport
        guard view.bounds.width > 1, view.bounds.height > 1,
              viewport.width > 1, viewport.height > 1,
              let site = console, site.ready, !site.loading, site.isDesktopActive else { return }
        initialPointerPending = false
        let bounds = pointerBounds
        pointer = CGPoint(x: bounds.midX, y: bounds.midY)
        clampPointer()
        lastPreview = nil
    }
    private func pointerInTrackpad() -> CGPoint {
        let viewport = activeViewport
        guard viewport.width > 1, viewport.height > 1 else { return .zero }
        let tip = CGPoint(x: viewport.minX + pointer.x * viewport.width,
                          y: viewport.minY + pointer.y * viewport.height)
        return trackpad.convert(tip, from: view)
    }
    private func layoutTrackpad() {
        guard trackpad.bounds.width > 1, trackpad.bounds.height > 1 else { return }
        clampPointer()
        let desktopLocal = trackpad.convert(visibleDesktopRect, from: view)
        var avoid: [CGRect] = []
        if !pointerTools.isHidden {
            avoid += pointerTools.occupied.map { trackpad.convert($0, from: pointerTools) }
        }
        if !floating.isHidden, floating.bounds.width > 1 {
            let size = expandedFloatingSize
            let expandedRect = CGRect(x: floating.frame.maxX - size.width, y: floating.frame.maxY - size.height,
                                      width: size.width, height: size.height)
            avoid.append(trackpad.convert(expandedRect, from: view))
        }
        if !exit.isHidden { avoid.append(trackpad.convert(exit.frame, from: view)) }
        if !menu.isHidden { avoid.append(trackpad.convert(menu.frame, from: view)) }
        trackpad.avoidFrames = avoid
        trackpad.configure(visibleDesktop: desktopLocal)
    }
    private func routeHardwareInput(liveDesktop: Bool) {
        let surface: UIView?
        if capturing, liveDesktop, !lockedDisplay, trimView == nil,
           let site = console, site.isDesktopActive, site.ready, !site.loading {
            if !trackpad.isHidden {
                surface = trackpad
            } else if !site.overlay.isHidden {
                surface = site.overlay
            } else {
                surface = nil
            }
        } else {
            surface = nil
        }
        let activeCapture = capturing && liveDesktop
        trackpad.physicalCaptureActive = activeCapture
        console?.overlay.physicalCaptureActive = activeCapture
        hardware.passesTouchesThrough = surface != nil
        hardware.routeRecognizers(to: surface)
    }
    private var expandedFloatingSize: CGSize {
        floating.expandedSize(in: CGSize(width: max(44, contentFrame.width - 12),
                                         height: max(44, contentFrame.height - 12 - 100)))
    }
    private func layoutFloating(animated: Bool = false) {
        defer { layoutMessage() }
        guard console?.isDesktopActive == true, trimView == nil, contentFrame.width > 1, contentFrame.height > 1 else {
            floating.isHidden = true
            pointerTools.isHidden = true
            return
        }
        floating.isHidden = false
        floating.alpha = 1
        let area = contentFrame
        let margin: CGFloat = 6
        floating.sessionAvailable = console?.isNativeTransport == true
        let size = floating.isExpanded ? expandedFloatingSize : CGSize(width: 44, height: 44)
        let width = size.width
        let height = size.height
        let rightInset: CGFloat = (area.height < 140 && area.width >= width + 64) ? 52 : 0
        let x = area.maxX - margin - rightInset - width
        let target = CGRect(x: x, y: area.maxY - margin - height, width: width, height: height)
        pointerTools.isHidden = false
        pointerTools.place(in: area, locked: lockedDisplay,
                           mouseVisible: !trackpad.isHidden && trackpad.controllerVisible,
                           needsFit: console?.desktopPresentation?.needsFit == true, avoiding: target)
        if !mouseFeedback.isHidden { mouseFeedback.place(in: feedbackArea) }
        if animated, !UIAccessibility.isReduceMotionEnabled, floating.frame != target {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                self.floating.frame = target
                self.floating.layoutIfNeeded()
            }
        } else {
            floating.frame = target
            floating.setNeedsLayout()
            floating.layoutIfNeeded()
        }
    }
    private func updateNativeCursor() {
        guard trimView == nil, !directTouch, !lockedDisplay, !trackpad.isHidden,
              let site = console, site.ready, !site.loading,
              site.isDesktopActive else {
            cursor.isHidden = true
            return
        }
        let viewport = activeViewport
        let bounds = pointerBounds
        let clip = visibleDesktopRect
        guard clip.width >= 1, clip.height >= 1 else { cursor.isHidden = true; return }
        let tip = CGPoint(x: viewport.minX + (min(bounds.maxX, max(bounds.minX, pointer.x))) * viewport.width,
                          y: viewport.minY + (min(bounds.maxY, max(bounds.minY, pointer.y))) * viewport.height)
        cursor.isHidden = false
        cursor.update(clip: clip, tip: tip, pixelScale: 1)
    }
    private func follow(_ delta: CGPoint) {
        let viewport = activeViewport
        guard viewport.width > 1, viewport.height > 1, trimView == nil,
              let site = console, site.ready, !site.loading, site.isDesktopActive else { return }
        let bounds = pointerBounds
        pointer.x = min(bounds.maxX, max(bounds.minX, pointer.x + delta.x / viewport.width))
        pointer.y = min(bounds.maxY, max(bounds.minY, pointer.y + delta.y / viewport.height))
        if site.deviceSession?.relativeHID == true {
            site.send(Command(op: "relative", x: delta.x, y: delta.y))
            site.send(Command(op: "preview", x: pointer.x, y: pointer.y))
        } else {
            syncPointerMove(force: true)
        }
        updateNativeCursor()
    }
    private func trackpadButton(_ button: Int, down: Bool) {
        guard trimView == nil, let console, console.ready, !console.loading else { return }
        if down {
            syncPointerMove(force: true)
            console.send(Command(op: "down", button: button))
        } else {
            console.send(Command(op: "up", button: button))
        }
        if let kind = InputButtonKind(rawValue: button == 0 ? "left" : (button == 2 ? "right" : "")) {
            Diagnostics.shared.record(.trackpadButton(kind: kind, down: down))
        }
    }
    private func clickCurrent(count: Int) {
        guard !lockedDisplay, trimView == nil, let console, console.ready, !console.loading else { return }
        syncPointerMove(force: true)
        let taps = max(1, min(2, count))
        for _ in 0..<taps {
            console.send(Command(op: "down", button: 0))
            console.send(Command(op: "up", button: 0))
        }
    }
    private func rightClickCurrent() {
        guard !lockedDisplay, trimView == nil, let console, console.ready, !console.loading else { return }
        syncPointerMove(force: true)
        console.send(Command(op: "down", button: 2))
        console.send(Command(op: "up", button: 2))
    }
    private func scrollBy(steps: Int) {
        scrollBy(x: 0, y: steps)
    }
    private func scrollBy(x stepsX: Int, y stepsY: Int) {
        guard trimView == nil, let console, console.ready, !console.loading,
              stepsX != 0 || stepsY != 0 else { return }
        let boundedX = max(-8, min(8, stepsX))
        let boundedY = max(-8, min(8, stepsY))
        console.send(Command(op: "wheel", x: CGFloat(boundedX * 120), y: CGFloat(boundedY * 120)))
    }
    private func syncPointerMove(force: Bool = false) {
        guard trimView == nil, let console, console.ready else { return }
        clampPointer()
        let viewport = activeViewport
        let bounds = pointerBounds
        let revision = console.boundsRevision
        guard viewport.width > 1, viewport.height > 1 else { return }
        if !force, let last = lastPreview, last.point == pointer, last.viewport == viewport,
           last.bounds == bounds, last.revision == revision { return }
        lastPreview = (point: pointer, viewport: viewport, bounds: bounds, revision: revision)
        console.send(Command(op: "point", x: pointer.x, y: pointer.y))
    }
    private func syncPreview(force: Bool) {
        guard trimView == nil, let console, console.ready else { return }
        clampPointer()
        let viewport = activeViewport
        let bounds = pointerBounds
        let revision = console.boundsRevision
        guard viewport.width > 1, viewport.height > 1 else { return }
        if !force, let last = lastPreview, last.point == pointer, last.viewport == viewport,
           last.bounds == bounds, last.revision == revision { return }
        lastPreview = (point: pointer, viewport: viewport, bounds: bounds, revision: revision)
        console.send(Command(op: "preview", x: pointer.x, y: pointer.y))
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        suspend()
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.refresh() }
    }
    func start(_ practice: Bool, local: URL? = nil, relay: URL? = nil,
               deviceIdentity: DeviceCredentialIdentity? = nil, desktopOverride: Bool = false) {
        stop()
        profile = RemotePreferences(deviceIdentity)
        directTouch = true
        restoreDirectAfterMouse = false
        directTouchBeforeLock = false
        pointer = CGPoint(x: 0.5, y: 0.5)
        initialPointerPending = true
        clearManualTrim()
        lastPreview = nil
        nativeModeSent = nil
        cursor.isHidden = true
        let site = Console(practice: practice, local: local, relay: relay,
                           deviceIdentity: deviceIdentity, desktopOverride: desktopOverride)
        console = site
        selectLayout()
        view.insertSubview(site.container, belowSubview: hardware)
        view.insertSubview(trackpad, aboveSubview: site.container)
        view.insertSubview(lockedSurface, aboveSubview: site.container)
        site.container.frame = usable
        trackpad.frame = contentFrame
        lockedSurface.frame = contentFrame
        site.mouseFeedback = { [weak self] action in self?.indicateMouse(action) }
        site.stateChanged = { [weak self] in self?.refresh() }
        site.failed = { [weak self] msg in self?.toast(msg) }
        site.onMenuRequest = { [weak self] in self?.showMenu() }
        site.onDirectTap = { [weak self] point, count in self?.directTap(at: point, count: count) }
        site.onDirectRightTap = { [weak self] point in self?.directRightTap(at: point) }
        site.onDirectLongPressBegan = { [weak self] point in self?.directLongPressBegan(at: point) }
        site.onDirectLongPressMoved = { [weak self] point in self?.directLongPressMoved(to: point) }
        site.onDirectLongPressEnded = { [weak self] in self?.directLongPressEnded() }
        site.onDirectScrollBegan = { [weak self] point in self?.directScrollBegan(at: point) }
        site.onDirectScrollDelta = { [weak self] delta in self?.directScrollDelta(delta) }
        site.onDirectScrollEnded = { [weak self] in self?.directScrollEnded() }
        site.onRetryNative = { [weak self, weak site] in
            guard let self, let site, self.console === site else { return }
            self.presentNativeLogin(for: site)
        }
        site.relayRefresh = { [weak self, weak site] current, completion in
            guard let self, let site, self.console === site else {
                completion(.failure(.cancelled))
                return
            }
            self.home.cloudHome.refreshRelayAccess(expectedOrigin: current, completion: completion)
        }
        site.relayRefreshCancel = { [weak self] in self?.home.cloudHome.cancelRelayRefresh() }
        site.onExitConsole = { [weak self] in self?.stop() }
        site.open()
        refresh()
        if site.canUseNative, site.isNativeTransport {
            presentNativeLogin(for: site)
        }
    }
    private func presentNativeLogin(for site: Console) {
        guard console === site, let identity = site.deviceIdentity,
              presentedViewController == nil else { return }
        let sheet = AdminPasswordSheet(identity: identity, filler: site, purpose: .nativeWebRTC)
        sheet.isModalInPresentation = true
        sheet.onCancel = { [weak self, weak site] in
            guard let self, let site, self.console === site else { return }
            self.stop()
        }
        sheet.onFallback = { [weak self, weak site] in
            guard let self, let site, self.console === site else { return }
            site.switchToWebKit(fullPage: false)
        }
        present(sheet, animated: true)
    }
    private func directTapFromTrackpad(at point: CGPoint, count: Int) {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading,
              trimView == nil else { return }
        let rootPoint = trackpad.convert(point, to: view)
        let containerPoint = site.container.convert(rootPoint, from: view)
        let size = site.container.bounds.size
        guard size.width > 1, size.height > 1 else { return }
        directTap(at: CGPoint(x: containerPoint.x / size.width, y: containerPoint.y / size.height),
                  count: count, fromTrackpad: true)
    }
    private struct DirectPointerTarget {
        let site: Console
        let bounds: CGRect
        let pointer: CGPoint
    }
    private func directPointerTarget(at normalized: CGPoint,
                                     fromTrackpad: Bool = false) -> DirectPointerTarget? {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading,
              trimView == nil,
              normalized.x.isFinite, normalized.y.isFinite else { return nil }
        let containerSize = site.container.bounds.size
        guard containerSize.width > 1, containerSize.height > 1 else { return nil }
        let containerPoint = CGPoint(x: normalized.x * containerSize.width,
                                     y: normalized.y * containerSize.height)
        let rootPoint = site.container.convert(containerPoint, to: view)
        if let keys = embeddedKeys, keys.view.frame.contains(rootPoint) { return nil }
        if let presented = presentedViewController {
            guard let keys = presented as? Keys, keys.isViewLoaded, keys.view.window != nil else { return nil }
            let keysPoint = keys.view.convert(rootPoint, from: view)
            if keys.view.bounds.contains(keysPoint) { return nil }
        }
        if !fromTrackpad, !directTouch, !trackpad.isHidden {
            let trackpadPoint = trackpad.convert(rootPoint, from: view)
            if trackpad.point(inside: trackpadPoint, with: nil) { return nil }
        }
        let bounds = pointerBounds
        guard normalized.x >= bounds.minX - 0.001, normalized.x <= bounds.maxX + 0.001,
              normalized.y >= bounds.minY - 0.001, normalized.y <= bounds.maxY + 0.001 else { return nil }
        let clamped = CGPoint(x: min(bounds.maxX, max(bounds.minX, normalized.x)),
                              y: min(bounds.maxY, max(bounds.minY, normalized.y)))
        return DirectPointerTarget(site: site, bounds: bounds, pointer: clamped)
    }
    private func applyDirectPointer(_ target: DirectPointerTarget) -> Console {
        pointer = target.pointer
        lastPreview = nil
        layoutTrackpad()
        layoutFloating()
        lastPreview = (point: pointer, viewport: activeViewport, bounds: target.bounds,
                       revision: target.site.boundsRevision)
        updateNativeCursor()
        return target.site
    }
    private func directTap(at normalized: CGPoint, count: Int = 1, fromTrackpad: Bool = false) {
        guard !lockedDisplay, let target = directPointerTarget(at: normalized, fromTrackpad: fromTrackpad) else {
            return
        }
        let site = applyDirectPointer(target)
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
        let taps = max(1, min(2, count))
        for _ in 0..<taps {
            site.send(Command(op: "down", button: 0))
            site.send(Command(op: "up", button: 0))
        }
    }
    private func directRightTap(at normalized: CGPoint) {
        guard !lockedDisplay, let target = directPointerTarget(at: normalized) else { return }
        let site = applyDirectPointer(target)
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
        site.send(Command(op: "down", button: 2))
        site.send(Command(op: "up", button: 2))
    }
    private func directLongPressBegan(at normalized: CGPoint) {
        guard !lockedDisplay, !directLongPressActive,
              let target = directPointerTarget(at: normalized) else { return }
        directLongPressActive = true
        indicateMouse(.drag)
        let site = applyDirectPointer(target)
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
        site.send(Command(op: "down", button: 0))
    }
    private func directLongPressMoved(to normalized: CGPoint) {
        guard directLongPressActive else { return }
        guard let target = directPointerTarget(at: normalized) else {
            directLongPressEnded()
            return
        }
        let site = target.site
        pointer = target.pointer
        lastPreview = nil
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
        lastPreview = (point: pointer, viewport: activeViewport, bounds: target.bounds,
                       revision: site.boundsRevision)
        updateNativeCursor()
    }
    private func directLongPressEnded() {
        guard directLongPressActive else { return }
        directLongPressActive = false
        console?.send(Command(op: "up", button: 0))
    }
    private func directScrollBegan(at normalized: CGPoint) {
        guard !lockedDisplay, !directLongPressActive, !directWheelActive,
              let target = directPointerTarget(at: normalized) else { return }
        let site = applyDirectPointer(target)
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
        directWheelActive = true
        directWheelTracker.begin()
    }
    private func directScrollDelta(_ delta: CGPoint) {
        guard directWheelActive else { return }
        let steps = directWheelTracker.consume(delta: delta, speed: trackpad.scrollSpeed)
        if steps.x != 0 || steps.y != 0 { scrollBy(x: steps.x, y: steps.y) }
    }
    private func directScrollEnded() {
        guard directWheelActive else { return }
        directWheelActive = false
        directWheelTracker.end()
    }
    private func cancelDirectInteraction() {
        directLongPressEnded()
        directWheelActive = false
        directWheelTracker.end()
        lockedWheelActive = false
        lockedWheelTracker.end()
        lockedZoomActive = false
        lockedZoomAccumulator.end()
    }
    private func endLockedDisplay(restoreMode: Bool) {
        guard lockedDisplay else { return }
        lockedSurface.cancelAll()
        lockedDisplay = false
        console?.localGesturesFrozen = false
        if restoreMode { directTouch = directTouchBeforeLock }
        lockedSurface.isHidden = true
        lockedSurface.isUserInteractionEnabled = false
        cancelDirectInteraction()
    }
    private func lockedNormalizedPoint(_ surfacePoint: CGPoint) -> CGPoint? {
        guard lockedDisplay, let site = console, site.isDesktopActive, site.ready, !site.loading,
              !capturing, trimView == nil,
              surfacePoint.x.isFinite, surfacePoint.y.isFinite else { return nil }
        let rootPoint = lockedSurface.convert(surfacePoint, to: view)
        if let keys = embeddedKeys, keys.view.frame.contains(rootPoint) { return nil }
        if !floating.isHidden, floating.frame.contains(rootPoint) { return nil }
        if !pointerTools.isHidden, pointerTools.point(inside: pointerTools.convert(rootPoint, from: view), with: nil) { return nil }
        let containerPoint = site.container.convert(rootPoint, from: view)
        guard let layout = site.desktopPresentation, layout.contains(containerPoint) else { return nil }
        let size = site.container.bounds.size
        guard size.width > 1, size.height > 1 else { return nil }
        let normalized = CGPoint(x: containerPoint.x / size.width, y: containerPoint.y / size.height)
        let bounds = pointerBounds
        guard normalized.x >= bounds.minX - 0.001, normalized.x <= bounds.maxX + 0.001,
              normalized.y >= bounds.minY - 0.001, normalized.y <= bounds.maxY + 0.001 else { return nil }
        return CGPoint(x: min(bounds.maxX, max(bounds.minX, normalized.x)),
                       y: min(bounds.maxY, max(bounds.minY, normalized.y)))
    }
    private func lockedPointAllowed(_ surfacePoint: CGPoint) -> Bool {
        lockedNormalizedPoint(surfacePoint) != nil
    }
    private func lockedSetPointer(_ normalized: CGPoint) -> Console? {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading,
              !capturing, trimView == nil else { return nil }
        let bounds = pointerBounds
        pointer = CGPoint(x: min(bounds.maxX, max(bounds.minX, normalized.x)),
                          y: min(bounds.maxY, max(bounds.minY, normalized.y)))
        lastPreview = nil
        layoutTrackpad()
        layoutFloating()
        lastPreview = (point: pointer, viewport: activeViewport, bounds: bounds,
                       revision: site.boundsRevision)
        updateNativeCursor()
        return site
    }
    private func lockedSendPoint(_ site: Console) {
        site.send(Command(op: "point", x: pointer.x, y: pointer.y))
    }
    private func lockedTap(at surfacePoint: CGPoint) {
        guard !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else { return }
        lockedSendPoint(site)
        site.send(Command(op: "down", button: 0))
        site.send(Command(op: "up", button: 0))
    }
    private func lockedRightTap(at surfacePoint: CGPoint) {
        guard !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else { return }
        lockedSendPoint(site)
        site.send(Command(op: "down", button: 2))
        site.send(Command(op: "up", button: 2))
    }
    private func lockedDragBegan(at surfacePoint: CGPoint) {
        guard !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else { return }
        lockedDragActive = true
        indicateMouse(.drag)
        lockedSendPoint(site)
        site.send(Command(op: "down", button: 0))
    }
    private func lockedDragMoved(to surfacePoint: CGPoint) {
        guard lockedDragActive else { return }
        guard let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else {
            lockedDragEnded()
            return
        }
        lockedSendPoint(site)
    }
    private func lockedDragEnded() {
        guard lockedDragActive else { return }
        lockedDragActive = false
        console?.send(Command(op: "up", button: 0))
    }
    private func lockedScrollBegan(at surfacePoint: CGPoint) {
        guard !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else { return }
        lockedWheelActive = true
        lockedWheelTracker.begin()
        lockedSendPoint(site)
    }
    private func lockedScrollDelta(_ delta: CGPoint) {
        guard lockedWheelActive else { return }
        let steps = lockedWheelTracker.consume(delta: delta, speed: trackpad.scrollSpeed)
        if steps.x != 0 || steps.y != 0 { scrollBy(x: steps.x, y: steps.y) }
    }
    private func lockedScrollEnded() {
        guard lockedWheelActive else { return }
        lockedWheelActive = false
        lockedWheelTracker.end()
    }
    private func lockedZoomBegan(at surfacePoint: CGPoint) {
        guard !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let normalized = lockedNormalizedPoint(surfacePoint),
              let site = lockedSetPointer(normalized) else { return }
        lockedZoomActive = true
        lockedZoomAccumulator.begin()
        lockedSendPoint(site)
    }
    private func lockedZoomChanged(scale: CGFloat, at surfacePoint: CGPoint) {
        guard lockedZoomActive, let site = console, site.isDesktopActive, site.ready,
              !site.loading, !capturing, trimView == nil else { return }
        let steps = lockedZoomAccumulator.consume(scale: scale, speed: 1)
        guard steps != 0 else { return }
        let bounded = max(-8, min(8, steps))
        site.send(Command(op: "keyDown", button: 224))
        site.send(Command(op: "wheel", x: 0, y: CGFloat(bounded * 120)))
        site.send(Command(op: "keyUp", button: 224))
    }
    private func lockedZoomEnded() {
        guard lockedZoomActive else { return }
        lockedZoomActive = false
        lockedZoomAccumulator.end()
    }
    private func lockedThreeSwipe(_ swipe: LockedThreeFingerSwipe) {
        guard lockedDisplay, !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let site = console, site.isDesktopActive, site.ready, !site.loading,
              !capturing, trimView == nil else { return }
        let codes = swipe == .up ? ["MetaLeft", "Tab"] : ["MetaLeft", "KeyD"]
        site.send(Command(op: "keys", codes: codes))
    }
    private func lockedFourSwipe(_ swipe: LockedFourFingerSwipe) {
        guard lockedDisplay, !lockedDragActive, !lockedWheelActive, !lockedZoomActive,
              let site = console, site.isDesktopActive, site.ready, !site.loading,
              !capturing, trimView == nil else { return }
        let key = swipe == .left ? "ArrowLeft" : "ArrowRight"
        site.send(Command(op: "keys", codes: ["MetaLeft", "ControlLeft", key]))
    }
    func suspend() {
        mouseFeedback.clear()
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        lockedSurface.cancelAll()
        cancelDirectInteraction()
        lastPreview = nil
        nativeModeSent = nil
        cursor.isHidden = true
        closeTrim()
        console?.send(Command(op: "hide"))
    }
    func sceneInactive() {
        foreground = false
        suspend()
        hardware.resignFirstResponder()
        hardware.routeRecognizers(to: nil)
    }
    func sceneBackground() {
        foreground = false
        saveButtons()
        console?.saveLayout()
        monitor.suspend()
        if embeddedKeys?.usesSystemInput == true { closeKeyboardPanel() }
        console?.prepareBackgroundPause()
    }
    func sceneActive() {
        foreground = true
        refresh()
        _ = console?.resumeAfterBackgroundIfNeeded()
        console?.deviceSession?.remoteVideo.showRecordingIfNeeded(from: self)
    }
    func refresh() {
        guard isViewLoaded else { return }
        if refreshing {
            refreshAgain = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshAgain = false
            refreshNow()
        } while refreshAgain
    }
    private func refreshNow() {
        guard isViewLoaded else { return }
        clearTrimIfStale()
        let liveDesktop = console?.isDesktopActive == true
        if embeddedKeys != nil, !liveDesktop {
            closeKeyboardPanel()
            view.layoutIfNeeded()
        }
        guard trimView == nil else { return }
        applyInitialPointerIfNeeded()
        clampPointer()
        let connected = console != nil
        view.backgroundColor = connected ? .black : ThemePalette.background
        setNeedsStatusBarAppearanceUpdate()
        home.isHidden = connected
        let nativeStatusActive = console?.isNativeStatusPresenting == true
        exit.isHidden = !connected || liveDesktop || nativeStatusActive
        menu.isHidden = !connected || liveDesktop || nativeStatusActive
        if console?.ready != true || console?.loading == true || !liveDesktop { capturing = false }
        if lockedDisplay && (!liveDesktop || capturing || console?.ready != true ||
                             console?.loading == true || trimView != nil) {
            endLockedDisplay(restoreMode: true)
        }
        console?.localGesturesFrozen = lockedDisplay
        hardware.isHidden = !capturing
        let typing = embeddedKeys?.blocksHardwareInput == true || (presentedViewController as? Keys)?.blocksHardwareInput == true
        if foreground && capturing && !typing && snapshotPreview == nil {
            if !hardware.isFirstResponder { hardware.becomeFirstResponder() }
        } else {
            hardware.releaseAll(); hardware.resignFirstResponder()
        }
        let speed = CGFloat(profile.value("trackpadSpeed", fallback: 1))
        trackpad.sensitivity = speed > 0 ? min(2.2, max(0.35, speed)) : 1
        let scrollSpeed = CGFloat(profile.value("trackpadScrollSpeed", fallback: 1))
        trackpad.scrollSpeed = scrollSpeed > 0 ? min(2.5, max(0.25, scrollSpeed)) : 1
        trackpad.leftHanded = profile.configuration("trackpadLeftHanded")
        trackpad.loupeEnabled = profile.configuration("trackpadLoupe")
        trackpad.mouseOpacity = CGFloat(min(1, max(0.30, profile.value("mouseOpacity", fallback: 0.68))))
        let protect = profile.configuration("touchProtection")
        trackpad.touchProtection = protect
        console?.overlay.touchProtection = protect
        lockedSurface.touchProtection = protect
        floating.configure(order: profile.toolbar, autoFold: profile.configuration("toolbarAutoFold"))
        hardware.scrollFactor = trackpad.scrollSpeed
        if directTouch || lockedDisplay || !liveDesktop {
            trackpad.setControllerVisible(false)
            restoreDirectAfterMouse = false
        }
        trackpad.isHidden = directTouch || lockedDisplay || !liveDesktop ||
            console?.ready != true || console?.loading == true
        if trackpad.isHidden {
            trackpad.cancel(fold: true)
            lastPreview = nil
        }
        let ready = console?.ready == true && console?.loading == false
        if let site = console, liveDesktop, ready {
            if !connectionMarked {
                connectionMarked = true
                if let identity = site.deviceIdentity { home.didConnect(identity) }
                floating.restartFoldTimer()
            }
            if foreground { monitor.bind(site) }
            if let video = site.deviceSession?.remoteVideo {
                video.onNotice = { [weak self] text in self?.toast(text) }
                video.onChange = { [weak self] in self?.refresh() }
                video.onPictureInPictureStoppedInBackground = { [weak site] in site?.prepareBackgroundPause() }
            }
        } else if connected {
            monitor.suspend()
        } else {
            monitor.stop()
        }
        stopRecording.isHidden = console?.deviceSession?.remoteVideo.isRecording != true
        if ready {
            let native = !capturing || liveDesktop
            if nativeModeSent != native {
                console?.send(Command(op: native ? "native" : "remote"))
                nativeModeSent = native
            }
        } else {
            nativeModeSent = nil
        }
        let interactive = ready && liveDesktop && trimView == nil
        let lockedVisible = interactive && lockedDisplay
        if !lockedVisible && !lockedSurface.isHidden { lockedSurface.cancelAll() }
        if lockedSurface.isHidden == lockedVisible { lockedSurface.isHidden = !lockedVisible }
        if lockedSurface.isUserInteractionEnabled != lockedVisible {
            lockedSurface.isUserInteractionEnabled = lockedVisible
        }
        if lockedVisible && lockedSurface.frame != contentFrame { lockedSurface.frame = contentFrame }
        routeHardwareInput(liveDesktop: liveDesktop && foreground && !typing)
        console?.send(Command(op: interactive ? "show" : "hide"))
        if console?.ready == true, !trackpad.isHidden { syncPreview(force: false) }
        layoutTrackpad()
        layoutFloating()
        layoutTrackpad()
        updateNativeCursor()
        if console?.loading == true, console?.isNativeTransport != true {
            loader.startAnimating()
        } else {
            loader.stopAnimating()
        }
        view.setNeedsLayout()
    }
    private func back() {
        guard let console, console.canNavigateBack else { return }
        endLockedDisplay(restoreMode: true)
        suspend()
        console.back()
    }
    func stop() {
        saveButtons()
        console?.saveLayout()
        monitor.stop()
        wideLayout = nil
        connectionMarked = false
        profile = RemotePreferences()
        suspend()
        endLockedDisplay(restoreMode: false)
        lockedSurface.removeFromSuperview()
        directTouchBeforeLock = false
        pointerTools.resetPositions()
        floating.setExpanded(true, animated: false)
        trackpad.setControllerVisible(false)
        restoreDirectAfterMouse = false
        closeKeyboardPanel()
        initialPointerPending = false
        directTouch = true
        clearManualTrim()
        mouseFeedback.clear()
        console?.close(); console = nil
        hardware.routeRecognizers(to: nil)
        home.cloudHome.cancelRelayRefresh()
        trackpad.cancel(fold: true)
        trackpad.isHidden = true
        message.isHidden = true
        setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
        refresh()
    }
    private func reload() {
        guard let console, console.canReloadWebPage else { return }
        endLockedDisplay(restoreMode: true)
        suspend()
        console.page?.reload()
    }
    private func openVirtualMouse() {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading, trimView == nil else { return }
        guard !lockedDisplay else { toast("请先解锁显示，再使用虚拟鼠标"); return }
        guard !trackpad.controllerVisible else { return }
        if contentFrame.height < 145 { closeKeyboardPanel() }
        restoreDirectAfterMouse = directTouch
        cancelDirectInteraction()
        directTouch = false
        trackpad.setControllerVisible(true)
        refresh()
        view.layoutIfNeeded()
    }

    private func dockVirtualMouse() {
        trackpad.setControllerVisible(false)
        directTouch = restoreDirectAfterMouse
        restoreDirectAfterMouse = false
        refresh()
    }

    func toggleDirectTouch() {
        guard !lockedDisplay else {
            toast("锁定显示时使用直接触摸，请先点锁图标解锁")
            return
        }
        guard console?.ready == true else { toast("尚未识别到远程画面\n请先登录并打开 RM10 控制台"); return }
        suspend()
        directTouch.toggle()
        refresh()
        Diagnostics.shared.record(.trackpadVisibility(!trackpad.isHidden))
    }
    func toggleHardware() {
        guard let site = console, site.ready, site.isDesktopActive else { toast("请先打开设备控制画面"); return }
        if closeKeyboardPanel() { view.layoutIfNeeded() }
        suspend()
        endLockedDisplay(restoreMode: true)
        directTouchBeforeLock = false
        capturing.toggle()
        refresh()
        Diagnostics.shared.record(.hardwareMode(capturing))
        if !capturing {
            Diagnostics.shared.record(.externalInputSummary(events: externalInputEvents))
            externalInputEvents = 0
        }
        toast(capturing ? "外接键鼠已开启，触控与键鼠可同时使用\n从菜单可退出外接键鼠" : "已关闭外接键鼠")
    }
    private func menuActions(site: Console) -> [LiveMenuAction] {
        var items: [LiveMenuAction] = [
            LiveMenuAction(id: profile.toolbar.contains("keyboard") ? "keyboard" : "hiddenKeyboard", icon: "keyboard", title: "远程键盘", destructive: false) { [weak self] in
                self?.keyboard()
            },
            LiveMenuAction(id: "tools", icon: "slider.horizontal.3", title: "触控设置", destructive: false) { [weak self] in
                self?.settings()
            }
        ]
        if capturing {
            items.append(LiveMenuAction(id: "hardware", icon: "rectangle.and.hand.point.up.left",
                                        title: "退出外接键鼠模式", destructive: false) { [weak self] in
                self?.toggleHardware()
            })
        }
        let lockedTitle = lockedDisplay ? "退出锁定显示模式" : "锁定显示模式（Windows 手势）"
        items.append(LiveMenuAction(id: "lock", icon: lockedDisplay ? "lock.open.fill" : "lock.fill",
                                     title: lockedTitle, destructive: false) { [weak self] in
            self?.toggleLockedDisplay()
        })
        items.append(LiveMenuAction(id: "lockedGuide", icon: "hand.draw.fill",
                                     title: "手势帮助", destructive: false) { [weak self] in
            self?.showGestureHelp()
        })
        if !site.isDesktopActive || !profile.toolbar.contains("status") {
            items.append(LiveMenuAction(id: "status", icon: "wifi", title: "连接状态", destructive: false) { [weak self] in
                self?.showStatus()
            })
        }
        if site.isDesktopActive, !lockedDisplay {
            items.append(LiveMenuAction(id: "reset", icon: "scope", title: "指针和缩放复位", destructive: false) { [weak self] in
                self?.centerPointer()
            })
        }
        if site.canNavigateBack {
            items.append(LiveMenuAction(id: "back", icon: "chevron.backward", title: "返回上一页", destructive: false) { [weak self] in
                self?.back()
            })
        }
        if site.canReloadWebPage {
            items.append(LiveMenuAction(id: "reload", icon: "arrow.clockwise", title: "刷新页面", destructive: false) { [weak self] in
                self?.reload()
            })
        }
        if site.canFillAdminPassword, !site.isNativeTransport {
            items.append(LiveMenuAction(id: "admin", icon: "key", title: "设备管理员密码", destructive: false) { [weak self] in
                self?.showAdminPassword()
            })
        }
        if site.isNativeTransport && site.isDesktopActive {
            if !profile.toolbar.contains("session") {
                items.append(LiveMenuAction(id: "hiddenSession", icon: "desktopcomputer", title: "会话设置", destructive: false) { [weak self] in
                    self?.showSessionSettings()
                })
            }
            if let video = site.deviceSession?.remoteVideo, site.ready, !site.loading {
                if video.supportsPictureInPicture {
                    let pipTitle = video.isPictureInPictureActive ? "退出画中画" : "画中画"
                    items.append(LiveMenuAction(id: "pip", icon: "pip", title: pipTitle, destructive: false) { [weak video] in
                        video?.togglePictureInPicture()
                    })
                }
                let recording = video.isRecording
                let recordTitle = recording ? "停止录屏" : (video.hasPendingRecording ? "保存录屏" : "录制桌面")
                if !video.isFinishing {
                    items.append(LiveMenuAction(id: "record", icon: recording ? "stop.circle.fill" : "record.circle",
                                                title: recordTitle, destructive: false) { [weak self, weak video] in
                        guard let self else { return }
                        video?.toggleRecording(from: self)
                    })
                }
                let title = ImageAnalyzer.isSupported ? "截图与取字" : "桌面截图"
                items.append(LiveMenuAction(id: "snapshot", icon: "viewfinder", title: title, destructive: false) { [weak self] in
                    self?.showSnapshot()
                })
                items.append(LiveMenuAction(id: "transfer", icon: "doc.on.clipboard", title: "粘贴与文件传输", destructive: false) { [weak self] in
                    self?.showDeviceTools(transfersOnly: true)
                })
            }
            items.append(LiveMenuAction(id: "accessories", icon: "cable.connector", title: "设备与媒体", destructive: false) { [weak self] in
                self?.showDeviceTools(transfersOnly: false)
            })
        }
        if !site.isNativeTransport, !site.practice, site.canToggleDesktopPresentation {
            if site.isDesktopActive {
                items.append(LiveMenuAction(id: "full", icon: "rectangle.on.rectangle", title: "显示完整网页",
                                            destructive: false) { [weak self] in
                    guard let self else { return }
                    self.endLockedDisplay(restoreMode: true)
                    self.console?.setFullWebPage(true)
                })
            } else if site.isFullWebPagePreferred {
                items.append(LiveMenuAction(id: "full", icon: "rectangle.on.rectangle", title: "仅显示远程桌面",
                                            destructive: false) { [weak self] in
                    self?.console?.setFullWebPage(false)
                })
            } else if site.isWebDesktopPending {
                items.append(LiveMenuAction(id: "full", icon: "rectangle.on.rectangle", title: "显示完整网页",
                                            destructive: false) { [weak self] in
                    self?.console?.setFullWebPage(true)
                })
            }
        }
        items.append(LiveMenuAction(id: "exit", icon: "rectangle.portrait.and.arrow.right", title: "退出控制台",
                                    destructive: true) { [weak self] in
            self?.stop()
        })
        return items
    }
    func toggleLockedDisplay() {
        guard let site = console, site.ready, site.isDesktopActive, !site.loading else {
            toast("请先打开设备控制画面")
            return
        }
        if capturing {
            toast("请先退出外接键鼠模式")
            return
        }
        if trimView != nil { return }
        if lockedDisplay {
            endLockedDisplay(restoreMode: true)
            refresh()
            toast("已退出锁定显示模式")
            return
        }
        suspend()
        trackpad.cancel(fold: true)
        directTouchBeforeLock = directTouch || restoreDirectAfterMouse
        directTouch = true
        lockedDisplay = true
        refresh()
        toast("已锁定显示：直接触摸与 Windows 手势生效\n本地缩放和平移已冻结，点锁图标可解锁")
    }
    func showGestureHelp() {
        guard presentedViewController == nil else { return }
        closeKeyboardForModal()
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        lockedSurface.cancelAll()
        let guide = LockedGestureGuideController(mode: lockedDisplay ? .locked : .normal)
        guide.sheetPresentationController?.prefersGrabberVisible = true
        present(guide, animated: true)
    }
    func showLockedGuide() { showGestureHelp() }
    private func showSessionSettings() {
        guard let site = console, site.isNativeTransport, site.isDesktopActive else {
            toast("请在原生桌面连接稳定后再打开会话设置")
            return
        }
        guard presentedViewController == nil else { return }
        guard let services = site.sessionSettingsServices(openFullWeb: { [weak self, weak site] in
            guard let self, let site, self.console === site else { return }
            self.endLockedDisplay(restoreMode: true)
            site.switchToWebKit(fullPage: true)
        }) else {
            toast("当前原生会话不可用，请稍后重试")
            return
        }
        closeKeyboardForModal()
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        lockedSurface.cancelAll()
        monitor.pauseAdaptation()
        let sheet = SessionSettingsController(services: services)
        sheet.profile = profile
        sheet.isModalInPresentation = true
        if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.medium(), .large()]
            presentation.prefersGrabberVisible = true
            presentation.prefersScrollingExpandsWhenScrolledToEdge = true
            presentation.preferredCornerRadius = 22
        }
        present(sheet, animated: true)
    }
    private func showMenu() {
        guard let site = console, presentedViewController == nil else { return }
        if site.isDesktopActive {
            if closeKeyboardPanel() { view.layoutIfNeeded() }
            showMoreMenu(site: site)
            return
        }
        Diagnostics.shared.record(.consoleMenuOpened)
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        lockedSurface.cancelAll()
        let sheet = UIAlertController(title: "菜单", message: nil, preferredStyle: .actionSheet)
        for item in menuActions(site: site) {
            let style: UIAlertAction.Style = item.destructive ? .destructive : .default
            sheet.addAction(UIAlertAction(title: item.title, style: style) { _ in
                DispatchQueue.main.async { item.run() }
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        let source: UIView = menu.isHidden ? view : menu
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = menu.isHidden
            ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1) : menu.bounds
        present(sheet, animated: true)
    }
    private func showMoreMenu(site: Console) {
        Diagnostics.shared.record(.consoleMenuOpened)
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        lockedSurface.cancelAll()
        present(MoreMenuController(items: menuActions(site: site)), animated: true)
    }
    func centerPointer() {
        guard !lockedDisplay else {
            toast("锁定显示模式已冻结本地缩放和平移，请先退出锁定显示模式")
            return
        }
        guard let site = console else { return }
        initialPointerPending = false
        clearManualTrim()
        let bounds = pointerBounds
        pointer = CGPoint(x: bounds.midX, y: bounds.midY)
        clampPointer()
        lastPreview = nil
        site.resetViewing()
        refresh()
        if site.ready { site.send(Command(op: "point", x: pointer.x, y: pointer.y)) }
        updateNativeCursor()
    }
    func beginTrim() {
        guard !lockedDisplay else {
            toast("请先退出锁定显示模式再框选画面范围")
            return
        }
        guard let site = console, site.ready, !capturing, trimView == nil else { return }
        if closeKeyboardPanel() { view.layoutIfNeeded() }
        floating.isHidden = true
        pointerTools.isHidden = true
        site.container.frame = contentFrame
        hardware.frame = contentFrame
        trackpad.frame = contentFrame
        suspend()
        trackpad.isHidden = true
        let viewport = contentFrame
        let visible = reportedBounds
        guard viewport.width > 1, viewport.height > 1,
              visible.width > 0.01, visible.height > 0.01 else { return }
        let editor = ScreenTrimView(viewport: viewport, visibleBounds: visible, existing: manualBounds)
        editor.frame = view.bounds
        editor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        editorRevision = site.boundsRevision
        editorViewport = viewport.size
        editor.onCancel = { [weak self] in
            guard let self else { return }
            self.closeTrim()
            self.refresh()
        }
        editor.onReset = { [weak self] in self?.applyTrim(nil) }
        editor.onApply = { [weak self] rect in self?.applyTrim(rect) }
        view.addSubview(editor)
        trimView = editor
        updateNativeCursor()
        view.setNeedsLayout()
    }
    func applyTrim(_ normalized: CGRect?) {
        guard console != nil else { return }
        closeTrim()
        if let normalized {
            let clipped = normalized.intersection(reportedBounds)
            if !clipped.isNull, clipped.width > 0.0001, clipped.height > 0.0001 {
                manualBounds = clipped
                manualRevision = console?.boundsRevision
                manualViewport = activeViewport.size
            } else {
                manualBounds = nil
                manualRevision = nil
                manualViewport = nil
            }
        } else {
            manualBounds = nil
            manualRevision = nil
            manualViewport = nil
        }
        lastPreview = nil
        refresh()
        updateNativeCursor()
        Diagnostics.shared.record(.trimChanged(normalized != nil))
    }
    private func closeKeyboardForModal() {
        lockedSurface.cancelAll()
        if closeKeyboardPanel() { view.layoutIfNeeded() }
    }
    private func showLogs() {
        closeKeyboardForModal()
        let sheet = DiagnosticsController()
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true)
    }
    private func layoutMessage() {
        guard !message.isHidden else { return }
        let restore = pointerTools.restoreFrame.map { pointerTools.convert($0, to: view) }
        message.place(in: contentFrame, beside: floating.isHidden ? nil : floating.frame, restore: restore)
    }
    private func toast(_ text: String) {
        message.text = text; message.isHidden = false
        layoutMessage()
        dismissTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.message.isHidden = true }
        dismissTask = task
        DispatchQueue.main.asyncAfter(deadline: .now()+4, execute: task)
    }
    private func settings() {
        closeKeyboardForModal()
        Diagnostics.shared.record(.settingsOpened)
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        let sheet = Preferences()
        sheet.profile = profile
        if let site = console, site.ready, site.isDesktopActive, !site.loading {
            let reason: String?
            if lockedDisplay {
                reason = "显示已锁定，解锁后可切换。"
            } else if trackpad.controllerVisible {
                reason = "收回虚拟鼠标后可切换。"
            } else {
                reason = nil
            }
            sheet.sessionTouch = .init(direct: directTouch, disabledReason: reason) { [weak self, weak site] direct in
                guard let self, let site, self.console === site, site.ready, site.isDesktopActive,
                      !site.loading, !self.lockedDisplay, !self.trackpad.controllerVisible else { return false }
                if self.directTouch != direct { self.toggleDirectTouch() }
                return self.directTouch == direct
            }
            sheet.hardwareTitle = capturing ? "退出外接键鼠模式" : "开启外接键鼠模式"
            sheet.hardwareAction = { [weak self] in self?.toggleHardware() }
            if !capturing, !lockedDisplay {
                sheet.trimTitle = "框选画面范围"
                sheet.trimAction = { [weak self] in self?.beginTrim() }
            }
        }
        sheet.changed = { [weak self] in self?.refresh() }
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true)
    }
    private func showDeviceTools(transfersOnly: Bool) {
        guard presentedViewController == nil, let session = console?.deviceSession else { return }
        closeKeyboardForModal()
        suspend()
        let tools = DeviceTools(session: session, transfersOnly: transfersOnly)
        tools.openWeb = { [weak self, weak session] in
            guard let self, let session, self.console?.deviceSession === session else { return }
            self.endLockedDisplay(restoreMode: true)
            self.console?.switchToWebKit(fullPage: true)
        }
        let nav = UINavigationController(rootViewController: tools)
        nav.modalPresentationStyle = .formSheet
        nav.preferredContentSize = CGSize(width: 560, height: 720)
        present(nav, animated: true)
    }

    private func showSnapshot() {
        guard let site = console, let session = site.deviceSession, let layout = site.desktopPresentation,
              site.ready, !site.loading, presentedViewController == nil else { return }
        closeKeyboardForModal()
        suspend()
        hardware.resignFirstResponder()
        let preview = DesktopSnapshotController(session: session, rotation: layout.options.rotation)
        snapshotPreview = preview
        preview.onClose = { [weak self] in
            self?.snapshotPreview = nil
            self?.refresh()
        }
        let navigation = UINavigationController(rootViewController: preview)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    private func showStatus() {
        guard let site = console, presentedViewController == nil else { return }
        closeKeyboardForModal()
        trackpad.cancel(fold: true)
        hardware.releaseAll()
        let controller = ConnectionStatusController(site: site) { [weak self, weak site] in
            guard let self, let site else { return false }
            return self.console === site
        }
        controller.monitor = monitor
        present(controller, animated: true)
    }
    private func showAdminPassword() {
        guard let site = console, site.canFillAdminPassword, !site.isNativeTransport,
              let identity = site.deviceIdentity else { return }
        closeKeyboardForModal()
        Diagnostics.shared.record(.consoleAdminPasswordSheet)
        hardware.releaseAll()
        trackpad.cancel(fold: true)
        let sheet = AdminPasswordSheet(identity: identity, filler: site)
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true)
    }
    func keyboard() {
        guard let site = console, site.ready else {
            toast("请先打开设备控制画面")
            return
        }
        if site.isDesktopActive {
            lockedSurface.cancelAll()
            setKeyboardPanel(visible: embeddedKeys == nil)
            return
        }
        presentLegacyKeyboard()
    }
    private func presentLegacyKeyboard() {
        guard let site = console else { return }
        if let presented = presentedViewController {
            if let alert = presented as? UIAlertController {
                alert.dismiss(animated: true) { [weak self] in self?.keyboard() }
            }
            return
        }
        Diagnostics.shared.record(.keyboardOpened)
        trackpad.cancel(fold: true)
        hardware.releaseAll()
        let keys = Keys()
        keys.localEditingChanged = { [weak self] in self?.refresh() }
        keys.send = { [weak site] codes in site?.send(Command(op:"keys", codes: codes)) }
        keys.closed = { count in Diagnostics.shared.record(.keyboardClosed(keys: count)) }
        keys.sheetPresentationController?.detents = [.medium(),.large()]
        keys.sheetPresentationController?.selectedDetentIdentifier = .medium
        keys.sheetPresentationController?.largestUndimmedDetentIdentifier = .medium
        keys.sheetPresentationController?.prefersGrabberVisible = true
        present(keys,animated:true)
    }
    private func setKeyboardPanel(visible: Bool) {
        guard let site = console, site.isDesktopActive, site.ready, !site.loading else { return }
        if visible {
            guard embeddedKeys == nil else { return }
            Diagnostics.shared.record(.keyboardOpened)
            let keys = Keys(compact: true)
            keys.localEditingChanged = { [weak self] in self?.refresh() }
            keys.send = { [weak site] codes in site?.send(Command(op:"keys", codes: codes)) }
            keys.closed = { count in Diagnostics.shared.record(.keyboardClosed(keys: count)) }
            keys.closeRequested = { [weak self] in self?.setKeyboardPanel(visible: false) }
            keys.showNotice = { [weak self] in self?.toast($0) }
            var dock: [NSLayoutConstraint] = []
            keys.systemModeChanged = { [weak self, weak keys] active in
                guard let self, let keys, self.embeddedKeys === keys else { return }
                // Track the system keyboard in this window, including candidate bar changes.
                if active {
                    self.hardware.releaseAll()
                    self.hardware.resignFirstResponder()
                    keys.view.translatesAutoresizingMaskIntoConstraints = false
                    dock = [
                        keys.view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                        keys.view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
                        keys.view.heightAnchor.constraint(equalToConstant: Keys.barHeight),
                        keys.view.bottomAnchor.constraint(equalTo: self.view.keyboardLayoutGuide.topAnchor)
                    ]
                    NSLayoutConstraint.activate(dock)
                } else {
                    NSLayoutConstraint.deactivate(dock)
                    dock.removeAll()
                    keys.view.translatesAutoresizingMaskIntoConstraints = true
                    keys.view.frame = self.keyboardFrame
                }
                self.view.setNeedsLayout()
                self.refresh()
            }
            addChild(keys)
            embeddedKeys = keys
            keys.view.frame = keyboardFrame
            keys.view.autoresizingMask = []
            view.insertSubview(keys.view, belowSubview: message)
            keys.didMove(toParent: self)
            lockedSurface.cancelAll()
            trackpad.cancel(fold: true)
            hardware.releaseAll()
            view.setNeedsLayout()
            view.layoutIfNeeded()
            refresh()
        } else {
            guard closeKeyboardPanel() else { return }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            refresh()
        }
    }
    @discardableResult
    private func closeKeyboardPanel() -> Bool {
        guard let keys = embeddedKeys else { return false }
        embeddedKeys = nil
        keys.willMove(toParent: nil)
        keys.notifyClosed()
        keys.view.removeFromSuperview()
        keys.removeFromParent()
        view.setNeedsLayout()
        return true
    }
}
