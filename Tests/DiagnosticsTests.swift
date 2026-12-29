import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class DiagnosticsTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GLKVMTouch-DiagTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeDefaults() -> UserDefaults {
        let name = "GLKVMTouch-DiagTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func loadText(_ diagnostics: Diagnostics) async -> String {
        await withCheckedContinuation { continuation in
            diagnostics.loadText { continuation.resume(returning: $0) }
        }
    }

    private func flush(_ diagnostics: Diagnostics) async {
        await withCheckedContinuation { continuation in
            diagnostics.flush { continuation.resume() }
        }
    }

    private func clear(_ diagnostics: Diagnostics) async {
        await withCheckedContinuation { continuation in
            diagnostics.clear { continuation.resume() }
        }
    }

    private func export(_ diagnostics: Diagnostics) async -> URL? {
        await withCheckedContinuation { continuation in
            diagnostics.exportFile { continuation.resume(returning: $0) }
        }
    }

    private func environment() -> DiagnosticEnvironment {
        DiagnosticEnvironment(version: "0.2.6", build: "42", system: "16.0")
    }

    private func find<T: UIView>(_ type: T.Type, id: String, in view: UIView) -> T? {
        if let match = view as? T, match.accessibilityIdentifier == id { return match }
        for child in view.subviews {
            if let found = find(type, id: id, in: child) { return found }
        }
        return nil
    }

    private func permissions(_ url: URL) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.posixPermissions] as? NSNumber)?.intValue
    }

    func testLogsAreBoundedRotatedAndIncludeEnvironment() async throws {
        let directory = try makeDirectory()
        let diagnostics = Diagnostics(directory: directory, defaults: makeDefaults(),
                                      maxBytes: 700, maxFiles: 3, environment: environment())
        diagnostics.record(.launch)
        await flush(diagnostics)
        let launchText = await loadText(diagnostics)
        XCTAssertTrue(launchText.contains("版本 0.2.6（构建 42），系统 iOS 16.0"))
        XCTAssertEqual(permissions(directory) ?? -1, 0o700)
        let initialLog = directory.appendingPathComponent("diagnostics.log")
        XCTAssertEqual(permissions(initialLog) ?? -1, 0o600)

        for index in 0..<120 {
            diagnostics.record(.viewSize(width: 1000 + index, height: 2000 + index))
        }
        await flush(diagnostics)
        let text = await loadText(diagnostics)
        XCTAssertTrue(text.contains("控制台视口尺寸 1119×2119"))
        XCTAssertFalse(text.contains("控制台视口尺寸 1000×2000"))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.lastPathComponent.hasPrefix("diagnostics") }
        XCTAssertLessThanOrEqual(files.count, 3)
        XCTAssertGreaterThanOrEqual(files.count, 2)
        let total = files.reduce(0) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return partial + size
        }
        XCTAssertLessThanOrEqual(total, 3 * 700 + 500)
        let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertTrue(excluded == true)
        let exportedURL = await export(diagnostics)
        let exportURL = try XCTUnwrap(exportedURL)
        let exported = try String(contentsOf: exportURL, encoding: .utf8)
        XCTAssertTrue(exported.contains("版本 0.2.6（构建 42），系统 iOS 16.0"))
        XCTAssertTrue(exported.contains("控制台视口尺寸 1119×2119"))
        diagnostics.discardExport(exportURL)
        await flush(diagnostics)
    }

    func testLogsContainNoSensitiveDataAndSanitizeEnvironment() async throws {
        let directory = try makeDirectory()
        let env = DiagnosticEnvironment(version: "0.2.6\n@host", build: "42/..", system: "16.0:8443")
        let diagnostics = Diagnostics(directory: directory, defaults: makeDefaults(),
                                      maxBytes: 4096, maxFiles: 2, environment: env)
        diagnostics.record(.launch)
        diagnostics.record(.cloudLoginError(.rejected))
        diagnostics.record(.keychainCredentialSave(kind: .cloudPassword, success: false))
        diagnostics.record(.consoleNavigationFailure(.relayNetwork))
        diagnostics.record(.consoleAdminFill(.origin))
        diagnostics.record(.nativeRelayBootstrap(statusCode: 302, category: .redirectBlocked))
        diagnostics.record(.nativeRelayPreflight(statusCode: 200, probe: .initState, route: .prefixed,
                                                 routeCookie: true, cloudSession: true, category: .success))
        diagnostics.record(.nativeRelayRefresh(success: false))
        diagnostics.record(.cloudAccessRefresh(success: true))
        diagnostics.record(.nativeDeviceAuth(statusCode: 200, category: .htmlRelay))
        diagnostics.record(.webHIDRoute(.connected))
        diagnostics.record(.nativeSessionPause(resumeArmed: true))
        diagnostics.record(.nativeSessionResume(success: true))
        diagnostics.record(.nativeVideoFrame(stage: .firstReceived))
        diagnostics.record(.nativeVideoFrame(stage: .firstEnqueued))
        diagnostics.record(.nativeVideoFrame(stage: .displayFailed))
        diagnostics.record(.webLoadingCover(.timeout))
        diagnostics.record(.trackpadScroll(ticks: 4, durationMs: 120))
        diagnostics.record(.trackpadGesture(kind: .relativeSwipe, steps: 6, durationMs: 95))
        diagnostics.record(.streamReady(width: 1920, height: 1080))
        await flush(diagnostics)
        let text = await loadText(diagnostics)
        XCTAssertTrue(text.contains("国内云登录失败：请求被拒绝"))
        XCTAssertTrue(text.contains("来源校验拒绝"))
        XCTAssertTrue(text.contains("设备中继引导：HTTP 302，跨源或降级重定向被阻止"))
        XCTAssertTrue(text.contains("设备中继预检：初始化探测 / 前缀路由，HTTP 200，路由Cookie 有，云会话Cookie 有，成功"))
        XCTAssertTrue(text.contains("刷新设备中继票据：失败"))
        XCTAssertTrue(text.contains("刷新国内云设备中继访问：成功"))
        XCTAssertTrue(text.contains("设备登录认证：HTTP 200，中继返回网页而非设备接口"))
        XCTAssertTrue(text.contains("网页同源输入通道：已连接"))
        XCTAssertTrue(text.contains("原生会话暂停：已释放媒体与输入，可在解锁后恢复"))
        XCTAssertTrue(text.contains("原生会话恢复：已开始重建媒体与输入"))
        XCTAssertTrue(text.contains("原生视频帧：首次收到"))
        XCTAssertTrue(text.contains("原生视频帧：首次成功入队显示"))
        XCTAssertTrue(text.contains("原生视频帧：显示层失败"))
        XCTAssertTrue(text.contains("网页加载遮罩：等待超时并显示网页"))
        XCTAssertTrue(text.contains("触控板滚动结束，共 4 个刻度，持续 120 毫秒"))
        XCTAssertTrue(text.contains("触控板手势摘要：全屏相对滑动，移动 6 步，持续 95 毫秒"))
        XCTAssertTrue(text.contains("检测到可控画面，源尺寸 1920×1080"))
        for forbidden in ["https://", "http://", "@", "demo@example.test", "synthetic-password",
                          "192.0.2.10", "AA:BB", "Bearer", "token", "secret", "16.0/../x", "\nsecret"] {
            XCTAssertFalse(text.contains(forbidden), "unexpected sensitive token: \(forbidden)")
        }
        XCTAssertFalse(Diagnostics.sanitize("1.2\n@host").contains("\n"))
        XCTAssertFalse(Diagnostics.sanitize("1.2\n@host").contains("@"))
    }

    func testClearAndExportWithTemporaryCleanup() async throws {
        let directory = try makeDirectory()
        let diagnostics = Diagnostics(directory: directory, defaults: makeDefaults(),
                                      maxBytes: 4096, maxFiles: 2, environment: environment())
        diagnostics.record(.sceneActive)
        diagnostics.record(.trackpadVisibility(true))
        await flush(diagnostics)
        let exportedURL = await export(diagnostics)
        let url = try XCTUnwrap(exportedURL)
        let exported = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(exported.contains("应用进入活动状态"))
        XCTAssertTrue(exported.contains("触控板显示"))
        let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertTrue(excluded == true)
        diagnostics.discardExport(url)
        await flush(diagnostics)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let logFile = directory.appendingPathComponent("diagnostics.log")
        diagnostics.discardExport(logFile)
        await flush(diagnostics)
        XCTAssertTrue(FileManager.default.fileExists(atPath: logFile.path))
        let pendingExportURL = await export(diagnostics)
        let pendingURL = try XCTUnwrap(pendingExportURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingURL.path))
        await clear(diagnostics)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pendingURL.path))
        let cleared = await loadText(diagnostics)
        XCTAssertEqual(cleared, "")
    }

    func testDiagnosticsControllerLabelsRefreshAndToggle() async throws {
        let directory = try makeDirectory()
        let diagnostics = Diagnostics(directory: directory, defaults: makeDefaults(),
                                      maxBytes: 4096, maxFiles: 2, environment: environment())
        let controller = DiagnosticsController(diagnostics: diagnostics)
        controller.loadViewIfNeeded()
        let enabled = try XCTUnwrap(find(UISwitch.self, id: "diagnosticsEnabled", in: controller.view))
        let text = try XCTUnwrap(find(UITextView.self, id: "diagnosticsText", in: controller.view))
        let refresh = try XCTUnwrap(find(UIButton.self, id: "diagnosticsRefresh", in: controller.view))
        let exportButton = try XCTUnwrap(find(UIButton.self, id: "diagnosticsExport", in: controller.view))
        let clearButton = try XCTUnwrap(find(UIButton.self, id: "diagnosticsClear", in: controller.view))
        let status = try XCTUnwrap(find(UILabel.self, id: "diagnosticsStatus", in: controller.view))
        XCTAssertNotNil(status)
        XCTAssertEqual(enabled.accessibilityLabel, "记录运行日志")
        XCTAssertEqual(text.accessibilityLabel, "运行日志内容")
        XCTAssertEqual(refresh.title(for: .normal), "刷新")
        XCTAssertEqual(exportButton.title(for: .normal), "导出日志")
        XCTAssertEqual(clearButton.title(for: .normal), "清空日志")
        XCTAssertTrue(enabled.isOn)
        XCTAssertEqual(controller.overrideUserInterfaceStyle, .unspecified)
        enabled.isOn = false
        enabled.sendActions(for: .valueChanged)
        await flush(diagnostics)
        XCTAssertFalse(diagnostics.isEnabled)
    }

    func testDisableSuppressesWritesAndPersistsAcrossInstances() async throws {
        let directory = try makeDirectory()
        let defaults = makeDefaults()
        let first = Diagnostics(directory: directory, defaults: defaults,
                                maxBytes: 4096, maxFiles: 2, environment: environment())
        first.record(.launch)
        await flush(first)
        let initial = await loadText(first)
        XCTAssertTrue(initial.contains("应用启动"))

        first.setEnabled(false)
        await flush(first)
        let baseline = await loadText(first)
        XCTAssertTrue(baseline.contains("运行日志记录已关闭"))
        first.record(.streamReady(width: 1280, height: 720))
        await flush(first)
        let suppressed = await loadText(first)
        XCTAssertEqual(suppressed, baseline)

        let second = Diagnostics(directory: directory, defaults: defaults,
                                 maxBytes: 4096, maxFiles: 2, environment: environment())
        XCTAssertFalse(second.isEnabled)
        second.record(.streamLost)
        await flush(second)
        let persisted = await loadText(second)
        XCTAssertEqual(persisted, baseline)

        second.setEnabled(true)
        await flush(second)
        second.record(.viewSize(width: 640, height: 480))
        await flush(second)
        let resumed = await loadText(second)
        XCTAssertTrue(resumed.contains("运行日志记录已开启"))
        XCTAssertTrue(resumed.contains("控制台视口尺寸 640×480"))
        XCTAssertTrue(resumed.contains("应用启动"))
    }
}
