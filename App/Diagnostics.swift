import Foundation
import UIKit

enum DiagnosticLevel {
    case info, warning, error
    var label: String {
        switch self {
        case .info: return "信息"
        case .warning: return "警告"
        case .error: return "错误"
        }
    }
}

enum DiagnosticCategory {
    case lifecycle, cloud, keychain, console, stream, view, input, settings
    var label: String {
        switch self {
        case .lifecycle: return "生命周期"
        case .cloud: return "国内云"
        case .keychain: return "钥匙串"
        case .console: return "控制台"
        case .stream: return "画面"
        case .view: return "视图"
        case .input: return "输入"
        case .settings: return "设置"
        }
    }
}

enum DiagnosticFailure: String {
    case offline, network, server, cancelled, sessionExpired, captcha, rejected
    case invalidRequest, invalidResponse, invalidRelay, crypto, unknown
    var label: String {
        switch self {
        case .offline: return "网络不可用"
        case .network: return "网络连接失败"
        case .server: return "服务端不可用"
        case .cancelled: return "请求已取消"
        case .sessionExpired: return "会话已过期"
        case .captcha: return "需要图形验证码"
        case .rejected: return "请求被拒绝"
        case .invalidRequest: return "请求参数无效"
        case .invalidResponse: return "响应无法识别"
        case .invalidRelay: return "中继地址不受信任"
        case .crypto: return "加密组件不可用"
        case .unknown: return "未知错误"
        }
    }
}

enum ConsoleKind: String {
    case cloudPortal, localConnection, deviceRelay, practice, test
    var label: String {
        switch self {
        case .cloudPortal: return "国内云网页版"
        case .localConnection: return "本地连接"
        case .deviceRelay: return "设备中继"
        case .practice: return "离线练习"
        case .test: return "测试模式"
        }
    }
}

enum ConsoleFailure: String {
    case localConnection, relayNetwork, pageLoad, invalidRelay, callbackFailed, contentProcess
    var label: String {
        switch self {
        case .localConnection: return "本地页面加载失败"
        case .relayNetwork: return "中继页面加载失败"
        case .pageLoad: return "页面加载失败"
        case .invalidRelay: return "中继地址被拒绝"
        case .callbackFailed: return "控制画面回调失败"
        case .contentProcess: return "网页进程终止"
        }
    }
}

enum ConsoleTransport: String {
    case webKit, directH264, nativeWebRTC
    var label: String {
        switch self {
        case .webKit: return "网页版 WebKit"
        case .directH264: return "原生 Direct H.264"
        case .nativeWebRTC: return "原生 WebRTC"
        }
    }
}

enum WebLoadingCoverState: String {
    case shown, hiddenDesktop, loginVisible, timeout, fullPage, waiting
    var label: String {
        switch self {
        case .shown: return "显示黑色加载遮罩"
        case .hiddenDesktop: return "桌面已就绪并显示"
        case .loginVisible: return "检测到登录或错误界面并显示网页"
        case .timeout: return "等待超时并显示网页"
        case .fullPage: return "完整网页模式不遮罩"
        case .waiting: return "等待桌面或登录界面"
        }
    }
}

enum WebHIDRouteStatus: String {
    case connecting, connected, timeout, closed, error, unavailable
    var label: String {
        switch self {
        case .connecting: return "正在连接"
        case .connected: return "已连接"
        case .timeout: return "握手超时，按键改用页面回退"
        case .closed: return "已关闭，按键改用页面回退"
        case .error: return "连接失败，按键改用页面回退"
        case .unavailable: return "不可用（缺少 WebSocket 或来源受限），按键改用页面回退"
        }
    }
}

enum NativeRelayProbe: String {
    case initState, authCheck
    var label: String {
        switch self {
        case .initState: return "初始化探测"
        case .authCheck: return "认证检查"
        }
    }
}

enum NativeRelayRoute: String {
    case prefixed, root
    var label: String {
        switch self {
        case .prefixed: return "前缀路由"
        case .root: return "根路由"
        }
    }
}

enum NativeRelayPreflightCategory: String {
    case success, routeMissing, gateway, network, cancelled
    var label: String {
        switch self {
        case .success: return "成功"
        case .routeMissing: return "路由不存在"
        case .gateway: return "网关或响应无效"
        case .network: return "网络不可用"
        case .cancelled: return "已取消"
        }
    }
}

enum TrackpadGestureKind: String {
    case relativeSwipe, controllerDrag, longPressDrag, pinch, pan
    var label: String {
        switch self {
        case .relativeSwipe: return "全屏相对滑动"
        case .controllerDrag: return "拖动圆点移动"
        case .longPressDrag: return "长按拖动"
        case .pinch: return "双指捏合"
        case .pan: return "三指平移"
        }
    }
}

enum NativeInputTransport: String {
    case dataChannel, webSocket, unavailable
    var label: String {
        switch self {
        case .dataChannel: return "数据通道"
        case .webSocket: return "事件通道回退"
        case .unavailable: return "不可用"
        }
    }
}

enum NativeSessionFailure: String {
    case origin, loginRejected, rateLimited, relay, twoFactor, loginNetwork, signaling, timeout, peer, signalLost,
         directUnsupported, directDecoder, directConnection, invalidResponse, cancelled, videoDisplay
    var label: String {
        switch self {
        case .origin: return "地址来源被拒绝"
        case .loginRejected: return "设备登录被拒绝"
        case .rateLimited: return "设备登录请求过于频繁"
        case .relay: return "设备中继入口或网关不可用"
        case .twoFactor: return "需要额外验证"
        case .loginNetwork: return "登录网络失败"
        case .signaling: return "信令失败"
        case .timeout: return "连接或首帧超时"
        case .peer: return "媒体连接失败"
        case .signalLost: return "连接中断"
        case .directUnsupported: return "Direct H.264 格式不支持"
        case .directDecoder: return "Direct H.264 解码失败"
        case .directConnection: return "Direct H.264 连接失败"
        case .invalidResponse: return "响应无法识别"
        case .cancelled: return "连接已取消"
        case .videoDisplay: return "视频显示层失败"
        }
    }
}

enum NativeVideoFrameStage: String {
    case firstReceived, firstEnqueued, displayFailed
    var label: String {
        switch self {
        case .firstReceived: return "首次收到"
        case .firstEnqueued: return "首次成功入队显示"
        case .displayFailed: return "显示层失败"
        }
    }
}

enum DesktopExitReason: String {
    case streamLost, navigation, fullWebPage, close
    var label: String {
        switch self {
        case .streamLost: return "画面丢失"
        case .navigation: return "页面导航"
        case .fullWebPage: return "切换完整网页"
        case .close: return "关闭控制台"
        }
    }
}

enum CredentialKind: String {
    case cloudPassword, devicePassword
    var label: String {
        switch self {
        case .cloudPassword: return "国内云密码"
        case .devicePassword: return "设备管理员密码"
        }
    }
}

enum ConsoleFillOutcome: String {
    case success, origin, document, missing, ambiguous, form, unavailable, failed
    var label: String {
        switch self {
        case .success: return "成功填入登录页"
        case .origin: return "来源校验拒绝"
        case .document: return "页面不可见或未就绪"
        case .missing: return "未找到可用密码框"
        case .ambiguous: return "密码框不唯一"
        case .form: return "表单来源或结构被拒绝"
        case .unavailable: return "当前页面不支持填入"
        case .failed: return "填入执行失败"
        }
    }
}

enum PointerResetKind: String {
    case desktopLive, webpageNormal, webpageDisconnected
    var label: String {
        switch self {
        case .desktopLive: return "实时桌面"
        case .webpageNormal: return "普通网页"
        case .webpageDisconnected: return "未连接页面"
        }
    }
}

enum InputButtonKind: String {
    case left, right
    var label: String {
        switch self {
        case .left: return "左键"
        case .right: return "右键"
        }
    }
}

enum DiagnosticEvent {
    case launch
    case sceneActive
    case sceneInactive
    case memoryWarning
    case viewport(width: Int, height: Int, landscape: Bool)
    case settingsOpened
    case logsOpened
    case loggingToggled(Bool)
    case logsCleared
    case logsExported(Bool)
    case clearLocalData(Bool)
    case cloudRestore(success: Bool)
    case cloudLoginStart
    case cloudLoginMFA
    case cloudLoginSuccess
    case cloudLoginError(DiagnosticFailure)
    case cloudOTPStart
    case cloudOTPSuccess
    case cloudOTPError(DiagnosticFailure)
    case cloudDevicesStart
    case cloudDevicesResult(count: Int)
    case cloudDevicesError(DiagnosticFailure)
    case cloudAccessStart
    case cloudAccessResult
    case cloudAccessError(DiagnosticFailure)
    case cloudAccessRefresh(success: Bool)
    case cloudSessionExpired
    case cloudLogout
    case cloudRememberOptIn(Bool)
    case keychainSessionLoad(success: Bool)
    case keychainSessionSave(success: Bool)
    case keychainSessionClear(success: Bool)
    case keychainCredentialLoad(kind: CredentialKind, success: Bool)
    case keychainCredentialSave(kind: CredentialKind, success: Bool)
    case keychainCredentialClear(kind: CredentialKind, success: Bool)
    case keychainClearAll(success: Bool)
    case consoleOpen(kind: ConsoleKind)
    case consoleTransport(ConsoleTransport)
    case nativeSessionStart
    case nativeSessionReady
    case nativeSessionFailure(NativeSessionFailure)
    case nativeSessionInput(NativeInputTransport)
    case nativeSessionPause(resumeArmed: Bool)
    case nativeSessionResume(success: Bool)
    case nativeVideoFrame(stage: NativeVideoFrameStage)
    case consoleNavigationStart(kind: ConsoleKind)
    case consoleNavigationFinish(kind: ConsoleKind)
    case consoleNavigationFailure(ConsoleFailure)
    case consoleContentTerminated
    case consoleClosed
    case consoleMenuOpened
    case consoleAdminPasswordSheet
    case consoleAdminFill(ConsoleFillOutcome)
    case nativeRelayBootstrap(statusCode: Int, category: NativeBootstrapCategory)
    case nativeRelayPreflight(statusCode: Int, probe: NativeRelayProbe, route: NativeRelayRoute,
                              routeCookie: Bool, cloudSession: Bool, category: NativeRelayPreflightCategory)
    case nativeRelayRefresh(success: Bool)
    case nativeDeviceAuth(statusCode: Int, category: NativeDeviceAuthCategory)
    case webHIDRoute(WebHIDRouteStatus)
    case webLoadingCover(WebLoadingCoverState)
    case desktopEnter
    case desktopExit(DesktopExitReason)
    case desktopFullWebPage(Bool)
    case desktopZoomStart
    case desktopZoomEnd(zoomPercent: Int, panX: Int, panY: Int)
    case desktopPanEnd(zoomPercent: Int, panX: Int, panY: Int)
    case desktopRefit(width: Int, height: Int, zoomPercent: Int, skipped: Int)
    case pointerReset(kind: PointerResetKind, zoomPercent: Int, panX: Int, panY: Int)
    case streamReady(width: Int, height: Int)
    case streamRecovered(width: Int, height: Int)
    case streamLost
    case geometrySummary(xPermille: Int, yPermille: Int, widthPermille: Int, heightPermille: Int, skipped: Int)
    case viewSize(width: Int, height: Int)
    case trimChanged(Bool)
    case trackpadVisibility(Bool)
    case trackpadButton(kind: InputButtonKind, down: Bool)
    case trackpadScroll(ticks: Int, durationMs: Int)
    case trackpadGesture(kind: TrackpadGestureKind, steps: Int, durationMs: Int)
    case hardwareMode(Bool)
    case keyboardOpened
    case keyboardClosed(keys: Int)
    case externalInputSummary(events: Int)
    case localConnectionValid(Bool)
}

extension DiagnosticEvent {
    var category: DiagnosticCategory {
        switch self {
        case .launch, .sceneActive, .sceneInactive, .memoryWarning:
            return .lifecycle
        case .viewport, .desktopEnter, .desktopExit, .desktopFullWebPage, .desktopZoomStart,
             .desktopZoomEnd, .desktopPanEnd, .desktopRefit, .pointerReset, .viewSize,
             .trimChanged, .streamReady, .streamRecovered, .streamLost, .geometrySummary:
            return .view
        case .settingsOpened, .logsOpened, .loggingToggled, .logsCleared, .logsExported, .clearLocalData:
            return .settings
        case .cloudRestore, .cloudLoginStart, .cloudLoginMFA, .cloudLoginSuccess, .cloudLoginError,
             .cloudOTPStart, .cloudOTPSuccess, .cloudOTPError, .cloudDevicesStart, .cloudDevicesResult,
             .cloudDevicesError, .cloudAccessStart, .cloudAccessResult, .cloudAccessError,
             .cloudAccessRefresh, .cloudSessionExpired, .cloudLogout, .cloudRememberOptIn,
             .localConnectionValid:
            return .cloud
        case .keychainSessionLoad, .keychainSessionSave, .keychainSessionClear,
             .keychainCredentialLoad, .keychainCredentialSave, .keychainCredentialClear, .keychainClearAll:
            return .keychain
        case .consoleOpen, .consoleTransport, .nativeSessionStart, .nativeSessionReady,
             .nativeSessionFailure, .nativeSessionInput, .nativeSessionPause,
             .nativeSessionResume, .nativeVideoFrame, .consoleNavigationStart,
             .consoleNavigationFinish, .consoleNavigationFailure, .consoleContentTerminated,
             .consoleClosed, .consoleMenuOpened, .consoleAdminPasswordSheet, .consoleAdminFill,
             .nativeRelayBootstrap, .nativeRelayPreflight, .nativeRelayRefresh,
             .nativeDeviceAuth, .webHIDRoute, .webLoadingCover:
            return .console
        case .trackpadVisibility, .trackpadButton, .trackpadScroll, .trackpadGesture,
             .hardwareMode, .keyboardOpened, .keyboardClosed, .externalInputSummary:
            return .input
        }
    }

    var level: DiagnosticLevel {
        switch self {
        case .nativeRelayBootstrap(_, let category):
            switch category {
            case .redirectBlocked, .redirectLimit, .httpFailure, .network, .cancelled:
                return .error
            default:
                return .info
            }
        case .nativeDeviceAuth(_, let category):
            switch category {
            case .success:
                return .info
            case .twoFactor, .cancelled:
                return .warning
            default:
                return .error
            }
        case .webHIDRoute(.error), .webHIDRoute(.timeout):
            return .error
        case .webHIDRoute(.closed), .webHIDRoute(.unavailable), .webLoadingCover(.timeout),
             .nativeRelayRefresh(false), .cloudAccessRefresh(false), .nativeSessionResume(false),
             .nativeVideoFrame(stage: .displayFailed):
            return .warning
        case .nativeVideoFrame(stage: .firstReceived), .nativeVideoFrame(stage: .firstEnqueued):
            return .info
        case .nativeRelayPreflight(_, _, _, _, _, let category):
            switch category {
            case .gateway, .network: return .error
            case .routeMissing, .cancelled: return .warning
            case .success: return .info
            }
        case .cloudLoginError, .cloudOTPError, .cloudDevicesError, .cloudAccessError,
             .keychainSessionLoad(false), .keychainSessionSave(false), .keychainSessionClear(false),
             .keychainCredentialLoad(_, false), .keychainCredentialSave(_, false),
             .keychainCredentialClear(_, false), .keychainClearAll(false),
             .consoleNavigationFailure, .consoleContentTerminated, .consoleAdminFill(.failed),
             .nativeSessionFailure, .desktopExit(.streamLost), .streamLost,
             .logsExported(false), .clearLocalData(false):
            return .error
        case .cloudSessionExpired, .desktopExit, .streamRecovered, .localConnectionValid(false),
             .consoleAdminFill(.origin), .consoleAdminFill(.document), .consoleAdminFill(.missing),
             .consoleAdminFill(.ambiguous), .consoleAdminFill(.form), .consoleAdminFill(.unavailable):
            return .warning
        default:
            return .info
        }
    }

    func message(environment: DiagnosticEnvironment) -> String {
        switch self {
        case .launch:
            return "应用启动，版本 \(environment.version)（构建 \(environment.build)），系统 iOS \(environment.system)"
        case .sceneActive: return "应用进入活动状态"
        case .sceneInactive: return "应用离开活动状态"
        case .memoryWarning: return "收到内存警告"
        case let .viewport(width, height, landscape):
            return "主视口尺寸 \(width)×\(height)，\(landscape ? "横屏" : "竖屏")"
        case .settingsOpened: return "打开设置面板"
        case .logsOpened: return "打开运行日志"
        case let .loggingToggled(enabled): return "运行日志记录已\(enabled ? "开启" : "关闭")"
        case .logsCleared: return "已清空运行日志"
        case let .logsExported(success): return "导出运行日志\(success ? "成功" : "失败")"
        case let .clearLocalData(success): return "清除本机登录与凭据\(success ? "成功" : "部分失败")"
        case let .cloudRestore(success): return success ? "恢复国内云会话成功" : "未发现已保存的国内云会话"
        case .cloudLoginStart: return "开始国内云密码登录"
        case .cloudLoginMFA: return "国内云登录需要两步验证"
        case .cloudLoginSuccess: return "国内云登录成功"
        case let .cloudLoginError(kind): return "国内云登录失败：\(kind.label)"
        case .cloudOTPStart: return "开始两步验证码校验"
        case .cloudOTPSuccess: return "两步验证成功"
        case let .cloudOTPError(kind): return "两步验证失败：\(kind.label)"
        case .cloudDevicesStart: return "开始加载国内云设备列表"
        case let .cloudDevicesResult(count): return "设备列表加载完成，设备数 \(count)"
        case let .cloudDevicesError(kind): return "设备列表加载失败：\(kind.label)"
        case .cloudAccessStart: return "开始请求设备中继地址"
        case .cloudAccessResult: return "设备中继地址获取成功"
        case let .cloudAccessError(kind): return "设备中继地址获取失败：\(kind.label)"
        case let .cloudAccessRefresh(success):
            return "刷新国内云设备中继访问：\(success ? "成功" : "失败")"
        case .cloudSessionExpired: return "国内云会话已过期"
        case .cloudLogout: return "已退出国内云登录"
        case let .cloudRememberOptIn(enabled): return "记住云密码选项：\(enabled ? "开启" : "关闭")"
        case let .keychainSessionLoad(success): return "读取会话钥匙串\(success ? "成功" : "失败")"
        case let .keychainSessionSave(success): return "保存会话钥匙串\(success ? "成功" : "失败")"
        case let .keychainSessionClear(success): return "清除会话钥匙串\(success ? "成功" : "失败")"
        case let .keychainCredentialLoad(kind, success): return "读取\(kind.label)钥匙串\(success ? "成功" : "失败")"
        case let .keychainCredentialSave(kind, success): return "保存\(kind.label)钥匙串\(success ? "成功" : "失败")"
        case let .keychainCredentialClear(kind, success): return "清除\(kind.label)钥匙串\(success ? "成功" : "失败")"
        case let .keychainClearAll(success): return "清除全部已保存密码钥匙串\(success ? "成功" : "失败")"
        case let .consoleOpen(kind): return "打开控制台：\(kind.label)"
        case let .consoleTransport(transport): return "控制台传输方式：\(transport.label)"
        case .nativeSessionStart: return "开始原生设备登录与会话"
        case .nativeSessionReady: return "原生视频首帧就绪"
        case let .nativeSessionFailure(failure): return "原生视频失败：\(failure.label)"
        case let .nativeSessionInput(transport): return "原生输入通道：\(transport.label)"
        case let .nativeSessionPause(resumeArmed):
            return "原生会话暂停：已释放媒体与输入，\(resumeArmed ? "可在解锁后恢复" : "不可自动恢复")"
        case let .nativeSessionResume(success):
            return "原生会话恢复：\(success ? "已开始重建媒体与输入" : "失败")"
        case let .nativeVideoFrame(stage):
            return "原生视频帧：\(stage.label)"
        case let .consoleNavigationStart(kind): return "开始加载\(kind.label)页面"
        case let .consoleNavigationFinish(kind): return "\(kind.label)页面加载完成"
        case let .consoleNavigationFailure(kind): return "控制台异常：\(kind.label)"
        case .consoleContentTerminated: return "网页内容进程终止"
        case .consoleClosed: return "关闭控制台"
        case .consoleMenuOpened: return "打开控制台菜单"
        case .consoleAdminPasswordSheet: return "打开设备管理员密码面板"
        case let .consoleAdminFill(outcome): return "管理员密码填入：\(outcome.label)"
        case let .nativeRelayBootstrap(statusCode, category):
            return "设备中继引导：HTTP \(statusCode)，\(category.label)"
        case let .nativeRelayPreflight(statusCode, probe, route, routeCookie, cloudSession, category):
            return "设备中继预检：\(probe.label) / \(route.label)，HTTP \(statusCode)，" +
                "路由Cookie \(routeCookie ? "有" : "无")，云会话Cookie \(cloudSession ? "有" : "无")，" +
                category.label
        case let .nativeRelayRefresh(success):
            return "刷新设备中继票据：\(success ? "成功" : "失败")"
        case let .nativeDeviceAuth(statusCode, category):
            return "设备登录认证：HTTP \(statusCode)，\(category.label)"
        case let .webHIDRoute(status): return "网页同源输入通道：\(status.label)"
        case let .webLoadingCover(state): return "网页加载遮罩：\(state.label)"
        case .desktopEnter: return "进入实时桌面模式"
        case let .desktopExit(reason): return "退出实时桌面模式：\(reason.label)"
        case let .desktopFullWebPage(full): return "切换显示方式：\(full ? "完整网页" : "仅远程桌面")"
        case .desktopZoomStart: return "开始缩放/平移实时桌面"
        case let .desktopZoomEnd(zoomPercent, panX, panY):
            return "实时桌面手势结束，缩放 \(zoomPercent)%，偏移 \(panX),\(panY)"
        case let .desktopPanEnd(zoomPercent, panX, panY):
            return "实时桌面平移结束，缩放 \(zoomPercent)%，偏移 \(panX),\(panY)"
        case let .desktopRefit(width, height, zoomPercent, skipped):
            return "实时桌面重新适配，视口 \(width)×\(height)，缩放 \(zoomPercent)%，合并省略 \(skipped) 次适配"
        case let .pointerReset(kind, zoomPercent, panX, panY):
            return "复位视图（\(kind.label)），缩放 \(zoomPercent)%，偏移 \(panX),\(panY)"
        case let .streamReady(width, height):
            return "检测到可控画面，源尺寸 \(width)×\(height)"
        case let .streamRecovered(width, height):
            return "画面恢复，源尺寸 \(width)×\(height)"
        case .streamLost: return "画面丢失"
        case let .geometrySummary(x, y, w, h, skipped):
            return "画面几何（千分比）位置 \(x),\(y)，尺寸 \(w)×\(h)，合并省略 \(skipped) 次变化"
        case let .viewSize(width, height):
            return "控制台视口尺寸 \(width)×\(height)"
        case let .trimChanged(applied):
            return "画面框选\(applied ? "已应用" : "已清除")"
        case let .trackpadVisibility(visible):
            return "触控板\(visible ? "显示" : "隐藏")"
        case let .trackpadButton(kind, down):
            return "触控板\(kind.label)\(down ? "按下" : "松开")"
        case let .trackpadScroll(ticks, durationMs):
            return "触控板滚动结束，共 \(ticks) 个刻度，持续 \(durationMs) 毫秒"
        case let .trackpadGesture(kind, steps, durationMs):
            return "触控板手势摘要：\(kind.label)，移动 \(steps) 步，持续 \(durationMs) 毫秒"
        case let .hardwareMode(enabled):
            return "外接键鼠模式\(enabled ? "开启" : "关闭")"
        case .keyboardOpened: return "打开远程键盘面板"
        case let .keyboardClosed(keys): return "远程键盘面板关闭，共发送 \(keys) 次按键组合"
        case let .externalInputSummary(events):
            return "外接输入会话结束，共处理 \(events) 个事件"
        case let .localConnectionValid(valid):
            return "本地设备地址校验\(valid ? "通过" : "失败")"
        }
    }
}

struct DiagnosticEnvironment {
    let version: String
    let build: String
    let system: String

    init(version: String? = nil, build: String? = nil, system: String? = nil) {
        let info = Bundle.main.infoDictionary
        self.version = Diagnostics.sanitize(version ?? info?["CFBundleShortVersionString"] as? String)
        self.build = Diagnostics.sanitize(build ?? info?["CFBundleVersion"] as? String)
        self.system = Diagnostics.sanitize(system ?? UIDevice.current.systemVersion)
    }
}

final class Diagnostics {
    static let shared = Diagnostics()
    let directoryURL: URL
    private let defaults: UserDefaults
    private let enabledKey: String
    private let maxBytes: Int
    private let maxFiles: Int
    private let environment: DiagnosticEnvironment
    private let ioQueue = DispatchQueue(label: "io.github.luojuly.GLKVMTouch.diagnostics", qos: .utility)
    private let formatter: DateFormatter
    private let exportDirectory: URL
    private var directoryPrepared = false

    init(directory: URL? = nil, defaults: UserDefaults = .standard,
         maxBytes: Int = 256 * 1024, maxFiles: Int = 3,
         environment: DiagnosticEnvironment = DiagnosticEnvironment(),
         enabledKey: String = "diagnosticsEnabled") {
        self.directoryURL = directory ?? Self.defaultDirectory()
        self.defaults = defaults
        self.enabledKey = enabledKey
        self.maxBytes = max(256, maxBytes)
        self.maxFiles = max(1, maxFiles)
        self.environment = environment
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.formatter = formatter
        self.exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GLKVMTouch-Log-Export", isDirectory: true)
    }

    var isEnabled: Bool {
        if defaults.object(forKey: enabledKey) == nil { return true }
        return defaults.bool(forKey: enabledKey)
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if !enabled { record(.loggingToggled(false)) }
        defaults.set(enabled, forKey: enabledKey)
        if enabled { record(.loggingToggled(true)) }
    }

    func record(_ event: DiagnosticEvent) {
        guard isEnabled else { return }
        let date = Date()
        ioQueue.async { [weak self] in self?.append(event, date: date) }
    }

    func loadText(completion: @escaping (String) -> Void) {
        ioQueue.async {
            let text = self.readText()
            DispatchQueue.main.async { completion(text) }
        }
    }

    func clear(completion: (() -> Void)? = nil) {
        ioQueue.async {
            let fileManager = FileManager.default
            for url in self.allLogURLs() { try? fileManager.removeItem(at: url) }
            try? fileManager.removeItem(at: self.exportDirectory)
            DispatchQueue.main.async { completion?() }
        }
    }

    func flush(completion: @escaping () -> Void) {
        ioQueue.async { DispatchQueue.main.async { completion() } }
    }

    func exportFile(completion: @escaping (URL?) -> Void) {
        ioQueue.async {
            let fileManager = FileManager.default
            let header = "GLKVM Touch 版本 \(self.environment.version)（构建 \(self.environment.build)），系统 iOS \(self.environment.system)\n\n"
            let text = header + self.readText()
            try? fileManager.createDirectory(at: self.exportDirectory, withIntermediateDirectories: true)
            self.protectDirectory(self.exportDirectory)
            if let old = try? fileManager.contentsOfDirectory(at: self.exportDirectory,
                                                              includingPropertiesForKeys: nil) {
                for url in old { try? fileManager.removeItem(at: url) }
            }
            let name = "GLKVM-Logs-\(Int(Date().timeIntervalSince1970)).txt"
            let url = self.exportDirectory.appendingPathComponent(name)
            let ok = (try? Data(text.utf8).write(to: url, options: .atomic)) != nil
            if ok {
                self.protectFile(url)
                DispatchQueue.main.async { completion(url) }
            } else {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }

    func discardExport(_ url: URL) {
        let target = url.standardizedFileURL
        let parentPath = exportDirectory.standardizedFileURL.path
        guard target.isFileURL, target.path != parentPath,
              target.deletingLastPathComponent().standardizedFileURL.path == parentPath else { return }
        ioQueue.async {
            try? FileManager.default.removeItem(at: target)
            if let remaining = try? FileManager.default.contentsOfDirectory(at: self.exportDirectory,
                                                                             includingPropertiesForKeys: nil),
               remaining.isEmpty {
                try? FileManager.default.removeItem(at: self.exportDirectory)
            }
        }
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GLKVMTouch", isDirectory: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    static func sanitize(_ value: String?) -> String {
        guard let value else { return "unknown" }
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._-")
        var result = ""
        for scalar in value.unicodeScalars where allowed.contains(scalar) {
            result.unicodeScalars.append(scalar)
            if result.unicodeScalars.count >= 24 { break }
        }
        return result.isEmpty ? "unknown" : result
    }

    private func append(_ event: DiagnosticEvent, date: Date) {
        ensureDirectory()
        let line = "\(formatter.string(from: date)) [\(event.level.label)] [\(event.category.label)] " +
            "\(event.message(environment: environment))\n"
        guard let data = line.data(using: .utf8) else { return }
        let current = currentLogURL
        let size = fileSize(current)
        if size > 0 && size + data.count > maxBytes {
            rotate()
        }
        ensureFile(current)
        guard let handle = try? FileHandle(forWritingTo: current) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        _ = try? handle.write(contentsOf: data)
    }

    private var currentLogURL: URL { directoryURL.appendingPathComponent("diagnostics.log") }
    private func archiveURL(_ index: Int) -> URL { directoryURL.appendingPathComponent("diagnostics.\(index).log") }

    private func allLogURLs() -> [URL] {
        var urls: [URL] = []
        if maxFiles > 1 {
            for index in stride(from: maxFiles - 1, through: 1, by: -1) {
                urls.append(archiveURL(index))
            }
        }
        urls.append(currentLogURL)
        return urls
    }

    private func readText() -> String {
        var text = ""
        for url in allLogURLs() {
            guard FileManager.default.fileExists(atPath: url.path),
                  let part = try? String(contentsOf: url, encoding: .utf8) else { continue }
            text += part
        }
        return text
    }

    private func fileSize(_ url: URL) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.intValue
    }

    private func rotate() {
        let fileManager = FileManager.default
        guard maxFiles > 1 else {
            try? fileManager.removeItem(at: currentLogURL)
            return
        }
        try? fileManager.removeItem(at: archiveURL(maxFiles - 1))
        if maxFiles > 2 {
            for index in stride(from: maxFiles - 1, through: 2, by: -1) {
                let source = archiveURL(index - 1)
                if fileManager.fileExists(atPath: source.path) {
                    try? fileManager.moveItem(at: source, to: archiveURL(index))
                }
            }
        }
        if fileManager.fileExists(atPath: currentLogURL.path) {
            try? fileManager.moveItem(at: currentLogURL, to: archiveURL(1))
        }
    }

    private func ensureDirectory() {
        let fileManager = FileManager.default
        if directoryPrepared, fileManager.fileExists(atPath: directoryURL.path) { return }
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        protectDirectory(directoryURL)
        directoryPrepared = true
    }

    private func ensureFile(_ url: URL) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { return }
        if fileManager.createFile(atPath: url.path, contents: nil) {
            protectFile(url)
        }
    }

    private func protectDirectory(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                               ofItemAtPath: url.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        excludeFromBackup(url)
    }

    private func protectFile(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                               ofItemAtPath: url.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        excludeFromBackup(url)
    }

    private func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}
