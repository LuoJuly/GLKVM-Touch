import WebKit
import UIKit

enum Cloud {
    static let entry = URL(string: "https://glkvm.cn/")!
    static func localURL(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let url = URL(string:value.hasPrefix("https://") ? value : "https://" + value),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", let host = url.host,
              (1...65535).contains(url.port ?? 443) else { return nil }
        if host.hasSuffix(".local"), host.count > 6,
           host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) { return url }
        let parts = host.split(separator:".",omittingEmptySubsequences:false)
        let bytes = parts.compactMap { UInt8($0) }
        guard parts.count == 4, bytes.count == 4, bytes.map({String($0)}).joined(separator:".") == host else { return nil }
        return bytes[0] == 10 || (bytes[0] == 192 && bytes[1] == 168) ||
            (bytes[0] == 172 && (16...31).contains(bytes[1])) ? url : nil
    }
    static func allowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme == "https",
              (url.port ?? 443) == 443, url.user == nil, url.password == nil else { return false }
        return ["glkvm.cn","gl-inet.cn","astrowarp.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

final class SurfaceHandler: NSObject, WKScriptMessageHandler {
    weak var console: Console?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        console?.receive(message)
    }
}

enum NativeConsoleState: Equatable {
    case idle, waitingLogin, connecting, ready, failed(NativeSessionError)
    var isConnecting: Bool {
        if case .connecting = self { return true }
        return false
    }
}

enum WebCoverPolicy {
    static func shouldShow(eligible: Bool, desktopActive: Bool,
                           loginDetected: Bool, timedOut: Bool) -> Bool {
        eligible && !desktopActive && !loginDetected && !timedOut
    }
}

final class Console: NSObject, WKNavigationDelegate, WKUIDelegate, AdminPasswordFilling {
    struct Surface {
        let id: String
        let frame: WKFrameInfo
        let bounds: CGRect
        let full: CGSize
        let source: CGSize?
    }
    private static let unitBounds = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var surfaces = [ObjectIdentifier: Surface]()
    private(set) var boundsRevision = 0
    var visibleBounds: CGRect {
        if isNativeTransport {
            if isDesktopActive, let layout = desktopPresentation, layout.clippedRect.width > 0 {
                return layout.normalizedBounds
            }
            return nativeBounds ?? Self.unitBounds
        }
        guard let web = page, let surface = surfaces[ObjectIdentifier(web)] else { return Self.unitBounds }
        if isDesktopActive, let layout = desktopPresentation, layout.clippedRect.width > 0 {
            return layout.normalizedBounds
        }
        return surface.bounds
    }
    var fullBounds: CGSize {
        if isNativeTransport { return nativeSourceSize ?? CGSize(width: 1, height: 1) }
        guard let web = page, let surface = surfaces[ObjectIdentifier(web)] else {
            return CGSize(width: 1, height: 1)
        }
        return surface.full
    }
    var sourceSize: CGSize? {
        if isNativeTransport { return nativeSourceSize }
        guard let web = page, let surface = surfaces[ObjectIdentifier(web)] else { return nil }
        return surface.source
    }
    private var pages = [WKWebView]()
    private let handler = SurfaceHandler()
    private var activeFrames = [ObjectIdentifier: WKFrameInfo]()
    private var viewportObservations = [NSKeyValueObservation]()
    private var viewportScheduled = false
    private var activeObserver: NSObjectProtocol?
    let practice: Bool
    let local: URL?
    private(set) var relay: URL?
    let deviceIdentity: DeviceCredentialIdentity?
    private let expectedOrigin: String?
    private let desktopOverride: Bool
    private let now: () -> Date
    private var relayIssuedAt: Date
    private var relayTicketUsed = false
    private var nativePreparationGeneration = 0
    private var relayRefreshRequestGeneration = 0
    private var relaySwitchInProgress = false
    private var backgroundResumePending = false
    private var backgroundResuming = false
    private var closed = false
    private static let relayTicketLifetime: TimeInterval = 20
    var relayRefresh: ((URL, @escaping (Result<URL, CloudRelayRefreshError>) -> Void) -> Void)?
    var relayRefreshCancel: (() -> Void)?
    private var prefersFullWebPage = false
    private var nativeViewOptions = DesktopViewOptions()
    private var profile = RemotePreferences()
    private var wideLayout: Bool?
    func useLayout(_ preferences: RemotePreferences, wide: Bool) {
        guard wideLayout != wide else { return }
        saveLayout()
        profile = preferences
        wideLayout = wide
        guard profile.key != nil else { return }
        restoreLayout()
        if isDesktopActive { refreshPresentation(notify: false) }
    }
    private func restoreLayout() {
        guard let wideLayout, profile.key != nil else { return }
        let saved = profile.layout(wide: wideLayout)
        nativeViewOptions = saved.viewOptions
        zoom = DesktopPresentation.clampZoom(saved.zoom)
        pan = CGPoint(x: saved.x, y: saved.y)
    }
    func saveLayout() {
        guard let wideLayout, profile.key != nil, isDesktopActive, let layout = desktopPresentation else { return }
        var saved = profile.layout(wide: wideLayout)
        saved.mode = nativeViewOptions.mode.rawValue
        saved.rotation = nativeViewOptions.rotation.rawValue
        saved.zoom = layout.zoom
        saved.x = layout.effectivePan.x
        saved.y = layout.effectivePan.y
        profile.save(saved, wide: wideLayout)
    }
    private var zoom: CGFloat = 1
    private var pan: CGPoint = .zero
    private var desktopApplied = false
    private var appliedPresentationSignature = ""
    private var lastPresentationSize: CGSize = .zero
    private var lastContainerSize: CGSize = .zero
    private var pinchActive = false
    private var pinchStartZoom: CGFloat = 1
    private var pinchAnchor: CGPoint?
    private var panActive = false
    private var ignorePan = false
    private var panStart: CGPoint = .zero
    private var directLongPressActive = false
    private var directScrollActive = false
    private var sawStream = false
    private var nativeTransport = false
    private var forceWebKit = false
    private var nativeState: NativeConsoleState = .idle
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard !closed, !practice, !isNativeTransport, let expectedOrigin, frame.isMainFrame,
              webView === page, AdminPasswordFill.originString(webView.url) == expectedOrigin,
              origin.protocol == "https", origin.host.lowercased() == webView.url?.host?.lowercased(),
              (origin.port == 0 ? 443 : origin.port) == (webView.url?.port ?? 443)
        else { decisionHandler(.deny); return }
        decisionHandler(.prompt)
    }

    private var nativeSession: NativeWebRTCSession?
    private(set) var inputTransport: NativeInputTransport = .unavailable
    var deviceSession: NativeWebRTCSession? {
        guard isNativeTransport, isDesktopActive, !closed, nativeReady else { return nil }
        return nativeSession
    }
    private weak var nativeVideoView: UIView?
    private var nativeSourceSize: CGSize?
    private var nativeBounds: CGRect?
    private var nativeReady = false
    var onRetryNative: (() -> Void)?
    var onExitConsole: (() -> Void)?
    private let nativeStatus = NativeStatusView()
    private let webCover = UIView()
    private let webCoverSpinner = UIActivityIndicatorView(style: .medium)
    private let webCoverLabel = UILabel()
    private var webCoverLoginDetected = false
    private var webCoverTimedOut = false
    private var webCoverScanTimer: DispatchSourceTimer?
    private var webCoverTimeoutWork: DispatchWorkItem?
    private var webCoverScanInFlight = false
    private var lastWebCoverState: WebLoadingCoverState?
    private var lastLoggedGeometry: CGRect?
    private var pendingGeometry: CGRect?
    private var geometryLogWork: DispatchWorkItem?
    private var geometrySkipped = 0
    private var lastGeometryLogTime: TimeInterval = 0
    private var lastRefitLogTime: TimeInterval = 0
    private var pendingRefitLog: (width: Int, height: Int, zoomPercent: Int)?
    private var refitLogWork: DispatchWorkItem?
    private var refitSkipped = 0
    let container = ConsoleContainerView()
    let stage = UIView()
    let overlay = DesktopTouchOverlay()
    var onMenuRequest: () -> Void = {}
    var localGesturesFrozen = false
    var onDirectTap: ((CGPoint, Int) -> Void)?
    var onDirectRightTap: ((CGPoint) -> Void)?
    var mouseFeedback: ((MouseAction) -> Void)?
    var onDirectLongPressBegan: ((CGPoint) -> Void)?
    var onDirectLongPressMoved: ((CGPoint) -> Void)?
    var onDirectLongPressEnded: (() -> Void)?
    var onDirectScrollBegan: ((CGPoint) -> Void)?
    var onDirectScrollDelta: ((CGPoint) -> Void)?
    var onDirectScrollEnded: (() -> Void)?
    var stateChanged: () -> Void = {}
    var failed: (String) -> Void = { _ in }
    var page: WKWebView? { pages.last }
    var ready: Bool {
        if isNativeTransport { return nativeState == .ready }
        return page.map { surfaces[ObjectIdentifier($0)] != nil } ?? false
    }
    var isNativeStatusPresenting: Bool {
        isNativeTransport && !nativeStatus.isHidden && nativeStatus.hasAvailableActions
    }
    var canFillAdminPassword: Bool { !practice && deviceIdentity != nil && expectedOrigin != nil }
    func sessionSettingsServices(openFullWeb: @escaping () -> Void) -> NativeVideoSettingsServices? {
        guard !closed, isNativeTransport, isDesktopActive, let session = nativeSession,
              session.settingsClient() != nil else { return nil }
        let source: String? = nativeSourceSize.map {
            "\(Int($0.width.rounded()))×\(Int($0.height.rounded()))"
        }
        return NativeVideoSettingsServices(
            transportLabel: transportLabel,
            sourceResolution: source,
            viewOptions: nativeViewOptions,
            updateView: { [weak self, weak session] options in
                guard let self, let session, self.nativeSession === session,
                      self.isNativeTransport, self.isDesktopActive else { return false }
                self.nativeViewOptions = options
                self.zoom = 1
                self.pan = .zero
                self.refreshPresentation(notify: true)
                return true
            },
            loadPrivacy: { [weak self, weak session] in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.loadScreenPrivacy()
                guard self.settingsClient(for: session) === client else { return .failure(.stale) }
                return result
            },
            applyPrivacy: { [weak self, weak session] enabled in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.applyScreenPrivacy(enabled)
                guard self.settingsClient(for: session) === client else { return .failure(.stale) }
                return result
            },
            loadStreamer: { [weak self, weak session] in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.loadStreamerSettings()
                guard self.settingsClient(for: session) != nil else { return .failure(.stale) }
                return result
            },
            applyStreamer: { [weak self, weak session] query, draft in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.applyStreamerSettings(query: query, draft: draft)
                guard self.settingsClient(for: session) != nil else { return .failure(.stale) }
                return result
            },
            loadEdid: { [weak self, weak session] in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.loadEdidSettings()
                guard self.settingsClient(for: session) != nil else { return .failure(.stale) }
                return result
            },
            applyEdid: { [weak self, weak session] normalized in
                guard let self, let session, let client = self.settingsClient(for: session) else {
                    return .failure(.stale)
                }
                let result = await client.applyEdidPreset(normalized: normalized)
                guard self.settingsClient(for: session) != nil else { return .failure(.stale) }
                return result
            },
            openFullWeb: openFullWeb
        )
    }
    private func settingsClient(for session: NativeWebRTCSession) -> NativeKVMDClient? {
        guard !closed, isNativeTransport, nativeSession === session,
              let client = session.settingsClient() else { return nil }
        return client
    }
    var canUseNative: Bool {
        guard !practice, !desktopOverride, deviceIdentity != nil, expectedOrigin != nil else { return false }
        return NativeEndpoint.make(local: local, relay: relay) != nil
    }
    var isNativeTransport: Bool { nativeTransport && !forceWebKit }
    private var webDesktopEligible: Bool {
        !practice && !isNativeTransport && desktopCapable && !prefersFullWebPage && page != nil
    }
    var isWebDesktopPending: Bool { webDesktopEligible && !liveDesktop }
    var isWebLoadingCoverVisible: Bool { !webCover.isHidden }
    var transportLabel: String {
        if isNativeTransport { return nativeActiveTransport?.consoleLabel ?? "原生视频" }
        return "网页版 WebKit"
    }
    private var nativeActiveTransport: NativeActiveTransport?
    private(set) var loading = false
    private(set) var webHIDRouteStatus: WebHIDRouteStatus?
    private var nativeFailed: Bool {
        if case .failed = nativeState { return true }
        return false
    }

    init(practice: Bool, local: URL? = nil, relay: URL? = nil,
         deviceIdentity: DeviceCredentialIdentity? = nil, desktopOverride: Bool = false,
         now: @escaping () -> Date = Date.init) {
        self.practice = practice
        self.local = local
        self.relay = relay
        self.deviceIdentity = deviceIdentity
        self.desktopOverride = desktopOverride
        self.now = now
        self.relayIssuedAt = now()
        self.expectedOrigin = practice ? nil : AdminPasswordFill.originString(local ?? relay)
        super.init()
        container.backgroundColor = .black
        container.clipsToBounds = true
        stage.backgroundColor = .clear
        stage.isOpaque = false
        stage.accessibilityIdentifier = "desktopStage"
        overlay.isHidden = true
        overlay.isUserInteractionEnabled = false
        container.addSubview(stage)
        container.addSubview(overlay)
        webCover.backgroundColor = .black
        webCover.isOpaque = true
        webCover.isHidden = true
        webCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webCover.frame = container.bounds
        webCoverSpinner.color = mint
        webCoverSpinner.translatesAutoresizingMaskIntoConstraints = false
        webCoverLabel.text = "正在打开远程桌面…"
        webCoverLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        webCoverLabel.font = .systemFont(ofSize: 15, weight: .medium)
        webCoverLabel.textAlignment = .center
        webCoverLabel.numberOfLines = 0
        webCoverLabel.translatesAutoresizingMaskIntoConstraints = false
        webCover.addSubview(webCoverSpinner)
        webCover.addSubview(webCoverLabel)
        NSLayoutConstraint.activate([
            webCoverSpinner.centerXAnchor.constraint(equalTo: webCover.centerXAnchor),
            webCoverSpinner.centerYAnchor.constraint(equalTo: webCover.centerYAnchor, constant: -18),
            webCoverLabel.topAnchor.constraint(equalTo: webCoverSpinner.bottomAnchor, constant: 12),
            webCoverLabel.centerXAnchor.constraint(equalTo: webCover.centerXAnchor),
            webCoverLabel.leadingAnchor.constraint(greaterThanOrEqualTo: webCover.leadingAnchor, constant: 24),
            webCoverLabel.trailingAnchor.constraint(lessThanOrEqualTo: webCover.trailingAnchor, constant: -24)
        ])
        container.addSubview(webCover)
        nativeStatus.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        nativeStatus.onRetry = { [weak self] in self?.onRetryNative?() }
        nativeStatus.onWebKit = { [weak self] in self?.switchToWebKit(fullPage: false) }
        nativeStatus.onExit = { [weak self] in self?.onExitConsole?() }
        container.addSubview(nativeStatus)
        overlay.onSingleTap = { [weak self] point in self?.overlayTapped(point) }
        overlay.onDoubleTap = { [weak self] point in self?.overlayDoubleTapped(point) }
        overlay.onTwoFingerTap = { [weak self] point in self?.overlayRightTapped(point) }
        overlay.mouseFeedback = { [weak self] action in self?.mouseFeedback?(action) }
        overlay.onLongPressBegan = { [weak self] point in self?.overlayLongPressBegan(point) }
        overlay.onLongPressMoved = { [weak self] point in self?.overlayLongPressMoved(point) }
        overlay.onLongPressEnded = { [weak self] in self?.overlayLongPressEnded() }
        overlay.onScrollBegan = { [weak self] point in self?.overlayScrollBegan(point) }
        overlay.onScrollChanged = { [weak self] delta in self?.overlayScrollChanged(delta) }
        overlay.onScrollEnded = { [weak self] in self?.overlayScrollEnded() }
        overlay.onPinchBegan = { [weak self] point in self?.overlayPinchBegan(point) }
        overlay.onPinchChanged = { [weak self] scale, point in self?.overlayPinchChanged(scale, point) }
        overlay.onPinchEnded = { [weak self] in self?.overlayPinchEnded() }
        overlay.onPanBegan = { [weak self] in self?.overlayPanBegan() }
        overlay.onPanChanged = { [weak self] translation in self?.overlayPanChanged(translation) }
        overlay.onPanEnded = { [weak self] in self?.overlayPanEnded() }
        container.onLayout = { [weak self] in self?.containerDidResize() }
        handler.console = self
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleViewport()
        }
    }
    deinit {
        geometryLogWork?.cancel()
        refitLogWork?.cancel()
        webCoverTimeoutWork?.cancel()
        webCoverScanTimer?.cancel()
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }
    private var consoleKind: ConsoleKind {
        if practice { return .practice }
        if relay != nil { return .deviceRelay }
        if local != nil { return .localConnection }
        return .cloudPortal
    }
    func open() {
        closed = false
        Diagnostics.shared.record(.consoleOpen(kind: consoleKind))
        if !practice, let relay, !Cloud.allowed(relay) {
            Diagnostics.shared.record(.consoleNavigationFailure(.invalidRelay))
            failed("设备中继地址无效或不受信任，已停止打开")
            return
        }
        if canUseNative, !forceWebKit {
            enterNativeMode()
            return
        }
        openWebPage()
    }
    private func enterNativeMode() {
        nativeTransport = true
        forceWebKit = false
        nativeState = .waitingLogin
        loading = true
        nativeSourceSize = nil
        nativeBounds = nil
        nativeStatus.frame = container.bounds
        nativeStatus.apply(.waitingLogin)
        nativeStatus.isHidden = false
        nativeActiveTransport = nil
        _ = refreshPresentation(notify: false)
        stateChanged()
    }
    private func openWebPage() {
        Diagnostics.shared.record(.consoleTransport(.webKit))
        webHIDRouteStatus = nil
        if local == nil, relay != nil { relayTicketUsed = true }
        guard let url = Bundle.main.url(forResource: "bridge", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { failed("缺少触控控制组件"); return }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.ignoresViewportScaleLimits = true
        config.websiteDataStore = practice ? .nonPersistent() : .default()
        let scripts = config.userContentController
        scripts.add(handler, contentWorld: .defaultClient, name: "touchSurface")
        var script = source
        var allowedOrigin = "false"
        if let local, let host = local.host, Cloud.localURL(local.absoluteString) == local {
            let port = (local.port ?? 443) == 443 ? "" : ":\(local.port!)"
            allowedOrigin = "location.origin === 'https://\(host)\(port)'"
        } else if let relay, let host = relay.host, Cloud.allowed(relay) {
            allowedOrigin = "location.origin === 'https://\(host)'"
        }
        if allowedOrigin != "false" {
            script = script.replacingOccurrences(of: "false /* allowLocal */", with: allowedOrigin)
            script = script.replacingOccurrences(of: "false /* allowHID */", with: allowedOrigin)
        }
        scripts.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
        let web = push(config)
        prepareWebCoverForNavigation()
        if practice {
            guard let file = Bundle.main.url(forResource: "practice", withExtension: "html") else { failed("找不到练习桌面"); return }
            web.loadFileURL(file, allowingReadAccessTo: file)
        } else {
            web.load(URLRequest(url: local ?? relay ?? Cloud.entry))
        }
    }
    private func recordWebCover(_ state: WebLoadingCoverState?) {
        guard let state, state != lastWebCoverState else { return }
        lastWebCoverState = state
        Diagnostics.shared.record(.webLoadingCover(state))
    }
    private func cancelWebCoverTimeout() {
        webCoverTimeoutWork?.cancel()
        webCoverTimeoutWork = nil
    }
    private func stopWebCoverScan() {
        webCoverScanTimer?.cancel()
        webCoverScanTimer = nil
        webCoverScanInFlight = false
    }
    private func prepareWebCoverForNavigation() {
        webCoverLoginDetected = false
        webCoverTimedOut = false
        wb_resetScanAndTimeout()
        if webDesktopEligible {
            webCover.isHidden = false
            webCoverSpinner.startAnimating()
            recordWebCover(.shown)
        } else {
            webCover.isHidden = true
            webCoverSpinner.stopAnimating()
        }
        updateWebCover()
    }
    private func wb_resetScanAndTimeout() {
        cancelWebCoverTimeout()
        stopWebCoverScan()
    }
    private func updateWebCover() {
        let eligible = webDesktopEligible
        let active = eligible && liveDesktop
        if active {
            cancelWebCoverTimeout()
            stopWebCoverScan()
            webCoverLoginDetected = false
            webCoverTimedOut = false
            recordWebCover(.hiddenDesktop)
        } else if !eligible {
            cancelWebCoverTimeout()
            stopWebCoverScan()
            if prefersFullWebPage && !practice && !isNativeTransport && desktopCapable && page != nil {
                recordWebCover(.fullPage)
            }
        } else if webCoverLoginDetected {
            cancelWebCoverTimeout()
            ensureWebCoverScan()
            recordWebCover(.loginVisible)
        } else if webCoverTimedOut {
            stopWebCoverScan()
            recordWebCover(.timeout)
        } else {
            ensureWebCoverScan()
            scheduleWebCoverTimeout()
            recordWebCover(webCover.isHidden ? .waiting : .shown)
        }
        let shouldShow = WebCoverPolicy.shouldShow(eligible: eligible, desktopActive: active,
                                                    loginDetected: webCoverLoginDetected,
                                                    timedOut: webCoverTimedOut)
        if webCover.isHidden == shouldShow {
            webCover.isHidden = !shouldShow
            if shouldShow { webCoverSpinner.startAnimating() } else { webCoverSpinner.stopAnimating() }
        }
    }
    private func ensureWebCoverScan() {
        guard webCoverScanTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.08, repeating: 0.45)
        timer.setEventHandler { [weak self] in self?.scanWebLoginIfNeeded() }
        timer.resume()
        webCoverScanTimer = timer
    }
    private func scheduleWebCoverTimeout() {
        guard webCoverTimeoutWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.webCoverTimeoutWork = nil
            guard self.webDesktopEligible, !self.liveDesktop, !self.webCoverLoginDetected else { return }
            self.webCoverTimedOut = true
            self.updateWebCover()
        }
        webCoverTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }
    private static let webLoginProbeScript = """
    const visible = (el) => {
      if (!el || !el.isConnected || el.hidden) return false;
      if (el.disabled || el.readOnly) return false;
      for (let node = el; node; node = node.parentElement) {
        const style = getComputedStyle(node);
        if (node.hidden || (node.getAttribute && node.getAttribute('aria-hidden') === 'true') ||
            style.display === 'none' || style.visibility === 'hidden' ||
            style.visibility === 'collapse' || parseFloat(style.opacity) <= 0) return false;
      }
      const r = el.getBoundingClientRect();
      if (r.width < 8 || r.height < 8) return false;
      const root = document.documentElement;
      const vw = Math.max(0, root ? root.clientWidth : 0) || window.innerWidth || 0;
      const vh = Math.max(0, root ? root.clientHeight : 0) || window.innerHeight || 0;
      if (vw <= 0 || vh <= 0) return false;
      const left = Math.max(r.left, 0), top = Math.max(r.top, 0);
      const right = Math.min(r.right, vw), bottom = Math.min(r.bottom, vh);
      return right - left >= 8 && bottom - top >= 8;
    };
    if (document.hidden || document.visibilityState === 'hidden' || document.visibilityState === 'prerender') {
      return {login: false, reason: 'hidden'};
    }
    if (!document.documentElement || !document.body) return {login: false, reason: 'waiting'};
    if (Array.from(document.querySelectorAll('input[type="password"]')).some(visible)) {
      return {login: true, reason: 'password'};
    }
    const forms = Array.from(document.querySelectorAll('form')).filter(f => visible(f) && f.querySelector('input'));
    if (forms.length > 0) return {login: true, reason: 'form'};
    const keywords = /(登录|登陆|密码|账号|验证码|sign\\s*in|log\\s*in|login|password|account)/i;
    const blocks = Array.from(document.querySelectorAll(
      'dialog[open],[role="dialog"],[role="alertdialog"],[class*="login"],[id*="login"],[class*="dialog"],[id*="dialog"]'));
    for (const el of blocks) {
      if (!visible(el)) continue;
      const text = ((el.innerText || el.textContent || '') + ' ' + (el.getAttribute ? (el.getAttribute('aria-label') || '') : '')).slice(0, 300);
      if (keywords.test(text)) return {login: true, reason: 'dialog'};
    }
    const loginControls = Array.from(document.querySelectorAll('button,a,[role="button"],h1,h2,h3,label'));
    for (const el of loginControls) {
      if (!visible(el)) continue;
      const text = ((el.innerText || el.textContent || '') + ' ' + (el.getAttribute ? (el.getAttribute('aria-label') || '') : '')).slice(0, 120);
      if (keywords.test(text)) return {login: true, reason: 'login'};
    }
    const authInputs = Array.from(document.querySelectorAll('input')).filter(el => {
      if (!visible(el)) return false;
      const type = (el.getAttribute ? (el.getAttribute('type') || 'text') : 'text').toLowerCase();
      const name = (el.getAttribute ? (el.getAttribute('name') || '') : '') + ' ' +
        (el.getAttribute ? (el.getAttribute('id') || '') : '') + ' ' +
        (el.getAttribute ? (el.getAttribute('autocomplete') || '') : '');
      return (type === 'email' || /user|account|email|login/i.test(name));
    });
    if (authInputs.length > 0) return {login: true, reason: 'login'};
    const errorPattern = /(错误|失败|密码|账号|登录|验证|invalid|incorrect|failed|error|password|login)/i;
    const alerts = Array.from(document.querySelectorAll('[role="alert"],[role="status"],.error,.errors,[class*="error"],[id*="error"]'));
    for (const el of alerts) {
      if (!visible(el)) continue;
      const text = ((el.innerText || el.textContent || '')).replace(/\\s+/g, ' ').trim();
      if (text && text.length <= 200 && errorPattern.test(text)) return {login: true, reason: 'error'};
    }
    return {login: false, reason: 'waiting'};
    """
    private func scanWebLoginIfNeeded() {
        guard webCoverScanInFlight == false, webDesktopEligible, !liveDesktop, !webCoverTimedOut,
              let web = page, trustedDocument(web) else { return }
        webCoverScanInFlight = true
        web.callAsyncJavaScript(Self.webLoginProbeScript, arguments: [String: Any](),
                                in: nil, in: .defaultClient) {
            [weak self, weak web] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.webCoverScanInFlight = false
                guard let web, self.page === web, self.webDesktopEligible, !self.liveDesktop,
                      !self.webCoverTimedOut, self.trustedDocument(web) else { return }
                let body: [String: Any]?
                if case .success(let value) = result { body = value as? [String: Any] } else { body = nil }
                let reason = body?["reason"] as? String
                if reason == "hidden" { return }
                let detected = (body?["login"] as? Bool) ?? false
                if detected != self.webCoverLoginDetected {
                    self.webCoverLoginDetected = detected
                    self.updateWebCover()
                }
            }
        }
    }
    private func relayRefreshMessage(_ error: CloudRelayRefreshError) -> String {
        switch error {
        case .originChanged:
            return "设备中继地址已变更，请返回设备列表重新打开该设备。"
        case .expired:
            return "国内云登录已过期，请返回设备列表重新登录。"
        case .cancelled:
            return "设备中继访问刷新已取消。"
        case .unavailable:
            return "无法刷新设备中继访问，请返回设备列表重新打开或使用网页版。"
        case .failed:
            return "刷新设备中继访问失败，请返回设备列表重试或使用网页版。"
        }
    }

    private func relayTicketNeedsRefresh() -> Bool {
        guard local == nil, relay != nil, relayRefresh != nil else { return false }
        return relayTicketUsed || now().timeIntervalSince(relayIssuedAt) >= Self.relayTicketLifetime
    }

    private func applyFreshRelay(_ url: URL) -> Bool {
        guard let current = relay, let oldHost = current.host?.lowercased(), !oldHost.isEmpty,
              url.scheme?.lowercased() == "https", url.host?.lowercased() == oldHost,
              (url.port ?? 443) == (current.port ?? 443),
              url.user == nil, url.password == nil, Cloud.allowed(url) else { return false }
        relay = url
        relayIssuedAt = now()
        relayTicketUsed = false
        return true
    }

    func refreshRelayAccessIfNeeded(force: Bool = false,
                                    completion: @escaping (Result<URL, CloudRelayRefreshError>) -> Void) {
        guard !closed, local == nil, let current = relay else {
            completion(.failure(.cancelled))
            return
        }
        guard let refresh = relayRefresh else {
            completion(.success(current))
            return
        }
        if !force, !relayTicketNeedsRefresh() {
            completion(.success(current))
            return
        }
        relayRefreshRequestGeneration += 1
        let requestGen = relayRefreshRequestGeneration
        relayRefreshCancel?()
        refresh(current) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else {
                    completion(.failure(.cancelled))
                    return
                }
                guard !self.closed, self.local == nil,
                      self.relayRefreshRequestGeneration == requestGen else {
                    completion(.failure(.cancelled))
                    return
                }
                switch result {
                case .success(let fresh):
                    guard self.applyFreshRelay(fresh) else {
                        Diagnostics.shared.record(.nativeRelayRefresh(success: false))
                        completion(.failure(.originChanged))
                        return
                    }
                    Diagnostics.shared.record(.nativeRelayRefresh(success: true))
                    completion(.success(fresh))
                case .failure(let error):
                    Diagnostics.shared.record(.nativeRelayRefresh(success: false))
                    completion(.failure(error))
                }
            }
        }
    }

    private func finishSwitchToWebKit(fullPage: Bool) {
        relaySwitchInProgress = false
        let wasReady = nativeReady
        closeNativeSession()
        if wasReady {
            Diagnostics.shared.record(.streamLost)
            flushGeometryLog()
        }
        nativeTransport = false
        forceWebKit = true
        nativeState = .idle
        nativeReady = false
        nativeActiveTransport = nil
        nativeSourceSize = nil
        nativeBounds = nil
        loading = false
        nativeStatus.isHidden = true
        prefersFullWebPage = fullPage
        zoom = 1
        pan = .zero
        _ = refreshPresentation(notify: false)
        openWebPage()
        stateChanged()
    }

    func switchToWebKit(fullPage: Bool) {
        guard isNativeTransport, !relaySwitchInProgress else { return }
        nativePreparationGeneration += 1
        let prep = nativePreparationGeneration
        relayRefreshRequestGeneration += 1
        relayRefreshCancel?()
        closeNativeSession()
        if relayTicketNeedsRefresh() {
            relaySwitchInProgress = true
            nativeState = .connecting
            loading = true
            nativeStatus.frame = container.bounds
            nativeStatus.apply(.connecting("更新中继访问"))
            nativeStatus.isHidden = false
            stateChanged()
            refreshRelayAccessIfNeeded(force: true) { [weak self] result in
                guard let self else { return }
                guard !self.closed, self.isNativeTransport,
                      self.nativePreparationGeneration == prep else { return }
                switch result {
                case .success:
                    self.finishSwitchToWebKit(fullPage: fullPage)
                case .failure(let error):
                    self.relaySwitchInProgress = false
                    self.nativeState = .failed(.relayUnavailable)
                    self.loading = true
                    self.nativeStatus.frame = self.container.bounds
                    self.nativeStatus.apply(.failed(self.relayRefreshMessage(error),
                        transport: self.nativeActiveTransport?.consoleLabel ?? "原生视频"))
                    self.nativeStatus.isHidden = false
                    self.stateChanged()
                    self.failed(self.relayRefreshMessage(error))
                }
            }
            return
        }
        finishSwitchToWebKit(fullPage: fullPage)
    }
    private func closeNativeSession() {
        backgroundResumePending = false
        backgroundResuming = false
        nativeSession?.close()
        nativeSession = nil
        nativeVideoView?.removeFromSuperview()
        nativeVideoView = nil
    }

    func prepareBackgroundPause() {
        guard isNativeTransport, !closed, let session = nativeSession else {
            backgroundResumePending = false
            backgroundResuming = false
            return
        }
        session.remoteVideo.enteringBackground()
        if session.canPlayInBackground { return }
        session.enteringBackground()
        let resumableSession = NativeStartupResumePolicy.sessionResumable(
            nativeReady: nativeReady, pending: backgroundResumePending,
            armed: session.isResumeArmed, authenticated: session.isAuthenticated)
        if session.isBackgroundPaused {
            backgroundResuming = false
            backgroundResumePending = resumableSession && session.isResumeArmed
            return
        }
        guard resumableSession || nativeState.isConnecting else { return }
        let resumable = session.pauseForBackground()
        backgroundResuming = false
        if session.isBackgroundPaused, resumableSession, resumable {
            backgroundResumePending = true
            nativeState = .connecting
            nativeReady = false
            nativeActiveTransport = nil
            nativeSourceSize = nil
            nativeBounds = nil
            loading = true
            nativeVideoView?.removeFromSuperview()
            nativeVideoView = nil
            _ = refreshPresentation(notify: false)
            stateChanged()
            return
        }
        backgroundResumePending = false
        if session.isBackgroundPaused {
            closeNativeSession()
            nativeDidFail(.cancelled)
        }
    }

    @discardableResult
    func resumeAfterBackgroundIfNeeded() -> Bool {
        guard !closed, isNativeTransport, backgroundResumePending, !backgroundResuming,
              let session = nativeSession, session.isBackgroundPaused,
              NativeStartupResumePolicy.canResume(closed: closed, nativeTransport: isNativeTransport,
                                                   pending: backgroundResumePending,
                                                   resuming: backgroundResuming,
                                                   paused: session.isBackgroundPaused,
                                                   armed: session.isResumeArmed,
                                                   authenticated: session.isAuthenticated) else { return false }
        backgroundResuming = true
        nativeState = .connecting
        nativeReady = false
        nativeActiveTransport = nil
        nativeSourceSize = nil
        nativeBounds = nil
        loading = true
        nativeStatus.frame = container.bounds
        nativeStatus.apply(.connecting("原生视频"))
        nativeStatus.isHidden = false
        _ = refreshPresentation(notify: false)
        stateChanged()
        let started = session.resumeAfterBackground()
        Diagnostics.shared.record(.nativeSessionResume(success: started))
        if !started {
            backgroundResuming = false
            backgroundResumePending = false
            if nativeSession === session {
                closeNativeSession()
                nativeDidFail(.loginUnavailable)
            }
            return false
        }
        return true
    }
    private func recomputeNativeBounds() {
        guard let source = nativeSourceSize,
              let bounds = NativeGeometry.aspectFitBounds(source: source, viewSize: container.bounds.size) else {
            nativeBounds = nil
            return
        }
        nativeBounds = bounds
    }
    private func startNative(password: String, completion: @escaping (String?) -> Void) {
        if closed {
            completion(NativeSessionError.cancelled.userMessage)
            return
        }
        nativePreparationGeneration += 1
        let prep = nativePreparationGeneration
        if relayTicketNeedsRefresh() {
            nativeState = .connecting
            loading = true
            nativeStatus.frame = container.bounds
            nativeStatus.apply(.connecting("更新中继访问"))
            nativeStatus.isHidden = false
            stateChanged()
            refreshRelayAccessIfNeeded(force: true) { [weak self] result in
                guard let self else { return }
                guard self.nativePreparationGeneration == prep else {
                    completion(NativeSessionError.cancelled.userMessage)
                    return
                }
                guard !self.closed, self.isNativeTransport else {
                    completion(NativeSessionError.cancelled.userMessage)
                    return
                }
                switch result {
                case .success:
                    self.beginNative(password: password, completion: completion, prep: prep)
                case .failure(let error):
                    self.nativeState = .waitingLogin
                    self.loading = true
                    self.nativeStatus.frame = self.container.bounds
                    self.nativeStatus.apply(.waitingLogin)
                    self.nativeStatus.isHidden = false
                    self.stateChanged()
                    completion(self.relayRefreshMessage(error))
                }
            }
            return
        }
        beginNative(password: password, completion: completion, prep: prep)
    }

    private func beginNative(password: String, completion: @escaping (String?) -> Void, prep: Int) {
        guard !closed, isNativeTransport, nativePreparationGeneration == prep else {
            completion(NativeSessionError.cancelled.userMessage)
            return
        }
        guard let endpoint = NativeEndpoint.make(local: local, relay: relay) else {
            Diagnostics.shared.record(.nativeSessionFailure(.origin))
            completion(NativeSessionError.invalidOrigin.userMessage)
            return
        }
        if local == nil, relay != nil { relayTicketUsed = true }
        closeNativeSession()
        nativeTransport = true
        forceWebKit = false
        nativeState = .connecting
        nativeReady = false
        nativeActiveTransport = nil
        loading = true
        nativeSourceSize = nil
        nativeBounds = nil
        nativeStatus.frame = container.bounds
        nativeStatus.apply(.connecting("原生视频"))
        nativeStatus.isHidden = false
        Diagnostics.shared.record(.nativeSessionStart)
        let session = NativeWebRTCSession(endpoint: endpoint,
                                          preference: NativeTransportPreference.load())
        nativeSession = session
        session.onNotice = { [weak self] message in self?.failed(message) }
        session.onRestart = { [weak self, weak session] in
            guard let self, let session, self.nativeSession === session else { return }
            self.nativeReady = false
            self.nativeState = .connecting
            self.loading = true
            self.nativeStatus.apply(.connecting("重新建立媒体连接"))
            self.nativeStatus.isHidden = false
            self.stateChanged()
        }
        session.onTransportChange = { [weak self, weak session] transport in
            guard let self, let session, self.nativeSession === session else { return }
            self.nativeActiveTransport = transport
            Diagnostics.shared.record(.consoleTransport(transport.consoleTransport))
            self.installNativeVideoView(session.videoView)
            if self.nativeState != .ready {
                self.nativeStatus.apply(.connecting(transport.consoleLabel))
            }
        }
        session.onVideoViewChanged = { [weak self, weak session] view in
            guard let self, let session, self.nativeSession === session else { return }
            self.installNativeVideoView(view)
        }
        session.onReady = { [weak self, weak session] size in
            guard let self, let session, self.nativeSession === session else { return }
            self.nativeDidBecomeReady(size)
        }
        session.onFrameSize = { [weak self, weak session] size in
            guard let self, let session, self.nativeSession === session else { return }
            self.nativeDidResize(size)
        }
        session.onFailure = { [weak self, weak session] error in
            guard let self, let session, self.nativeSession === session else { return }
            self.nativeDidFail(error)
        }
        inputTransport = .unavailable
        session.onInputTransport = { [weak self, weak session] transport in
            guard let self, let session, self.nativeSession === session else { return }
            self.inputTransport = transport
            Diagnostics.shared.record(.nativeSessionInput(transport))
        }
        _ = refreshPresentation(notify: false)
        stateChanged()
        session.start(password: password) { [weak self, weak session] error in
            DispatchQueue.main.async {
                guard let self else {
                    completion(error?.userMessage ?? "原生连接已中断，请重试或切换网页版。")
                    return
                }
                if let error {
                    guard let session, self.nativeSession === session, !self.closed,
                          self.isNativeTransport else {
                        completion(NativeSessionError.cancelled.userMessage)
                        return
                    }
                    self.nativeSession = nil
                    self.nativeState = .waitingLogin
                    self.loading = true
                    self.nativeStatus.apply(.waitingLogin)
                    Diagnostics.shared.record(.nativeSessionFailure(error.diagnostic))
                    completion(error.userMessage)
                    return
                }
                guard let session, self.nativeSession === session, !self.closed,
                      self.isNativeTransport else {
                    completion(NativeSessionError.cancelled.userMessage)
                    return
                }
                if self.nativeState == .connecting {
                    self.installNativeVideoView(session.videoView)
                    self.nativeStatus.apply(.connecting(self.nativeActiveTransport?.consoleLabel ?? "原生视频"))
                }
                completion(nil)
            }
        }
    }
    private func installNativeVideoView(_ view: UIView?) {
        if let previous = nativeVideoView, previous !== view {
            previous.isHidden = true
            if previous.superview === stage { previous.removeFromSuperview() }
        }
        nativeVideoView = view
        let paused = nativeSession?.isBackgroundPaused == true
        guard let view, isNativeTransport, !paused else { return }
        if view.superview !== stage { stage.addSubview(view) }
        if nativeState == .ready, isDesktopActive, let layout = desktopPresentation {
            view.frame = layout.rawRect
            view.isHidden = false
        } else if nativeState == .waitingLogin || nativeState.isConnecting {
            let size = container.bounds.size
            view.frame = CGRect(origin: .zero, size: size.width > 1 && size.height > 1
                ? size : CGSize(width: 16, height: 16))
            view.isHidden = false
        } else {
            view.isHidden = true
        }
    }
    private func nativeDidBecomeReady(_ size: CGSize) {
        guard isNativeTransport else { return }
        backgroundResumePending = false
        backgroundResuming = false
        nativeSourceSize = size
        recomputeNativeBounds()
        nativeReady = true
        nativeState = .ready
        loading = false
        nativeStatus.isHidden = true
        sawStream = true
        Diagnostics.shared.record(.nativeSessionReady)
        Diagnostics.shared.record(.streamReady(width: Int(size.width.rounded()), height: Int(size.height.rounded())))
        _ = refreshPresentation(notify: false)
        installNativeVideoView(nativeSession?.videoView)
        stateChanged()
    }
    private func nativeDidResize(_ size: CGSize) {
        guard isNativeTransport else { return }
        nativeSourceSize = size
        recomputeNativeBounds()
        _ = refreshPresentation(notify: true)
        installNativeVideoView(nativeSession?.videoView)
        stateChanged()
    }
    private func nativeDidFail(_ error: NativeSessionError) {
        backgroundResumePending = false
        backgroundResuming = false
        let wasReady = nativeReady
        nativeSession = nil
        nativeVideoView?.removeFromSuperview()
        nativeVideoView = nil
        nativeReady = false
        nativeSourceSize = nil
        nativeBounds = nil
        nativeState = .failed(error)
        loading = true
        if wasReady {
            Diagnostics.shared.record(.streamLost)
            flushGeometryLog()
        }
        Diagnostics.shared.record(.nativeSessionFailure(error.diagnostic))
        let transport = nativeActiveTransport?.consoleLabel ?? "原生视频"
        nativeStatus.frame = container.bounds
        nativeStatus.apply(.failed(error.userMessage, transport: transport))
        nativeStatus.isHidden = false
        _ = refreshPresentation(notify: false)
        stateChanged()
    }
    private func push(_ config: WKWebViewConfiguration) -> WKWebView {
        send(Command(op: "hide"))
        page?.isHidden = true
        var initialSize = container.bounds.size
        if initialSize.width <= 1 || initialSize.height <= 1 { initialSize = stage.bounds.size }
        if initialSize.width <= 1 || initialSize.height <= 1 { initialSize = UIScreen.main.bounds.size }
        let initialRect = CGRect(origin: .zero, size: initialSize)
        if initialSize.width > 1, initialSize.height > 1, stage.bounds.size != initialSize {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stage.transform = .identity
            stage.bounds = initialRect
            stage.center = CGPoint(x: initialSize.width / 2, y: initialSize.height / 2)
            overlay.frame = initialRect
            CATransaction.commit()
        }
        let web = WKWebView(frame: initialRect, configuration: config)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.underPageBackgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        web.allowsBackForwardNavigationGestures = false
        pages.append(web)
        stage.addSubview(web)
        _ = refreshPresentation(notify: false)
        observeActivePage()
        stateChanged()
        return web
    }
    var canReloadWebPage: Bool { !closed && !isNativeTransport && !practice && page != nil }
    var canNavigateBack: Bool { canReloadWebPage && (page?.canGoBack == true || pages.count > 1) }

    func back() {
        guard canNavigateBack else { return }
        send(Command(op: "hide"))
        if let web = page, web.canGoBack { web.goBack() }
        else if pages.count > 1 { pop() }
    }
    private func pop() {
        send(Command(op: "hide"))
        guard let web = pages.popLast() else { return }
        web.navigationDelegate = nil; web.uiDelegate = nil
        web.stopLoading(); web.removeFromSuperview()
        let removed = surfaces.removeValue(forKey: ObjectIdentifier(web))
        activeFrames.removeValue(forKey: ObjectIdentifier(web))
        if removed != nil {
            flushGeometryLog()
            Diagnostics.shared.record(.streamLost)
        }
        page?.isHidden = false
        loading = page?.isLoading ?? false
        _ = refreshPresentation(notify: false)
        updateWebCover()
        observeActivePage()
        stateChanged()
    }
    func close() {
        closed = true
        relaySwitchInProgress = false
        nativePreparationGeneration += 1
        relayRefreshRequestGeneration += 1
        relayRefreshCancel?()
        Diagnostics.shared.record(.consoleClosed)
        flushGeometryLog()
        flushRefitLog()
        stateChanged = {}; failed = { _ in }
        if nativeReady {
            Diagnostics.shared.record(.streamLost)
            flushGeometryLog()
        }
        closeNativeSession()
        nativeReady = false
        nativeStatus.isHidden = true
        stopWebCoverScan()
        cancelWebCoverTimeout()
        webCover.isHidden = true
        webCoverSpinner.stopAnimating()
        while !pages.isEmpty { pop() }
        clearViewportObservations()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        container.removeFromSuperview()
    }
    func receive(_ message: WKScriptMessage) {
        guard let web = message.webView, pages.contains(web),
              let body = message.body as? [String: Any], let id = body["id"] as? String else { return }
        let origin = message.frameInfo.securityOrigin
        guard trustedOrigin(origin, web: web, mainFrame: message.frameInfo.isMainFrame) else { return }
        if let status = body["hidStatus"] as? String {
            if web === page, let route = WebHIDRouteStatus(rawValue: status) {
                webHIDRouteStatus = route
                Diagnostics.shared.record(.webHIDRoute(route))
            }
            return
        }
        guard let ready = body["ready"] as? Bool else { return }
        let key = ObjectIdentifier(web)
        var boundsChanged = false
        if ready {
            if let existing = surfaces[key], existing.id != id { return }
            let previous = surfaces[key]
            let parsedBounds = Self.parseBounds(body)
            let parsedFull = Self.parseFull(body)
            let parsedSource = Self.parseSource(body)
            if body["bounds"] != nil && parsedBounds == nil { return }
            if body["full"] != nil && parsedFull == nil { return }
            if body["source"] != nil && parsedSource == nil { return }
            guard parsedBounds != nil || previous != nil else { return }
            if parsedBounds != nil || parsedFull != nil || parsedSource != nil { boundsRevision += 1 }
            let bounds = parsedBounds ?? previous!.bounds
            let full = parsedFull ?? previous?.full ?? CGSize(width: bounds.width, height: bounds.height)
            let source = parsedSource ?? previous?.source
            surfaces[key] = Surface(id: id, frame: message.frameInfo, bounds: bounds, full: full, source: source)
            activeFrames[key] = message.frameInfo
            let visuallyChanged = previous == nil || Self.boundsDiffer(previous!.bounds, bounds)
            boundsChanged = visuallyChanged
            if previous == nil {
                let width = Self.diagnosticDimension(source?.width)
                let height = Self.diagnosticDimension(source?.height)
                if sawStream {
                    Diagnostics.shared.record(.streamRecovered(width: width, height: height))
                } else {
                    sawStream = true
                    Diagnostics.shared.record(.streamReady(width: width, height: height))
                }
            }
            if let parsedBounds { logGeometry(parsedBounds) }
        } else if surfaces[key]?.id == id {
            surfaces[key] = nil
            activeFrames[key] = message.frameInfo
            flushGeometryLog()
            Diagnostics.shared.record(.streamLost)
        }
        if web === page {
            _ = refreshPresentation(notify: false)
            updateWebCover()
            if boundsChanged, isDesktopActive {
                let size = container.bounds.size
                logDesktopRefit(width: Self.boundedLocalDimension(size.width),
                                height: Self.boundedLocalDimension(size.height),
                                zoomPercent: Self.zoomPercent(zoom))
            }
            stateChanged()
        }
    }
    private static func diagnosticDimension(_ value: CGFloat?) -> Int {
        guard let value, value.isFinite, value > 0 else { return 0 }
        return Int(min(value, 100000).rounded())
    }
    private static func boundedLocalDimension(_ value: CGFloat) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return Int(min(value, 100000).rounded())
    }
    private static func zoomPercent(_ value: CGFloat) -> Int {
        Int((DesktopPresentation.clampZoom(value) * 100).rounded())
    }
    private func logDesktopRefit(width: Int, height: Int, zoomPercent: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        if lastRefitLogTime == 0 || now - lastRefitLogTime >= 1.5 {
            refitLogWork?.cancel()
            refitLogWork = nil
            pendingRefitLog = nil
            refitSkipped = 0
            lastRefitLogTime = now
            Diagnostics.shared.record(.desktopRefit(width: width, height: height,
                                                    zoomPercent: zoomPercent, skipped: 0))
            return
        }
        pendingRefitLog = (width, height, zoomPercent)
        refitSkipped += 1
        refitLogWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushRefitLog() }
        refitLogWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
    private func flushRefitLog() {
        refitLogWork?.cancel()
        refitLogWork = nil
        guard let pending = pendingRefitLog else { return }
        let skipped = refitSkipped
        refitSkipped = 0
        pendingRefitLog = nil
        lastRefitLogTime = ProcessInfo.processInfo.systemUptime
        Diagnostics.shared.record(.desktopRefit(width: pending.width, height: pending.height,
                                                zoomPercent: pending.zoomPercent, skipped: skipped))
    }
    private static func boundsDiffer(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) > 0.005 || abs(a.minY - b.minY) > 0.005 ||
            abs(a.width - b.width) > 0.005 || abs(a.height - b.height) > 0.005
    }
    private func logGeometry(_ raw: CGRect) {
        let normalized = CGRect(x: min(1, max(0, raw.minX)), y: min(1, max(0, raw.minY)),
                                width: min(1, raw.width), height: min(1, raw.height))
        if let last = lastLoggedGeometry, !Self.boundsDiffer(last, normalized) { return }
        pendingGeometry = normalized
        let now = ProcessInfo.processInfo.systemUptime
        if lastLoggedGeometry == nil || now - lastGeometryLogTime >= 1.5 {
            flushGeometryLog()
            return
        }
        geometrySkipped += 1
        geometryLogWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushGeometryLog() }
        geometryLogWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
    private func flushGeometryLog() {
        geometryLogWork?.cancel()
        geometryLogWork = nil
        guard let geometry = pendingGeometry else {
            geometrySkipped = 0
            return
        }
        let skipped = geometrySkipped
        geometrySkipped = 0
        pendingGeometry = nil
        lastLoggedGeometry = geometry
        lastGeometryLogTime = ProcessInfo.processInfo.systemUptime
        Diagnostics.shared.record(.geometrySummary(
            xPermille: Int((geometry.minX * 1000).rounded()),
            yPermille: Int((geometry.minY * 1000).rounded()),
            widthPermille: Int((geometry.width * 1000).rounded()),
            heightPermille: Int((geometry.height * 1000).rounded()),
            skipped: skipped))
    }
    private func trustedOrigin(_ origin: WKSecurityOrigin, web: WKWebView, mainFrame: Bool) -> Bool {
        if practice {
            return mainFrame && web.url?.isFileURL == true
        } else if let local {
            return origin.protocol == "https" && origin.host == local.host &&
                (origin.port == 0 ? 443 : origin.port) == (local.port ?? 443)
        }
        return origin.protocol == "https" && (origin.port == 0 || origin.port == 443) &&
            (URL(string: "https://" + origin.host).map(Cloud.allowed) ?? false)
    }
    private func trustedDocument(_ web: WKWebView) -> Bool {
        guard let url = web.url, url.absoluteString != "about:blank", permits(url) else { return false }
        if practice { return url.isFileURL && url.lastPathComponent == "practice.html" }
        return true
    }
    private func viewportValues(for web: WKWebView) -> [String: Any]? {
        let scroll = web.scrollView
        let zoom = scroll.zoomScale
        let bounds = web.bounds
        let offset = scroll.contentOffset
        guard zoom.isFinite, zoom > 0,
              bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
              offset.x.isFinite, offset.y.isFinite else { return nil }
        let x = offset.x / zoom, y = offset.y / zoom
        let width = bounds.width / zoom, height = bounds.height / zoom
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return ["x": Double(x), "y": Double(y), "width": Double(width), "height": Double(height),
                "zoom": Double(zoom)]
    }
    private func sendViewport(for web: WKWebView) {
        guard web === page, !loading, trustedDocument(web), let viewport = viewportValues(for: web) else { return }
        let script = "window.touchViewport && window.touchViewport(viewport)"
        let arguments: [String: Any] = ["viewport": viewport]
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .defaultClient) { _ in }
        let key = ObjectIdentifier(web)
        if let frame = activeFrames[key], !frame.isMainFrame,
           trustedOrigin(frame.securityOrigin, web: web, mainFrame: false) {
            web.callAsyncJavaScript(script, arguments: arguments, in: frame, in: .defaultClient) { _ in }
        }
    }
    private func scheduleViewport(for web: WKWebView? = nil) {
        guard let page else { return }
        if let web, web !== page { return }
        guard !viewportScheduled else { return }
        viewportScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewportScheduled = false
            guard let web = self.page else { return }
            self.sendViewport(for: web)
        }
    }
    private func clearViewportObservations() {
        viewportObservations.forEach { $0.invalidate() }
        viewportObservations.removeAll()
    }
    private func observeActivePage() {
        clearViewportObservations()
        guard let web = page else { return }
        let scroll = web.scrollView
        viewportObservations = [
            scroll.observe(\.contentOffset, options: [.new]) { [weak self, weak web] _, _ in
                guard let self, let web else { return }
                self.scheduleViewport(for: web)
            },
            scroll.observe(\.zoomScale, options: [.new]) { [weak self, weak web] _, _ in
                guard let self, let web else { return }
                self.scheduleViewport(for: web)
            },
            scroll.observe(\.bounds, options: [.new]) { [weak self, weak web] _, _ in
                guard let self, let web else { return }
                self.scheduleViewport(for: web)
            }
        ]
        scheduleViewport(for: web)
    }
    private var desktopCapable: Bool {
        desktopOverride || (!practice && (local != nil || relay != nil))
    }
    private var liveDesktop: Bool {
        if isNativeTransport {
            guard nativeState == .ready, !prefersFullWebPage, !loading,
                  let bounds = nativeBounds,
                  container.bounds.width > 1, container.bounds.height > 1 else { return false }
            return DesktopPresentation(rawBounds: bounds, viewSize: container.bounds.size).isValid
        }
        guard desktopCapable, !prefersFullWebPage, !loading,
              let web = page, let surface = surfaces[ObjectIdentifier(web)],
              trustedDocument(web), container.bounds.width > 1, container.bounds.height > 1 else {
            return false
        }
        return DesktopPresentation(rawBounds: surface.bounds, viewSize: container.bounds.size).isValid
    }
    var isDesktopActive: Bool { liveDesktop }
    var isFullWebPagePreferred: Bool { prefersFullWebPage }
    var canToggleDesktopPresentation: Bool { desktopCapable && (page != nil || isNativeTransport) }
    var desktopPresentation: DesktopPresentation? {
        guard liveDesktop else { return nil }
        return currentDesktopLayout()
    }
    private func currentDesktopLayout() -> DesktopPresentation? {
        if isNativeTransport {
            guard let bounds = nativeBounds else { return nil }
            let scale = max(1, container.traitCollection.displayScale)
            let points = nativeSourceSize.map { CGSize(width: $0.width / scale, height: $0.height / scale) }
            let layout = DesktopPresentation(rawBounds: bounds, viewSize: container.bounds.size,
                                             zoom: zoom, pan: pan, options: nativeViewOptions,
                                             sourcePointSize: points)
            return layout.isValid ? layout : nil
        }
        guard let web = page, let surface = surfaces[ObjectIdentifier(web)] else { return nil }
        let layout = DesktopPresentation(rawBounds: surface.bounds, viewSize: container.bounds.size,
                                         zoom: zoom, pan: pan)
        return layout.isValid ? layout : nil
    }
    func containerDidResize() {
        let size = container.bounds.size
        nativeStatus.frame = CGRect(origin: .zero, size: size)
        webCover.frame = CGRect(origin: .zero, size: size)
        guard size.width > 0, size.height > 0, size != lastContainerSize else { return }
        lastContainerSize = size
        let width = Self.boundedLocalDimension(size.width), height = Self.boundedLocalDimension(size.height)
        Diagnostics.shared.record(.viewSize(width: width, height: height))
        recomputeNativeBounds()
        _ = refreshPresentation(notify: true)
        if isDesktopActive {
            logDesktopRefit(width: width, height: height, zoomPercent: Self.zoomPercent(zoom))
        }
    }
    private func normalizePageViewportIfNeeded(_ web: WKWebView) {
        let scroll = web.scrollView
        let offset = scroll.contentOffset
        guard abs(scroll.zoomScale - 1) > 0.001 || abs(offset.x) > 0.5 || abs(offset.y) > 0.5 else { return }
        scroll.setZoomScale(1, animated: false)
        scroll.setContentOffset(.zero, animated: false)
        scheduleViewport(for: web)
    }
    @discardableResult
    private func refreshPresentation(notify: Bool) -> Bool {
        let size = container.bounds.size
        guard size.width > 0, size.height > 0 else { return false }
        let active = liveDesktop
        let wasApplied = desktopApplied
        if active && !wasApplied {
            zoom = 1
            pan = .zero
            restoreLayout()
            if !isNativeTransport, let web = page { normalizePageViewportIfNeeded(web) }
        }
        let layout = active ? currentDesktopLayout() : nil
        let nowActive = active && layout != nil
        let signature: String
        if let layout, nowActive {
            signature = "live|" + layout.signature
        } else {
            signature = "normal|\(String(format: "%.2f", Double(size.width)))x\(String(format: "%.2f", Double(size.height)))"
        }
        let changed = signature != appliedPresentationSignature || desktopApplied != nowActive
        if changed {
            let sizeChanged = size != lastPresentationSize
            if let layout, nowActive {
                applyActive(layout, size: size, updateWebViews: !wasApplied || sizeChanged)
            } else {
                applyNormal(size: size, updateWebViews: true)
            }
            lastPresentationSize = size
        }
        desktopApplied = nowActive
        if changed {
            appliedPresentationSignature = signature
            boundsRevision += 1
            if nowActive && !wasApplied {
                Diagnostics.shared.record(.desktopEnter)
            } else if !nowActive && wasApplied {
                let reason: DesktopExitReason
                if prefersFullWebPage {
                    reason = .fullWebPage
                } else if isNativeTransport, nativeFailed {
                    reason = .streamLost
                } else if loading {
                    reason = .navigation
                } else if page == nil {
                    reason = .close
                } else if let web = page, surfaces[ObjectIdentifier(web)] == nil {
                    reason = .streamLost
                } else {
                    reason = .close
                }
                Diagnostics.shared.record(.desktopExit(reason))
            }
            if notify, page != nil || isNativeTransport { stateChanged() }
        }
        return changed
    }
    private func applyNormal(size: CGSize, updateWebViews: Bool) {
        let rect = CGRect(origin: .zero, size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if stage.layer.mask != nil { stage.layer.mask = nil }
        if stage.transform != .identity { stage.transform = .identity }
        if stage.bounds.size != size { stage.bounds = rect }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        if stage.center != center { stage.center = center }
        if overlay.frame.size != size { overlay.frame = rect }
        CATransaction.commit()
        if updateWebViews {
            for web in pages where web.superview === stage {
                if web.frame != rect { web.frame = rect }
                if !web.isUserInteractionEnabled { web.isUserInteractionEnabled = true }
            }
        }
        if isNativeTransport, let view = nativeSession?.videoView { view.isHidden = true }
        if !overlay.isHidden { overlay.isHidden = true }
        if overlay.isUserInteractionEnabled { overlay.isUserInteractionEnabled = false }
        pinchActive = false
        panActive = false
        ignorePan = false
        pinchAnchor = nil
        if directLongPressActive {
            directLongPressActive = false
            onDirectLongPressEnded?()
        }
        if directScrollActive {
            directScrollActive = false
            onDirectScrollEnded?()
        }
    }
    private func applyActive(_ layout: DesktopPresentation, size: CGSize, updateWebViews: Bool) {
        let rect = CGRect(origin: .zero, size: size)
        let mask: CALayer
        if let existing = stage.layer.mask {
            mask = existing
        } else {
            mask = CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            mask.contentsScale = UIScreen.main.scale
            stage.layer.mask = mask
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if stage.bounds.size != size { stage.bounds = rect }
        stage.transform = layout.hostTransform
        stage.center = layout.hostCenter
        mask.frame = layout.maskFrame
        if overlay.frame.size != size { overlay.frame = rect }
        CATransaction.commit()
        if isNativeTransport {
            if let view = nativeSession?.videoView {
                if view.superview !== stage { stage.addSubview(view) }
                view.frame = layout.rawRect
                view.isHidden = false
            }
        } else if updateWebViews {
            for web in pages where web.superview === stage {
                if web.frame != rect { web.frame = rect }
                if web.isUserInteractionEnabled { web.isUserInteractionEnabled = false }
            }
        }
        if overlay.isHidden { overlay.isHidden = false }
        if !overlay.isUserInteractionEnabled { overlay.isUserInteractionEnabled = true }
    }
    func applyDesktopView(zoom newZoom: CGFloat, pan newPan: CGPoint) {
        guard isDesktopActive else { return }
        zoom = DesktopPresentation.clampZoom(newZoom)
        pan = newPan
        _ = refreshPresentation(notify: true)
    }
    func setFullWebPage(_ full: Bool) {
        if isNativeTransport {
            switchToWebKit(fullPage: full)
            return
        }
        guard canToggleDesktopPresentation, prefersFullWebPage != full else { return }
        prefersFullWebPage = full
        zoom = 1
        pan = .zero
        if !full {
            webCoverLoginDetected = false
            webCoverTimedOut = false
            wb_resetScanAndTimeout()
        }
        _ = refreshPresentation(notify: true)
        updateWebCover()
        Diagnostics.shared.record(.desktopFullWebPage(full))
    }
    /// Reproject the local cursor before notifying the UI so it stays on the same remote pixel.
    func fitDesktop(keeping pointer: CGPoint) -> CGPoint? {
        guard !localGesturesFrozen, ready, !loading, let before = desktopPresentation, before.needsFit else { return nil }
        let host = before.inverseHost(CGPoint(x: pointer.x * before.viewSize.width,
                                               y: pointer.y * before.viewSize.height))
        pinchActive = false
        pinchAnchor = nil
        panActive = false
        ignorePan = false
        zoom = 1
        pan = .zero
        if isNativeTransport, nativeViewOptions.mode == .original, currentDesktopLayout()?.needsFit == true {
            nativeViewOptions.mode = .adaptive
        }
        _ = refreshPresentation(notify: false)
        guard let after = desktopPresentation else { return nil }
        let point = after.containerPoint(forHost: host)
        return CGPoint(x: point.x / after.viewSize.width, y: point.y / after.viewSize.height)
    }

    func resetViewing() {
        let kind: PointerResetKind = isDesktopActive ? .desktopLive :
            (ready ? .webpageNormal : .webpageDisconnected)
        if isDesktopActive {
            zoom = 1
            pan = .zero
            _ = refreshPresentation(notify: true)
            if let web = page { normalizePageViewportIfNeeded(web) }
        } else {
            zoom = 1
            pan = .zero
            _ = refreshPresentation(notify: false)
            if let web = page {
                web.scrollView.setZoomScale(1, animated: false)
                web.scrollView.setContentOffset(.zero, animated: false)
            }
        }
        let layout = desktopPresentation
        Diagnostics.shared.record(.pointerReset(kind: kind,
            zoomPercent: Int(((layout?.zoom ?? 1) * 100).rounded()),
            panX: Int((layout?.effectivePan.x ?? 0).rounded()),
            panY: Int((layout?.effectivePan.y ?? 0).rounded())))
        if let web = page { scheduleViewport(for: web) }
    }
    func trackpadPinchBegan(at point: CGPoint) { overlayPinchBegan(point) }
    func trackpadPinchChanged(_ scale: CGFloat, at point: CGPoint) { overlayPinchChanged(scale, point) }
    func trackpadPinchEnded() { overlayPinchEnded() }
    func trackpadPanBegan() { overlayPanBegan() }
    func trackpadPanChanged(_ translation: CGPoint) { overlayPanChanged(translation) }
    func trackpadPanEnded() { overlayPanEnded() }
    func snapshotForLoupe(atContainerPoint point: CGPoint, completion: @escaping (UIImage?) -> Void) {
        guard isDesktopActive, let layout = desktopPresentation else { completion(nil); return }
        if isNativeTransport {
            nativeSession?.snapshotForLoupe(atContainerPoint: point, layout: layout, completion: completion)
            return
        }
        guard let web = page else { completion(nil); return }
        let host = layout.inverseHost(point)
        let bounds = web.bounds
        guard bounds.width > 1, bounds.height > 1 else { completion(nil); return }
        let scale = max(0.01, layout.displayScale)
        let side = min(max(8, 44 / scale), min(bounds.width, bounds.height))
        let x = min(max(0, host.x - side / 2), max(0, bounds.width - side))
        let y = min(max(0, host.y - side / 2), max(0, bounds.height - side))
        let rect = CGRect(x: x, y: y, width: side, height: side)
        guard rect.width > 4, rect.height > 4 else { completion(nil); return }
        let config = WKSnapshotConfiguration()
        config.rect = rect
        config.snapshotWidth = NSNumber(value: 120)
        config.afterScreenUpdates = false
        web.takeSnapshot(with: config) { [weak self, weak web] image, error in
            DispatchQueue.main.async {
                guard let self, let web, self.page === web, self.isDesktopActive else {
                    completion(nil)
                    return
                }
                completion(error == nil ? image : nil)
            }
        }
    }
    private func normalizedContainerPoint(_ point: CGPoint) -> CGPoint? {
        let size = container.bounds.size
        guard size.width > 1, size.height > 1 else { return nil }
        let normalized = CGPoint(x: point.x / size.width, y: point.y / size.height)
        guard normalized.x.isFinite, normalized.y.isFinite else { return nil }
        return normalized
    }
    private func directPointIfInside(_ point: CGPoint) -> CGPoint? {
        guard isDesktopActive, let layout = desktopPresentation, layout.contains(point) else { return nil }
        return normalizedContainerPoint(point)
    }
    private func overlayTapped(_ point: CGPoint) {
        guard !localGesturesFrozen, isDesktopActive, let layout = desktopPresentation,
              !pinchActive, !panActive, !directLongPressActive, !directScrollActive else { return }
        if layout.contains(point) {
            guard let normalized = normalizedContainerPoint(point) else { return }
            onDirectTap?(normalized, 1)
        } else {
            onMenuRequest()
        }
    }
    private func overlayDoubleTapped(_ point: CGPoint) {
        guard !localGesturesFrozen, !pinchActive, !panActive, !directLongPressActive, !directScrollActive,
              let normalized = directPointIfInside(point) else { return }
        onDirectTap?(normalized, 2)
    }
    private func overlayRightTapped(_ point: CGPoint) {
        guard !localGesturesFrozen, !pinchActive, !panActive, !directLongPressActive, !directScrollActive,
              let normalized = directPointIfInside(point) else { return }
        onDirectRightTap?(normalized)
    }
    private func overlayLongPressBegan(_ point: CGPoint) {
        guard !localGesturesFrozen, !pinchActive, !panActive, !directLongPressActive, !directScrollActive,
              let normalized = directPointIfInside(point) else { return }
        directLongPressActive = true
        onDirectLongPressBegan?(normalized)
    }
    private func overlayLongPressMoved(_ point: CGPoint) {
        guard !localGesturesFrozen, isDesktopActive, directLongPressActive,
              let normalized = normalizedContainerPoint(point) else { return }
        onDirectLongPressMoved?(normalized)
    }
    private func overlayLongPressEnded() {
        guard directLongPressActive else { return }
        directLongPressActive = false
        onDirectLongPressEnded?()
    }
    private func overlayScrollBegan(_ point: CGPoint) {
        guard !localGesturesFrozen, !pinchActive, !panActive, !directLongPressActive, !directScrollActive,
              let normalized = directPointIfInside(point) else { return }
        directScrollActive = true
        onDirectScrollBegan?(normalized)
    }
    private func overlayScrollChanged(_ delta: CGPoint) {
        guard !localGesturesFrozen, directScrollActive, delta.x.isFinite, delta.y.isFinite else { return }
        onDirectScrollDelta?(delta)
    }
    private func overlayScrollEnded() {
        guard directScrollActive else { return }
        directScrollActive = false
        onDirectScrollEnded?()
    }
    private func overlayPinchBegan(_ point: CGPoint) {
        guard !localGesturesFrozen, isDesktopActive, let layout = desktopPresentation,
              !directLongPressActive, !directScrollActive else { return }
        pinchActive = true
        if panActive { ignorePan = true }
        pinchStartZoom = zoom
        pinchAnchor = layout.inverseHost(layout.clampPointToClipped(point))
        Diagnostics.shared.record(.desktopZoomStart)
    }
    private func overlayPinchChanged(_ scale: CGFloat, _ point: CGPoint) {
        guard !localGesturesFrozen, isDesktopActive, pinchActive, let anchor = pinchAnchor,
              let layout = desktopPresentation else { return }
        let result = layout.anchored(hostPoint: anchor, at: point, zoom: pinchStartZoom * scale)
        if abs(result.zoom - zoom) > 0.0001 || hypot(result.pan.x - pan.x, result.pan.y - pan.y) > 0.05 {
            zoom = result.zoom
            pan = result.pan
            _ = refreshPresentation(notify: true)
        }
    }
    private func overlayPinchEnded() {
        pinchActive = false
        pinchAnchor = nil
        ignorePan = panActive
        if isDesktopActive {
            let layout = desktopPresentation
            Diagnostics.shared.record(.desktopZoomEnd(
                zoomPercent: Int(((layout?.zoom ?? zoom) * 100).rounded()),
                panX: Int((layout?.effectivePan.x ?? pan.x).rounded()),
                panY: Int((layout?.effectivePan.y ?? pan.y).rounded())))
        }
    }
    private func overlayPanBegan() {
        guard !localGesturesFrozen, isDesktopActive, !directLongPressActive, !directScrollActive else { return }
        panActive = true
        if pinchActive {
            ignorePan = true
        } else {
            ignorePan = false
            panStart = pan
        }
    }
    private func overlayPanChanged(_ translation: CGPoint) {
        guard !localGesturesFrozen, isDesktopActive, panActive, !pinchActive, !ignorePan,
              let layout = desktopPresentation else { return }
        let clamped = layout.clampedPan(CGPoint(x: panStart.x + translation.x,
                                                y: panStart.y + translation.y))
        if hypot(clamped.x - pan.x, clamped.y - pan.y) > 0.05 {
            pan = clamped
            _ = refreshPresentation(notify: true)
        }
    }
    private func overlayPanEnded() {
        panActive = false
        ignorePan = false
        if isDesktopActive {
            let layout = desktopPresentation
            Diagnostics.shared.record(.desktopPanEnd(
                zoomPercent: Int(((layout?.zoom ?? zoom) * 100).rounded()),
                panX: Int((layout?.effectivePan.x ?? pan.x).rounded()),
                panY: Int((layout?.effectivePan.y ?? pan.y).rounded())))
        }
    }
    private static func parseFull(_ body: [String: Any]) -> CGSize? {
        guard let raw = body["full"] as? [String: Any],
              let width = number(raw["width"]), let height = number(raw["height"]),
              width > 0, height > 0 else { return nil }
        return CGSize(width: min(1000, width), height: min(1000, height))
    }
    private static func parseSource(_ body: [String: Any]) -> CGSize? {
        guard let raw = body["source"] as? [String: Any],
              let width = number(raw["width"]), let height = number(raw["height"]),
              width > 0, height > 0 else { return nil }
        return CGSize(width: min(100000, width), height: min(100000, height))
    }
    private static func number(_ value: Any?) -> CGFloat? {
        guard let number = value as? NSNumber else { return nil }
        let result = CGFloat(number.doubleValue)
        return result.isFinite ? result : nil
    }
    private static func parseBounds(_ body: [String: Any]) -> CGRect? {
        guard let raw = body["bounds"] as? [String: Any] else { return nil }
        func value(_ key: String) -> CGFloat? {
            guard let number = raw[key] as? NSNumber else { return nil }
            let result = CGFloat(number.doubleValue)
            return result.isFinite ? result : nil
        }
        guard let x = value("x"), let y = value("y"),
              let width = value("width"), let height = value("height"),
              width > 0, height > 0 else { return nil }
        let right = x + width, bottom = y + height
        guard right.isFinite, bottom.isFinite else { return nil }
        let left = min(1, max(0, x))
        let top = min(1, max(0, y))
        let clampedRight = min(1, max(left, right))
        let clampedBottom = min(1, max(top, bottom))
        let clampedWidth = clampedRight - left
        let clampedHeight = clampedBottom - top
        guard clampedWidth > 0, clampedHeight > 0 else { return nil }
        return CGRect(x: left, y: top, width: clampedWidth, height: clampedHeight)
    }
    func fillAdminPassword(_ password: String, completion: @escaping (String?) -> Void) {
        guard !password.isEmpty else {
            Diagnostics.shared.record(.consoleAdminFill(.missing))
            completion("请输入设备管理员密码。")
            return
        }
        if isNativeTransport {
            guard nativeState == .waitingLogin || nativeFailed else {
                completion("当前原生会话已连接或正在连接。")
                return
            }
            startNative(password: password, completion: completion)
            return
        }
        guard !practice, deviceIdentity != nil, let expectedOrigin else {
            Diagnostics.shared.record(.consoleAdminFill(.unavailable))
            completion("当前控制台不是本地设备或设备中继页面，无法填入管理员密码。")
            return
        }
        guard let web = page else {
            Diagnostics.shared.record(.consoleAdminFill(.unavailable))
            completion("控制台已关闭。")
            return
        }
        if let error = AdminPasswordFill.validate(url: web.url, expectedOrigin: expectedOrigin,
            practice: practice, isLoading: loading || web.isLoading, active: web === page) {
            let outcome: ConsoleFillOutcome
            if loading || web.isLoading {
                outcome = .document
            } else if AdminPasswordFill.originString(web.url) != expectedOrigin {
                outcome = .origin
            } else {
                outcome = .unavailable
            }
            Diagnostics.shared.record(.consoleAdminFill(outcome))
            completion(error)
            return
        }
        guard let url = web.url, permits(url) else {
            Diagnostics.shared.record(.consoleAdminFill(.origin))
            completion("当前页面不是受信任的设备 HTTPS 来源，无法填入密码。")
            return
        }
        AdminPasswordFill.run(web: web, expectedOrigin: expectedOrigin, password: password,
                              completion: completion)
    }
    func send(_ command: Command) {
        if command.op == "down", command.button == 2, ready, !loading, isDesktopActive {
            mouseFeedback?(.rightClick)
        }
        if isNativeTransport {
            guard let session = nativeSession else { return }
            var outgoing = command
            if command.op == "relative", let layout = desktopPresentation {
                let delta = CGPoint(x: command.x, y: command.y).applying(layout.options.rotation.transform.inverted())
                outgoing = Command(op: "relative", x: delta.x, y: delta.y)
            }
            if (command.op == "point" || command.op == "preview"), isDesktopActive,
               let layout = desktopPresentation {
                guard let mapped = NativeGeometry.remotePoint(
                    forContainerNormalized: CGPoint(x: command.x, y: command.y),
                    layout: layout, containerSize: container.bounds.size) else { return }
                outgoing = Command(op: command.op, x: mapped.x, y: mapped.y,
                                   button: command.button, codes: command.codes)
            }
            session.send(outgoing)
            return
        }
        guard let web = page, let surface = surfaces[ObjectIdentifier(web)] else { return }
        var outgoing = command
        if (command.op == "point" || command.op == "preview"), isDesktopActive,
           let layout = desktopPresentation {
            let size = container.bounds.size
            let point = CGPoint(x: command.x * size.width, y: command.y * size.height)
            let mapped = layout.inverseNormalized(point)
            outgoing = Command(op: command.op,
                               x: min(1, max(0, mapped.x)), y: min(1, max(0, mapped.y)),
                               button: command.button, codes: command.codes)
        }
        web.callAsyncJavaScript("window.touchInput(key, cmd)", arguments: ["key": surface.id, "cmd": outgoing.json],
            in: surface.frame, in: .defaultClient) { [weak self, weak web] result in
                guard let self, let web, web === self.page, case .failure = result,
                      self.surfaces[ObjectIdentifier(web)]?.id == surface.id else { return }
                self.surfaces[ObjectIdentifier(web)] = nil
                self.flushGeometryLog()
                Diagnostics.shared.record(.streamLost)
                Diagnostics.shared.record(.consoleNavigationFailure(.callbackFailed))
                _ = self.refreshPresentation(notify: false)
                self.stateChanged()
                self.failed("控制画面已变化，请刷新后重试")
            }
    }
    private func permits(_ url: URL) -> Bool {
        if url.absoluteString == "about:blank" { return true }
        if practice { return url.isFileURL && url.lastPathComponent == "practice.html" }
        if let local {
            return url.scheme == "https" && url.host == local.host && (url.port ?? 443) == (local.port ?? 443)
                && url.user == nil && url.password == nil
        }
        return Cloud.allowed(url)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = action.request.url.map(permits) ?? false
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed && (action.targetFrame?.isMainFrame ?? true) {
            failed("此地址不在国内云允许列表内，已停止跳转。请使用官方账号密码登录。")
        }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !practice, pages.count < 4, navigationAction.targetFrame == nil,
              navigationAction.request.url.map(permits) ?? true else { return nil }
        return push(configuration)
    }
    func webViewDidClose(_ webView: WKWebView) {
        if webView === page && pages.count > 1 { pop() }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === page else { return }
        webHIDRouteStatus = nil
        Diagnostics.shared.record(.consoleNavigationStart(kind: consoleKind))
        send(Command(op: "hide"))
        if !isNativeTransport, !prefersFullWebPage { prepareWebCoverForNavigation() }
        loading = true
        _ = refreshPresentation(notify: false)
        stateChanged()
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let removed = surfaces.removeValue(forKey: ObjectIdentifier(webView))
        activeFrames.removeValue(forKey: ObjectIdentifier(webView))
        if removed != nil {
            flushGeometryLog()
            Diagnostics.shared.record(.streamLost)
        }
        if webView === page {
            _ = refreshPresentation(notify: false)
            updateWebCover()
            stateChanged()
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === page {
            loading = false
            _ = refreshPresentation(notify: false)
            updateWebCover()
            scanWebLoginIfNeeded()
            Diagnostics.shared.record(.consoleNavigationFinish(kind: consoleKind))
            stateChanged()
            scheduleViewport(for: webView)
        }
    }
    private func error(_ web: WKWebView, _ error: Error) {
        guard web === page, (error as NSError).code != NSURLErrorCancelled else { return }
        loading = false
        webCoverTimedOut = true
        _ = refreshPresentation(notify: false)
        updateWebCover()
        let failure: ConsoleFailure = local != nil ? .localConnection :
            (relay != nil ? .relayNetwork : .pageLoad)
        Diagnostics.shared.record(.consoleNavigationFailure(failure))
        stateChanged()
        if local != nil {
            failed("请确认在同一局域网且设备 HTTPS 证书受信任")
        } else if relay != nil {
            failed("无法打开设备中继页面，请检查网络后重试")
        } else {
            failed("无法打开页面，请检查网络后刷新")
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError e: Error) { error(webView,e) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError e: Error) { error(webView,e) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let removed = surfaces.removeValue(forKey: ObjectIdentifier(webView))
        if webView === page {
            if removed != nil {
                flushGeometryLog()
                Diagnostics.shared.record(.streamLost)
            }
            Diagnostics.shared.record(.consoleContentTerminated)
            loading = false
            webCoverTimedOut = true
            _ = refreshPresentation(notify: false)
            updateWebCover()
            stateChanged()
            failed("页面已停止运行，请刷新")
        }
    }
}
