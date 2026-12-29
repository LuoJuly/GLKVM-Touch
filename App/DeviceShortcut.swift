import AppIntents
import CryptoKit
import Foundation

/// Shortcuts receives a stable opaque identifier and the device's display label.
/// Only a fresh lookup in LocalSession may turn that identifier into a URL.
struct SavedKVMDevice: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "已保存的局域网设备"
    static var defaultQuery = SavedKVMDeviceQuery()

    let id: String
    let label: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(label)")
    }

    private static func identifier(_ url: URL) -> String {
        let endpoint = LocalSession.endpoint(url)
        return Data(SHA256.hash(data: Data(endpoint.utf8))).base64EncodedString()
    }

    static func choices(in defaults: UserDefaults = .standard) -> [SavedKVMDevice] {
        let entries = LocalSession.displayed(in: defaults)
        let counts = Dictionary(grouping: entries, by: \.name).mapValues(\.count)
        return entries.compactMap { entry in
            guard let url = Cloud.localURL(entry.address) else { return nil }
            let endpoint = LocalSession.endpoint(url)
            let label = entry.name.isEmpty ? endpoint :
                (counts[entry.name] == 1 ? entry.name : "\(entry.name) · \(endpoint)")
            return SavedKVMDevice(id: identifier(url), label: label)
        }
    }

    static func resolve(_ id: String, in defaults: UserDefaults = .standard) -> URL? {
        for item in LocalSession.list(in: defaults) {
            if let url = Cloud.localURL(item.address), identifier(url) == id { return url }
        }
        return nil
    }
}

struct SavedKVMDeviceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SavedKVMDevice] {
        let saved = SavedKVMDevice.choices()
        return identifiers.compactMap { id in saved.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [SavedKVMDevice] {
        SavedKVMDevice.choices()
    }
}

enum DeviceShortcutError: LocalizedError {
    case missing, busy, locked

    var errorDescription: String? {
        switch self {
        case .missing: return "设备未保存或已移除。请先在「本地连接」保存设备，再重新选择。"
        case .busy: return "请先结束当前连接或关闭弹窗，返回首页后重试。"
        case .locked: return "请打开并解锁 GLKVM Touch 后重试。"
        }
    }
}

struct OpenSavedKVMIntent: AppIntent {
    static var title: LocalizedStringResource = "连接已保存的设备"
    static var description = IntentDescription("打开 GLKVM Touch，连接在「本地连接」中保存的局域网设备。")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "局域网设备") var device: SavedKVMDevice

    static var parameterSummary: some ParameterSummary {
        Summary("连接 \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard SavedKVMDevice.resolve(device.id) != nil else { throw DeviceShortcutError.missing }
        try await AppAccess.openDevice(id: device.id)
        return .result()
    }
}

struct GLKVMShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenSavedKVMIntent(),
                    phrases: ["用 \(.applicationName) 连接局域网设备"],
                    shortTitle: "连接已保存的设备", systemImageName: "desktopcomputer")
    }
}
