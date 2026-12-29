import UIKit
import CoreFoundation

enum NativeVideoSettingsError: Error, Equatable {
    case unavailable
    case noOptions
    case invalidResponse
    case rejected
    case notApplied
    case stale
    case validation(String)

    var message: String {
        switch self {
        case .unavailable: return "设备未提供此设置接口，或当前会话不可用。"
        case .noOptions: return "设备未提供可调整的选项。"
        case .invalidResponse: return "设备返回了无法识别的设置数据。"
        case .rejected: return "设备拒绝了本次更改。"
        case .notApplied: return "设备已响应，但重新读取时尚未确认生效，请稍后重新读取。"
        case .stale: return "会话已变化或连接已中断，请重新打开会话设置。"
        case .validation(let text): return text
        }
    }
}

struct NativeVideoStreamerState: Equatable {
    struct Features: Equatable {
        let resolution: Bool
        let h264: Bool
        let zeroDelay: Bool
        let vencMode: Bool
    }
    struct Limits: Equatable {
        let resolutions: [String]
        let fpsMin: Int?
        let fpsMax: Int?
        let bitrateMin: Int?
        let bitrateMax: Int?
    }
    struct Params: Equatable {
        let resolution: String?
        let desiredFPS: Int?
        let h264Bitrate: Int?
        let zeroDelay: Bool?
        let vencMode: String?
    }
    let features: Features
    let limits: Limits
    let params: Params

    var hasResolutionControl: Bool {
        features.resolution && !limits.resolutions.isEmpty && params.resolution != nil
    }
    var hasFPSControl: Bool {
        limits.fpsMin != nil && limits.fpsMax != nil && params.desiredFPS != nil
    }
    var hasBitrateControl: Bool {
        features.h264 && limits.bitrateMin != nil && limits.bitrateMax != nil && params.h264Bitrate != nil
    }
    var hasVencModeControl: Bool {
        features.vencMode && ["smart", "normal"].contains(params.vencMode ?? "")
    }
    var hasZeroDelayControl: Bool {
        features.zeroDelay && params.zeroDelay != nil
    }
    var hasAdjustableOptions: Bool {
        hasResolutionControl || hasFPSControl || hasBitrateControl ||
            hasVencModeControl || hasZeroDelayControl
    }
}

struct NativeVideoSettingsDraft: Equatable {
    var resolution: String?
    var desiredFPS: Int?
    var h264Bitrate: Int?
    var vencMode: String?
    var zeroDelay: Bool?

    static func from(_ state: NativeVideoStreamerState) -> NativeVideoSettingsDraft {
        NativeVideoSettingsDraft(
            resolution: state.hasResolutionControl ? state.params.resolution : nil,
            desiredFPS: state.hasFPSControl ? state.params.desiredFPS : nil,
            h264Bitrate: state.hasBitrateControl ? state.params.h264Bitrate : nil,
            vencMode: state.hasVencModeControl ? state.params.vencMode : nil,
            zeroDelay: state.hasZeroDelayControl ? state.params.zeroDelay : nil
        )
    }
}

struct NativeVideoPreset: Equatable {
    let title: String
    let fps: Int?
    let bitrate: Int?

    static func options(for state: NativeVideoStreamerState) -> [Self] {
        func bounded(_ target: Int, lower: Int?, upper: Int?) -> Int? {
            guard let lower, let upper, lower >= 0, lower < upper else { return nil }
            return min(upper, max(lower, target))
        }
        let limits = state.limits
        func option(_ title: String, _ fps: Int, _ bitrate: Int) -> Self {
            Self(title: title,
                 fps: state.hasFPSControl ? bounded(fps, lower: limits.fpsMin, upper: limits.fpsMax) : nil,
                 bitrate: state.hasBitrateControl
                    ? bounded(bitrate, lower: limits.bitrateMin, upper: limits.bitrateMax) : nil)
        }
        let low = option("省流", 15, 1500)
        let medium = option("均衡", 30, 4000)
        let high = option("清晰", 60, 8000)
        // Firmware limits can make two or all three choices identical.
        guard low.fps != high.fps || low.bitrate != high.bitrate else { return [] }
        let duplicate = (low.fps == medium.fps && low.bitrate == medium.bitrate) ||
                        (high.fps == medium.fps && high.bitrate == medium.bitrate)
        let choices = duplicate ? [low, high] : [low, medium, high]
        guard low.bitrate == high.bitrate else { return choices }
        return choices.map { choice in
            guard let fps = choice.fps else { return choice }
            return Self(title: "\(fps) fps", fps: fps, bitrate: nil)
        }
    }
}

enum NativeEdidTools {
    static func normalize(_ raw: String) -> String? {
        var compact = ""
        compact.reserveCapacity(min(512, raw.utf8.count))
        for character in raw where !character.isWhitespace {
            guard compact.utf8.count < 512 else { return nil }
            compact.append(character)
        }
        guard compact.count == 256 || compact.count == 512 else { return nil }
        let scalars = compact.unicodeScalars
        guard scalars.allSatisfy({ scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
                (scalar.value >= 65 && scalar.value <= 70) ||
                (scalar.value >= 97 && scalar.value <= 102)
        }) else { return nil }
        let chars = Array(compact)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(chars.count / 2)
        var index = 0
        while index < chars.count {
            let pair = String(chars[index]) + String(chars[index + 1])
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            bytes.append(byte)
            index += 2
        }
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        guard bytes.count >= 128, Array(bytes.prefix(8)) == header,
              Int(bytes[126]) == bytes.count / 128 - 1 else { return nil }
        for start in stride(from: 0, to: bytes.count, by: 128) {
            let sum = bytes[start..<(start + 128)].reduce(0) { ($0 + Int($1)) & 0xFF }
            guard sum == 0 else { return nil }
        }
        return compact.uppercased()
    }

    static func bytes(fromNormalized normalized: String) -> [UInt8]? {
        guard let value = normalize(normalized) else { return nil }
        let chars = Array(value)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(chars.count / 2)
        var index = 0
        while index < chars.count {
            let pair = String(chars[index]) + String(chars[index + 1])
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            bytes.append(byte)
            index += 2
        }
        return bytes
    }

    static func resolution(fromNormalized normalized: String) -> String? {
        guard let bytes = bytes(fromNormalized: normalized), bytes.count >= 128 else { return nil }
        return preferredTiming(bytes)?.resolution
    }

    // A raw EDID list can include multiple presets with the same pixel dimensions.
    static func presetName(_ normalized: String) -> String? {
        guard let bytes = bytes(fromNormalized: normalized),
              let timing = preferredTiming(bytes) else { return nil }
        var parts = [timing.resolution]
        for offset in stride(from: 54, through: 108, by: 18) {
            guard bytes[offset..<(offset + 5)].elementsEqual([0, 0, 0, 0xFC, 0]) else { continue }
            let text = bytes[(offset + 5)..<(offset + 18)].prefix { $0 >= 32 && $0 < 127 }
            let name = String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { parts.append(name) }
            break
        }
        if let hz = timing.hz { parts.append("\(hz) Hz") }
        return parts.joined(separator: " · ")
    }

    private static func preferredTiming(_ bytes: [UInt8]) -> (resolution: String, hz: Int?)? {
        for offset in stride(from: 54, through: 108, by: 18) {
            let clock = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            guard clock > 0 else { continue }
            let width = Int(bytes[offset + 2]) | ((Int(bytes[offset + 4] & 0xF0)) << 4)
            let height = Int(bytes[offset + 5]) | ((Int(bytes[offset + 7] & 0xF0)) << 4)
            guard width >= 320, height >= 200 else { continue }
            let hBlank = Int(bytes[offset + 3]) + (Int(bytes[offset + 4] & 0x0F) << 8)
            let vBlank = Int(bytes[offset + 6]) + (Int(bytes[offset + 7] & 0x0F) << 8)
            let progressive = bytes[offset + 17] & 0x80 == 0
            let total = (width + hBlank) * (height + vBlank)
            let hz = (clock * 10_000 + total / 2) / total
            let valid = progressive && hBlank > 0 && vBlank > 0 && (1...1000).contains(hz)
            return ("\(width)×\(height)", valid ? hz : nil)
        }
        return nil
    }
}

struct NativeEdidPreset: Equatable {
    let name: String
    let edid: String
    let resolution: String?

    var displayTitle: String {
        if name.isEmpty {
            return resolution ?? "EDID 预设"
        }
        let compact = name.lowercased().replacingOccurrences(of: "x", with: "×")
            .replacingOccurrences(of: " ", with: "")
        if let resolution, !compact.contains(resolution) {
            return "\(name)（\(resolution)）"
        }
        return name
    }
}

struct NativeEdidLoad {
    var current: String
    let presets: [NativeEdidPreset]?
    let presetsError: NativeVideoSettingsError?
    var model: String? = nil

    var isCometQ: Bool {
        guard let key = model?.lowercased().filter({ $0.isLetter || $0.isNumber }) else { return false }
        return ["rmq1", "glrmq1", "cometq"].contains(key)
    }

    func canApply(_ preset: NativeEdidPreset) -> Bool {
        !(isCometQ && preset.resolution == "3840×2160")
    }

    func recoveryPreset(previous: String?) -> NativeEdidPreset? {
        guard let active = NativeEdidTools.normalize(current),
              let previous, let value = NativeEdidTools.normalize(previous), value != active,
              let resolution = NativeEdidTools.resolution(fromNormalized: value) else { return nil }
        let saved = NativeEdidPreset(name: NativeEdidTools.presetName(value) ?? resolution,
                                     edid: value, resolution: resolution)
        return canApply(saved) ? saved : nil
    }

    func advice(for preset: NativeEdidPreset) -> String? {
        if !canApply(preset) { return "Comet Q 最高支持 2K，无法应用 4K 预设。" }
        if preset.resolution == "3840×2160" {
            return "请确认 KVM、电脑和连接线支持 4K 30 Hz。切换后可能需要在电脑上选择 3840×2160。"
        }
        if preset.edid == NativeDisplayPresets.optional120Code {
            return "此预设的首选刷新率约为 90 Hz。120 Hz 需在电脑端手动选择，远控串流帧率另行设置。"
        }
        if preset.edid.count == 256 {
            return "这份 128 字节配置未包含音频扩展，电脑可能无法选择 HDMI 音频输出。"
        }
        return nil
    }
}

enum NativeVideoSettingsParser {
    private static func intValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite else { return nil }
        return Int(exactly: double)
    }

    private static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func unwrapResult(_ data: Data, statusCode: Int) throws -> [String: Any] {
        guard (200..<300).contains(statusCode) else { throw NativeVideoSettingsError.unavailable }
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else {
            throw NativeVideoSettingsError.invalidResponse
        }
        if let ok = object["ok"] as? Bool, !ok {
            throw NativeVideoSettingsError.unavailable
        }
        if let result = object["result"] as? [String: Any] {
            return result
        }
        return object
    }

    static func parsePrivacy(data: Data, statusCode: Int) throws -> Bool {
        let result = try unwrapResult(data, statusCode: statusCode)
        guard result["success"] as? Bool == true else { throw NativeVideoSettingsError.rejected }
        guard let flag = result["privacy_enable"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw NativeVideoSettingsError.unavailable }
        return flag.boolValue
    }

    static func parseStreamer(data: Data, statusCode: Int) throws -> NativeVideoStreamerState {
        let result = try unwrapResult(data, statusCode: statusCode)
        guard let featuresRaw = dict(result["features"]),
              let limitsRaw = dict(result["limits"]),
              let paramsRaw = dict(result["params"]) else {
            throw NativeVideoSettingsError.unavailable
        }
        let features = NativeVideoStreamerState.Features(
            resolution: featuresRaw["resolution"] as? Bool == true,
            h264: featuresRaw["h264"] as? Bool == true,
            zeroDelay: featuresRaw["zero_delay"] as? Bool == true,
            vencMode: featuresRaw["venc_mode"] as? Bool == true
        )
        var resolutions: [String] = []
        if let available = limitsRaw["available_resolutions"] as? [String] {
            for item in available where isResolutionToken(item) {
                resolutions.append(item)
            }
        }
        let fpsLimits = dict(limitsRaw["desired_fps"])
        let bitrateLimits = dict(limitsRaw["h264_bitrate"])
        let limits = NativeVideoStreamerState.Limits(
            resolutions: resolutions,
            fpsMin: intValue(fpsLimits?["min"]),
            fpsMax: intValue(fpsLimits?["max"]),
            bitrateMin: intValue(bitrateLimits?["min"]),
            bitrateMax: intValue(bitrateLimits?["max"])
        )
        let params = NativeVideoStreamerState.Params(
            resolution: paramsRaw["resolution"] as? String,
            desiredFPS: intValue(paramsRaw["desired_fps"]),
            h264Bitrate: intValue(paramsRaw["h264_bitrate"]),
            zeroDelay: paramsRaw["zero_delay"] as? Bool,
            vencMode: paramsRaw["venc_mode"] as? String
        )
        return NativeVideoStreamerState(features: features, limits: limits, params: params)
    }

    private static func isResolutionToken(_ value: String) -> Bool {
        let parts = value.lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            return false
        }
        guard let width = Int(parts[0]), let height = Int(parts[1]) else { return false }
        return width > 0 && height > 0
    }

    static func isSuccess(data: Data, statusCode: Int) -> Bool {
        guard (200..<300).contains(statusCode),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else { return false }
        if let result = object["result"] as? [String: Any],
           let status = result["status"] as? String {
            return status == "success"
        }
        if let status = object["status"] as? String { return status == "success" }
        if let ok = object["ok"] as? Bool { return ok }
        return false
    }

    static func parseDeviceModel(data: Data, statusCode: Int) throws -> String? {
        let result = try unwrapResult(data, statusCode: statusCode)
        return (result["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseEdidCurrent(data: Data, statusCode: Int) throws -> String {
        let result = try unwrapResult(data, statusCode: statusCode)
        guard let edid = result["edid"] as? String else {
            throw NativeVideoSettingsError.invalidResponse
        }
        return edid.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseEdidList(data: Data, statusCode: Int) throws -> [NativeEdidPreset] {
        guard (200..<300).contains(statusCode) else { throw NativeVideoSettingsError.unavailable }
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw NativeVideoSettingsError.unavailable
        }
        let entries = try extractEdidEntries(raw)
        if entries.isEmpty { return [] }
        var output: [NativeEdidPreset] = []
        var seen = Set<String>()
        for (index, entry) in entries.enumerated() {
            var name = ""
            var rawEDID: String?
            if let text = entry as? String {
                rawEDID = text
            } else if let map = entry as? [String: Any] {
                for key in ["name", "label", "title", "model"] {
                    if let value = map[key] as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty {
                        name = value.trimmingCharacters(in: .whitespaces)
                        break
                    }
                }
                for key in ["edid", "data", "value"] {
                    if let value = map[key] as? String {
                        rawEDID = value
                        break
                    }
                }
            }
            guard let rawEDID, let normalized = NativeEdidTools.normalize(rawEDID) else { continue }
            guard seen.insert(normalized).inserted else { continue }
            let resolution = NativeEdidTools.resolution(fromNormalized: normalized)
            let label = name.isEmpty ? (NativeEdidTools.presetName(normalized) ?? "EDID 预设 \(index + 1)") : name
            output.append(NativeEdidPreset(name: label, edid: normalized, resolution: resolution))
        }
        guard !output.isEmpty else {
            throw NativeVideoSettingsError.unavailable
        }
        return output
    }

    private static func extractEdidEntries(_ raw: Any) throws -> [Any] {
        if let array = raw as? [Any] { return array }
        guard let object = raw as? [String: Any] else {
            throw NativeVideoSettingsError.unavailable
        }
        if let ok = object["ok"] as? Bool, !ok { throw NativeVideoSettingsError.unavailable }
        if let result = object["result"] {
            if let array = result as? [Any] { return array }
            if let map = result as? [String: Any] {
                if let array = listArray(map) { return array }
                if hasSinglePreset(map) { return [map] }
                let entries = entriesFromMap(map, ignoring: [])
                if !entries.isEmpty { return entries }
                throw NativeVideoSettingsError.invalidResponse
            }
            throw NativeVideoSettingsError.invalidResponse
        }
        if let array = listArray(object) { return array }
        if hasSinglePreset(object) { return [object] }
        let entries = entriesFromMap(object, ignoring: ["ok", "error", "error_msg"])
        if !entries.isEmpty { return entries }
        throw NativeVideoSettingsError.unavailable
    }

    private static func entriesFromMap(_ map: [String: Any], ignoring blocked: Set<String>) -> [Any] {
        var entries: [Any] = []
        for (key, value) in map where !blocked.contains(key) {
            if let text = value as? String {
                entries.append(["name": key, "edid": text])
            } else if let nested = value as? [String: Any] {
                var copy = nested
                if copy["name"] == nil, copy["label"] == nil, copy["title"] == nil,
                   copy["model"] == nil {
                    copy["name"] = key
                }
                entries.append(copy)
            }
        }
        return entries
    }

    private static func listArray(_ map: [String: Any]) -> [Any]? {
        for key in ["edid_list", "edids", "list", "items", "presets"] {
            if let array = map[key] as? [Any] { return array }
        }
        return nil
    }

    private static func hasSinglePreset(_ map: [String: Any]) -> Bool {
        map["edid"] is String || map["data"] is String || map["value"] is String
    }

    static func matchingPreset(currentEDID: String, presets: [NativeEdidPreset]) -> NativeEdidPreset? {
        guard let normalized = NativeEdidTools.normalize(currentEDID) else { return nil }
        return presets.first { $0.edid == normalized }
    }
}

enum NativeVideoSettingsAPI {
    static func query(draft: NativeVideoSettingsDraft,
                      state: NativeVideoStreamerState) throws -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if state.hasResolutionControl, draft.resolution != state.params.resolution {
            guard let value = draft.resolution, state.limits.resolutions.contains(value) else {
                throw NativeVideoSettingsError.validation("请选择设备支持的分辨率。")
            }
            items.append(URLQueryItem(name: "resolution", value: value))
        }
        if state.hasFPSControl, draft.desiredFPS != state.params.desiredFPS {
            guard let value = draft.desiredFPS,
                  let min = state.limits.fpsMin, let max = state.limits.fpsMax,
                  value >= min, value <= max else {
                throw NativeVideoSettingsError.validation(
                    "帧率必须在 \(state.limits.fpsMin ?? 0)–\(state.limits.fpsMax ?? 0) 之间。")
            }
            items.append(URLQueryItem(name: "desired_fps", value: String(value)))
        }
        if state.hasBitrateControl, draft.h264Bitrate != state.params.h264Bitrate {
            guard let value = draft.h264Bitrate,
                  let min = state.limits.bitrateMin, let max = state.limits.bitrateMax,
                  value >= min, value <= max else {
                throw NativeVideoSettingsError.validation(
                    "码率必须在 \(state.limits.bitrateMin ?? 0)–\(state.limits.bitrateMax ?? 0) Kbps 之间。")
            }
            items.append(URLQueryItem(name: "h264_bitrate", value: String(value)))
        }
        if state.hasVencModeControl, draft.vencMode != state.params.vencMode {
            guard let value = draft.vencMode, ["smart", "normal"].contains(value) else {
                throw NativeVideoSettingsError.validation("请选择智能或普通编码模式。")
            }
            items.append(URLQueryItem(name: "venc_mode", value: value))
        }
        if state.hasZeroDelayControl, draft.zeroDelay != state.params.zeroDelay {
            guard let value = draft.zeroDelay else {
                throw NativeVideoSettingsError.validation("请选择是否开启最低延迟。")
            }
            items.append(URLQueryItem(name: "zero_delay", value: value ? "true" : "false"))
        }
        return items
    }

    static func fieldNames(in query: [URLQueryItem]) -> Set<String> {
        Set(query.compactMap(\.name))
    }

    static func matches(draft: NativeVideoSettingsDraft, state: NativeVideoStreamerState,
                        changed: Set<String>) -> Bool {
        if changed.contains("resolution"), state.params.resolution != draft.resolution { return false }
        if changed.contains("desired_fps"), state.params.desiredFPS != draft.desiredFPS { return false }
        if changed.contains("h264_bitrate"), state.params.h264Bitrate != draft.h264Bitrate { return false }
        if changed.contains("venc_mode"), state.params.vencMode != draft.vencMode { return false }
        if changed.contains("zero_delay"), state.params.zeroDelay != draft.zeroDelay { return false }
        return true
    }

    static func edidFormBody(normalized: String) -> Data {
        Data("edid=\(NativeFormEncoder.encode(normalized))".utf8)
    }
}

extension NativeKVMDClient {
    private static let streamerAllowlist: Set<String> = [
        "resolution", "desired_fps", "h264_bitrate", "venc_mode", "zero_delay"
    ]
    private static let pollDelays: [UInt64] = [300_000_000, 350_000_000, 450_000_000]
    private static let edidPollDelays: [UInt64] = [450_000_000, 400_000_000, 500_000_000]

    private func mapSettingsError(_ error: Error) -> NativeVideoSettingsError {
        if let error = error as? NativeVideoSettingsError { return error }
        if error is CancellationError { return .stale }
        if let error = error as? NativeSessionError, error == .cancelled { return .stale }
        if let error = error as? URLError, error.code == .cancelled { return .stale }
        return .unavailable
    }

    func loadScreenPrivacy() async -> Result<Bool, NativeVideoSettingsError> {
        do {
            let response = try await authenticatedAPI(method: "GET", path: "/api/system/get_param")
            return .success(try NativeVideoSettingsParser.parsePrivacy(data: response.data,
                                                                        statusCode: response.statusCode))
        } catch {
            return .failure(mapSettingsError(error))
        }
    }

    func applyScreenPrivacy(_ enabled: Bool) async -> Result<Bool, NativeVideoSettingsError> {
        do {
            // Do not modify the device's restore policy or unrelated system parameters.
            let query = [URLQueryItem(name: "privacy_enable", value: enabled ? "true" : "false")]
            let response = try await authenticatedAPI(method: "POST", path: "/api/system/set_param", query: query)
            let echoed = try NativeVideoSettingsParser.parsePrivacy(data: response.data, statusCode: response.statusCode)
            guard echoed == enabled else { return .failure(.notApplied) }
            try Task.checkCancellation()
            let result = await loadScreenPrivacy()
            if case .success(let value) = result, value != enabled { return .failure(.notApplied) }
            return result
        } catch {
            return .failure(mapSettingsError(error))
        }
    }

    func loadStreamerSettings() async -> Result<NativeVideoStreamerState, NativeVideoSettingsError> {
        do {
            let response = try await authenticatedAPI(method: "GET", path: "/api/streamer", timeout: 12)
            let state = try NativeVideoSettingsParser.parseStreamer(data: response.data,
                                                                   statusCode: response.statusCode)
            return .success(state)
        } catch {
            return .failure(mapSettingsError(error))
        }
    }

    func applyStreamerSettings(query: [URLQueryItem], draft: NativeVideoSettingsDraft)
        async -> Result<NativeVideoStreamerState, NativeVideoSettingsError> {
        guard !query.isEmpty else {
            return .failure(.validation("没有需要应用的更改。"))
        }
        guard query.allSatisfy({ Self.streamerAllowlist.contains($0.name) && $0.value != nil }) else {
            return .failure(.validation("包含不受支持或无效的视频流设置项，未提交。"))
        }
        let changed = NativeVideoSettingsAPI.fieldNames(in: query)
        do {
            let response = try await authenticatedAPI(method: "POST", path: "/api/streamer/set_params",
                                                      query: query, timeout: 15)
            guard NativeVideoSettingsParser.isSuccess(data: response.data, statusCode: response.statusCode) else {
                return .failure(.rejected)
            }
            for delay in Self.pollDelays {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: delay)
                let refetched = try await authenticatedAPI(method: "GET", path: "/api/streamer", timeout: 12)
                let state = try NativeVideoSettingsParser.parseStreamer(data: refetched.data,
                                                                        statusCode: refetched.statusCode)
                if NativeVideoSettingsAPI.matches(draft: draft, state: state, changed: changed) {
                    return .success(state)
                }
            }
            return .failure(.notApplied)
        } catch {
            return .failure(mapSettingsError(error))
        }
    }

    private func displayDeviceModel() async -> String? {
        guard let response = try? await authenticatedAPI(method: "GET", path: "/api/upgrade/version",
                                                        timeout: 3) else { return nil }
        return try? NativeVideoSettingsParser.parseDeviceModel(data: response.data, statusCode: response.statusCode)
    }

    func loadEdidSettings() async -> Result<NativeEdidLoad, NativeVideoSettingsError> {
        do {
            let currentResponse = try await authenticatedAPI(method: "GET", path: "/api/upgrade/get_edid", timeout: 12)
            let current = try NativeVideoSettingsParser.parseEdidCurrent(data: currentResponse.data,
                                                                         statusCode: currentResponse.statusCode)
            async let deviceModel = displayDeviceModel()
            do {
                let listResponse = try await authenticatedAPI(method: "GET", path: "/api/upgrade/edid_list",
                                                              timeout: 5)
                let presets = try NativeVideoSettingsParser.parseEdidList(data: listResponse.data,
                                                                          statusCode: listResponse.statusCode)
                return .success(NativeEdidLoad(current: current, presets: presets, presetsError: nil,
                                               model: await deviceModel))
            } catch {
                let mapped = mapSettingsError(error)
                if mapped == .stale { return .failure(.stale) }
                return .success(NativeEdidLoad(current: current, presets: nil, presetsError: mapped,
                                               model: await deviceModel))
            }
        } catch {
            return .failure(mapSettingsError(error))
        }
    }

    func applyEdidPreset(normalized: String) async -> Result<String, NativeVideoSettingsError> {
        guard let value = NativeEdidTools.normalize(normalized) else {
            return .failure(.validation("所选 EDID 预设格式无效，未写入设备。"))
        }
        do {
            let body = NativeVideoSettingsAPI.edidFormBody(normalized: value)
            let response = try await authenticatedAPI(method: "POST", path: "/api/upgrade/edid",
                                                      body: body,
                                                      contentType: "application/x-www-form-urlencoded",
                                                      timeout: 20)
            guard NativeVideoSettingsParser.isSuccess(data: response.data, statusCode: response.statusCode) else {
                return .failure(.rejected)
            }
            for delay in Self.edidPollDelays {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: delay)
                let readback = try await authenticatedAPI(method: "GET", path: "/api/upgrade/get_edid", timeout: 12)
                let current = try NativeVideoSettingsParser.parseEdidCurrent(data: readback.data,
                                                                             statusCode: readback.statusCode)
                if let readbackValue = NativeEdidTools.normalize(current), readbackValue == value {
                    return .success(current)
                }
            }
            return .failure(.notApplied)
        } catch {
            return .failure(mapSettingsError(error))
        }
    }
}

struct NativeVideoSettingsServices {
    let transportLabel: String
    let sourceResolution: String?
    let viewOptions: DesktopViewOptions
    let updateView: @MainActor (DesktopViewOptions) -> Bool
    let loadPrivacy: @MainActor () async -> Result<Bool, NativeVideoSettingsError>
    let applyPrivacy: @MainActor (Bool) async -> Result<Bool, NativeVideoSettingsError>
    let loadStreamer: @MainActor () async -> Result<NativeVideoStreamerState, NativeVideoSettingsError>
    let applyStreamer: @MainActor ([URLQueryItem], NativeVideoSettingsDraft)
        async -> Result<NativeVideoStreamerState, NativeVideoSettingsError>
    let loadEdid: @MainActor () async -> Result<NativeEdidLoad, NativeVideoSettingsError>
    let applyEdid: @MainActor (String) async -> Result<String, NativeVideoSettingsError>
    let openFullWeb: () -> Void

    /// Called only after explicit confirmation. Recheck the device before replacing
    /// its EDID in case another console changed it while the sheet was open.
    @MainActor
    func writeConfirmedEdid(_ preset: NativeEdidPreset, displayed: NativeEdidLoad,
                            restoring: Bool, profile: RemotePreferences) async -> Result<String, NativeVideoSettingsError> {
        guard !Task.isCancelled, NativeEdidTools.normalize(preset.edid) == preset.edid,
              displayed.canApply(preset), NativeEdidTools.normalize(displayed.current) != preset.edid else {
            return .failure(.validation("所选配置无效或与当前值相同，未写入设备。"))
        }
        let fresh: NativeEdidLoad
        switch await loadEdid() {
        case .success(let state): fresh = state
        case .failure(let error): return .failure(error)
        }
        guard !Task.isCancelled else { return .failure(.stale) }
        let previous = profile.previousEdid
        let active = NativeEdidTools.normalize(fresh.current)
        guard (active ?? fresh.current) == (NativeEdidTools.normalize(displayed.current) ?? displayed.current),
              fresh.canApply(preset), !restoring || fresh.recoveryPreset(previous: previous) == preset else {
            return .failure(.validation("显示配置或设备能力已变化，请重新读取后确认。"))
        }
        profile.rememberEDID(fresh.current, replacingWith: preset.edid)
        let result = await applyEdid(preset.edid)
        func keepPriorBackup() {
            if let previous, let active, profile.previousEdid == active {
                profile.rememberEDID(previous, replacingWith: active)
            }
        }
        if case .success(let readback) = result, NativeEdidTools.normalize(readback) != preset.edid {
            if NativeEdidTools.normalize(readback) == active { keepPriorBackup() }
            return .failure(.notApplied)
        }
        // A rejected write leaves the original configuration in place. Don't
        // replace a usable recovery entry with an identical copy of that value.
        if case .failure(.rejected) = result {
            keepPriorBackup()
        } else if case .failure(.notApplied) = result, !Task.isCancelled, previous != nil,
                  case .success(let after) = await loadEdid(), NativeEdidTools.normalize(after.current) == active {
            keepPriorBackup()
        }
        return result
    }
}

final class SessionSettingsController: UIViewController {
    var profile = RemotePreferences()
    private let services: NativeVideoSettingsServices
    private var viewOptions: DesktopViewOptions
    private let viewHint = UILabel()
    private let privacySwitch = UISwitch()
    private let privacyHint = UILabel()
    private var confirmedPrivacy: Bool?
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let videoStack = UIStackView()
    private let edidStack = UIStackView()
    private let videoMessage = UILabel()
    private let edidMessage = UILabel()
    private let reloadButton = UIButton(type: .system)
    private var cards: [UIView] = []
    private var streamerState: NativeVideoStreamerState?
    private var streamerDraft = NativeVideoSettingsDraft(resolution: nil, desiredFPS: nil,
                                                         h264Bitrate: nil, vencMode: nil, zeroDelay: nil)
    private var edidLoad: NativeEdidLoad?
    private var selectedEdid: NativeEdidPreset?
    private var selectedResolution: String?
    private var selectedVencMode: String?
    private var resolutionOptions: [String] = []
    private var edidSections: [NativeDisplayPresets.Section] = []
    private var videoPresetControl: UISegmentedControl?
    private var fpsField: UITextField?
    private var bitrateField: UITextField?
    private var zeroDelaySwitch: UISwitch?
    private var resolutionButton: UIButton?
    private var vencButton: UIButton?
    private var edidButton: UIButton?
    private var applyStreamerButton: UIButton?
    private var applyEdidButton: UIButton?
    private var generation = 0
    private var operationTask: Task<Void, Never>?
    private var busy = false {
        didSet {
            // Keep both drafts unchanged while the device is applying or reading settings.
            if busy { view.endEditing(true) }
            reloadButton.isEnabled = !busy
            privacySwitch.isEnabled = !busy && confirmedPrivacy != nil
            videoStack.isUserInteractionEnabled = !busy
            edidStack.isUserInteractionEnabled = !busy
            if busy {
                applyStreamerButton?.isEnabled = false
                applyEdidButton?.isEnabled = false
            } else {
                updateApplyState()
                updateEdidApplyState()
            }
        }
    }
    private var lastValidationMessage: String?

    init(services: NativeVideoSettingsServices) {
        self.services = services
        self.viewOptions = services.viewOptions
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { operationTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemePalette.background
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .onDrag
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        content.axis = .vertical
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        let title = UILabel()
        title.text = "会话设置"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = ThemePalette.text
        let close = UIButton(type: .system)
        close.setTitle("关闭", for: .normal)
        close.setTitleColor(ThemePalette.accent, for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        close.accessibilityIdentifier = "sessionSettingsClose"
        close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [title, UIView(), close])
        header.axis = .horizontal
        header.alignment = .center
        content.addArrangedSubview(header)

        for stack in [videoStack, edidStack] {
            stack.axis = .vertical
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false
        }

        addDisplayCard()
        let current = makeCard()
        current.stack.addArrangedSubview(makeTitle("当前会话"))
        current.stack.addArrangedSubview(makeInfoRow("传输", services.transportLabel))
        current.stack.addArrangedSubview(makeInfoRow("源分辨率", services.sourceResolution ?? "未知"))
        reloadButton.setTitle("重新读取", for: .normal)
        reloadButton.setTitleColor(ThemePalette.accent, for: .normal)
        reloadButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        reloadButton.accessibilityIdentifier = "sessionReload"
        reloadButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        reloadButton.addAction(UIAction { [weak self] _ in self?.load() }, for: .touchUpInside)
        current.stack.addArrangedSubview(reloadButton)
        content.addArrangedSubview(current.container)

        let videoCard = makeCard()
        videoCard.stack.addArrangedSubview(makeTitle("视频流设置"))
        videoMessage.font = .systemFont(ofSize: 13)
        videoMessage.textColor = ThemePalette.secondaryText
        videoMessage.numberOfLines = 0
        videoMessage.accessibilityIdentifier = "sessionVideoMessage"
        videoCard.stack.addArrangedSubview(videoMessage)
        videoCard.stack.addArrangedSubview(videoStack)

        let edidCard = makeCard()
        edidCard.stack.addArrangedSubview(makeTitle("显示分辨率（EDID）"))
        edidMessage.font = .systemFont(ofSize: 13)
        edidMessage.textColor = ThemePalette.secondaryText
        edidMessage.numberOfLines = 0
        edidMessage.accessibilityIdentifier = "sessionEdidMessage"
        edidCard.stack.addArrangedSubview(edidMessage)
        edidCard.stack.addArrangedSubview(edidStack)
        content.addArrangedSubview(edidCard.container)
        content.addArrangedSubview(videoCard.container)
        load()
    }

    private func addDisplayCard() {
        let card = makeCard()
        let angles = DesktopViewOptions.Rotation.allCases
        let modes = DesktopViewOptions.Mode.allCases
        let rotation = UISegmentedControl(items: angles.map { "\($0.rawValue)°" })
        let mode = UISegmentedControl(items: modes.map { $0.rawValue })
        rotation.accessibilityIdentifier = "sessionRotation"
        mode.accessibilityIdentifier = "sessionViewMode"
        rotation.selectedSegmentIndex = angles.firstIndex(of: viewOptions.rotation) ?? 0
        mode.selectedSegmentIndex = modes.firstIndex(of: viewOptions.mode) ?? 0
        for (title, control) in [("画面旋转", rotation), ("视图", mode)] {
            control.accessibilityLabel = title
            control.selectedSegmentTintColor = ThemePalette.accent
            control.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
            card.stack.addArrangedSubview(makeTitle(title))
            card.stack.addArrangedSubview(control)
            control.addAction(UIAction { [weak self, weak rotation, weak mode] _ in
                guard let self, let rotation, let mode,
                      angles.indices.contains(rotation.selectedSegmentIndex),
                      modes.indices.contains(mode.selectedSegmentIndex) else { return }
                let next = DesktopViewOptions(rotation: angles[rotation.selectedSegmentIndex],
                                              mode: modes[mode.selectedSegmentIndex])
                if self.services.updateView(next) {
                    self.viewOptions = next
                    self.viewHint.text = next.mode.hint
                } else {
                    rotation.selectedSegmentIndex = angles.firstIndex(of: self.viewOptions.rotation) ?? 0
                    mode.selectedSegmentIndex = modes.firstIndex(of: self.viewOptions.mode) ?? 0
                    self.viewHint.text = NativeVideoSettingsError.stale.message
                }
            }, for: .valueChanged)
        }
        for label in [viewHint, privacyHint] {
            label.numberOfLines = 0
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = ThemePalette.secondaryText
        }
        viewHint.text = viewOptions.mode.hint
        card.stack.addArrangedSubview(viewHint)
        let row = UIStackView(arrangedSubviews: [makeTitle("本地隐私屏"), privacySwitch])
        row.alignment = .center
        row.spacing = 8
        privacySwitch.accessibilityIdentifier = "sessionScreenPrivacy"
        privacySwitch.accessibilityLabel = "本地隐私屏"
        privacySwitch.onTintColor = ThemePalette.accent
        privacySwitch.addAction(UIAction { [weak self] _ in self?.confirmPrivacy() }, for: .valueChanged)
        card.stack.addArrangedSubview(row)
        card.stack.addArrangedSubview(privacyHint)
        content.addArrangedSubview(card.container)
    }

    private func showPrivacy(_ result: Result<Bool, NativeVideoSettingsError>) {
        switch result {
        case .success(let enabled):
            confirmedPrivacy = enabled
            privacySwitch.isHidden = false
            privacySwitch.isOn = enabled
            privacyHint.text = enabled
                ? "设备设置已开启。仅控制 KVM 的 HDMI OUT，请确认外接显示器已黑屏。"
                : "开启后，KVM 的 HDMI OUT 外接显示器将隐藏画面，手机仍可查看。"
        case .failure(let error):
            confirmedPrivacy = nil
            privacySwitch.isHidden = true
            privacyHint.text = "状态未确认。\(error.message) 可重新读取或在网页版核实。"
        }
        privacySwitch.isEnabled = !busy && confirmedPrivacy != nil
    }

    private func confirmPrivacy() {
        guard let current = confirmedPrivacy else { return }
        let requested = privacySwitch.isOn
        privacySwitch.setOn(current, animated: false)
        guard !busy, current != requested else { return }
        let title = requested ? "开启本地隐私屏？" : "关闭本地隐私屏？"
        let message = requested
            ? "仅影响 KVM 的 HDMI OUT 外接显示器。直连电脑的其他屏幕仍可见，断开后是否恢复由设备决定。"
            : "KVM 的 HDMI OUT 将恢复输出，现场人员可以看到电脑画面。"
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: requested ? "开启" : "关闭", style: .default) { [weak self] _ in
            self?.applyPrivacy(requested)
        })
        present(alert, animated: true)
    }

    private func applyPrivacy(_ enabled: Bool) {
        guard !busy, confirmedPrivacy == !enabled else { return }
        busy = true
        privacyHint.text = "正在核对设备上的隐私屏设置…"
        operationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.services.applyPrivacy(enabled)
            guard !Task.isCancelled else { return }
            self.showPrivacy(result)
            self.busy = false
        }
    }

    private func makeCard() -> (container: UIView, stack: UIStackView) {
        let container = UIView()
        container.backgroundColor = ThemePalette.card
        container.layer.cornerRadius = 16
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 0.7
        container.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        container.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])
        cards.append(container)
        return (container, stack)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        for card in cards {
            card.layer.borderColor = ThemePalette.border.resolvedColor(with: traitCollection).cgColor
        }
        updateApplyState()
        updateEdidApplyState()
    }

    private func makeTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 16, weight: .semibold)
        label.textColor = ThemePalette.text
        return label
    }

    private func makeInfoRow(_ title: String, _ value: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 10
        let name = UILabel()
        name.text = title
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = ThemePalette.secondaryText
        name.widthAnchor.constraint(equalToConstant: 76).isActive = true
        let detail = UILabel()
        detail.text = value
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = ThemePalette.text
        detail.numberOfLines = 0
        row.addArrangedSubview(name)
        row.addArrangedSubview(detail)
        return row
    }

    private func makeActionButton(_ title: String, id: String) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = ThemePalette.accent
        config.baseForegroundColor = .white
        config.cornerStyle = .medium
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var copy = incoming
            copy.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return copy
        }
        let button = UIButton(configuration: config)
        button.accessibilityIdentifier = id
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        return button
    }

    private func makeMenuButton(title: String, id: String, actions: [UIAction]) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.baseForegroundColor = ThemePalette.text
        config.baseBackgroundColor = ThemePalette.field
        config.cornerStyle = .medium
        config.image = UIImage(systemName: "chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 8
        let button = UIButton(configuration: config)
        button.contentHorizontalAlignment = .fill
        button.accessibilityIdentifier = id
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: actions)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private func load() {
        guard !busy else { return }
        busy = true
        confirmedPrivacy = nil
        privacySwitch.isHidden = true
        privacyHint.text = "正在读取隐私屏状态…"
        videoMessage.text = "正在读取视频流设置…"
        edidMessage.text = "正在读取显示配置…"
        operationTask?.cancel()
        generation += 1
        let currentGeneration = generation
        operationTask = Task { [weak self] in
            guard let self else { return }
            async let readPrivacy = self.services.loadPrivacy()
            async let readStreamer = self.services.loadStreamer()
            async let readEdid = self.services.loadEdid()
            let privacy = await readPrivacy
            guard !Task.isCancelled, currentGeneration == self.generation else { return }
            self.showPrivacy(privacy)
            let streamerResult = await readStreamer
            guard !Task.isCancelled, currentGeneration == self.generation else { return }
            let edidResult = await readEdid
            guard !Task.isCancelled, currentGeneration == self.generation else { return }
            self.busy = false
            switch streamerResult {
            case .success(let state):
                self.streamerState = state
                self.streamerDraft = NativeVideoSettingsDraft.from(state)
                self.selectedResolution = self.streamerDraft.resolution
                self.selectedVencMode = self.streamerDraft.vencMode
                self.renderVideo()
            case .failure(let error):
                self.streamerState = nil
                self.selectedResolution = nil
                self.selectedVencMode = nil
                self.renderVideoError(error)
            }
            switch edidResult {
            case .success(let load):
                self.edidLoad = load
                self.selectedEdid = nil
                self.renderEdid()
            case .failure(let error):
                self.edidLoad = nil
                self.selectedEdid = nil
                self.renderEdidError(error)
            }
        }
    }

    private func resetVideoControls() {
        lastValidationMessage = nil
        resolutionButton = nil
        vencButton = nil
        videoPresetControl = nil
        fpsField = nil
        bitrateField = nil
        zeroDelaySwitch = nil
        applyStreamerButton = nil
        resolutionOptions = []
    }

    private func renderVideoError(_ error: NativeVideoSettingsError) {
        videoStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        videoMessage.text = error.message
        resetVideoControls()
        if error == .unavailable || error == .noOptions || error == .invalidResponse {
            let web = makeActionButton("打开完整网页版", id: "sessionOpenFullWeb")
            web.configuration?.baseBackgroundColor = ThemePalette.field
            web.configuration?.baseForegroundColor = ThemePalette.text
            web.addAction(UIAction { [weak self] _ in self?.openFullWeb() }, for: .touchUpInside)
            videoStack.addArrangedSubview(web)
        }
    }

    private func renderEdidError(_ error: NativeVideoSettingsError) {
        edidStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        edidMessage.text = error == .stale ? error.message :
            "未能读取当前 EDID，暂时无法更改。请重新读取或打开完整网页版。"
        applyEdidButton = nil
        edidButton = nil
        edidSections = []
        guard error != .stale else { return }
        addEdidWebLink()
    }

    private func addEdidWebLink() {
        let web = makeActionButton("打开完整网页版", id: "sessionOpenFullWebEdid")
        web.configuration?.baseBackgroundColor = ThemePalette.field
        web.configuration?.baseForegroundColor = ThemePalette.text
        web.addAction(UIAction { [weak self] _ in self?.openFullWeb() }, for: .touchUpInside)
        edidStack.addArrangedSubview(web)
    }

    private func renderVideo() {
        videoStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        resetVideoControls()
        guard let state = streamerState else { return }
        guard state.hasAdjustableOptions else {
            videoMessage.text = "设备未提供可调整的视频流选项，可使用完整网页版查看原始设置。"
            let web = makeActionButton("打开完整网页版", id: "sessionOpenFullWeb")
            web.configuration?.baseBackgroundColor = ThemePalette.field
            web.configuration?.baseForegroundColor = ThemePalette.text
            web.addAction(UIAction { [weak self] _ in self?.openFullWeb() }, for: .touchUpInside)
            videoStack.addArrangedSubview(web)
            return
        }
        videoMessage.text = ""
        if state.hasResolutionControl {
            resolutionOptions = state.limits.resolutions
            let button = makeMenuButton(title: selectedResolution ?? "选择分辨率",
                                        id: "sessionResolution", actions: [])
            resolutionButton = button
            rebuildResolutionMenu()
            videoStack.addArrangedSubview(labeled("传输分辨率", control: button))
        }
        addVideoPresets(for: state)
        if state.hasFPSControl {
            let field = makeNumberField(text: selectedValue(state.params.desiredFPS),
                                        placeholder: "\(state.limits.fpsMin ?? 0)–\(state.limits.fpsMax ?? 0)",
                                        id: "sessionFps")
            fpsField = field
            videoStack.addArrangedSubview(labeled("帧率", control: field))
        }
        if state.hasBitrateControl {
            let field = makeNumberField(text: selectedValue(state.params.h264Bitrate),
                                        placeholder: "\(state.limits.bitrateMin ?? 0)–\(state.limits.bitrateMax ?? 0) Kbps",
                                        id: "sessionBitrate")
            bitrateField = field
            videoStack.addArrangedSubview(labeled("码率（Kbps）", control: field))
        }
        if state.hasVencModeControl {
            let button = makeMenuButton(title: vencTitle(selectedVencMode ?? ""),
                                        id: "sessionVencMode", actions: [])
            vencButton = button
            rebuildVencMenu()
            videoStack.addArrangedSubview(labeled("编码模式", control: button))
        }
        if state.hasZeroDelayControl {
            let toggle = UISwitch()
            toggle.onTintColor = ThemePalette.accent
            toggle.isOn = state.params.zeroDelay ?? false
            toggle.accessibilityIdentifier = "sessionZeroDelay"
            toggle.addAction(UIAction { [weak self] _ in self?.updateApplyState() }, for: .valueChanged)
            zeroDelaySwitch = toggle
            videoStack.addArrangedSubview(labeled("最低延迟", control: toggle))
        }
        let note = UILabel()
        note.text = "视频流设置可能影响其他连接。更改后若画面中断，请重新连接。"
        note.font = .systemFont(ofSize: 12)
        note.textColor = ThemePalette.secondaryText
        note.numberOfLines = 0
        videoStack.addArrangedSubview(note)
        let button = makeActionButton("应用更改", id: "sessionApplyStreamer")
        button.addAction(UIAction { [weak self] _ in self?.confirmStreamerApply() }, for: .touchUpInside)
        applyStreamerButton = button
        videoStack.addArrangedSubview(button)
        updateApplyState()
    }

    private func addVideoPresets(for state: NativeVideoStreamerState) {
        let presets = NativeVideoPreset.options(for: state)
        guard let first = presets.first else { return }
        let control = UISegmentedControl(items: presets.map(\.title))
        control.accessibilityIdentifier = "sessionVideoPreset"
        control.accessibilityLabel = "视频流预设"
        control.selectedSegmentTintColor = ThemePalette.accent
        control.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        control.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, let control, !self.busy, self.videoPresetControl === control,
                  presets.indices.contains(control.selectedSegmentIndex) else { return }
            self.view.endEditing(true)
            let preset = presets[control.selectedSegmentIndex]
            if let fps = preset.fps { self.fpsField?.text = String(fps) }
            if let bitrate = preset.bitrate { self.bitrateField?.text = String(bitrate) }
            self.videoMessage.text = ""
            self.updateApplyState()
        }, for: .valueChanged)
        videoPresetControl = control
        let fields = [first.fps == nil ? nil : "帧率", first.bitrate == nil ? nil : "码率"]
            .compactMap { $0 }.joined(separator: "和")
        let hint = UILabel()
        hint.text = "预设仅填写\(fields)，确认「应用更改」后生效。"
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = ThemePalette.secondaryText
        hint.numberOfLines = 0
        videoStack.addArrangedSubview(control)
        videoStack.addArrangedSubview(hint)
        videoStack.setCustomSpacing(4, after: control)
    }

    private func selectedValue(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }

    private func labeled(_ title: String, control: UIView) -> UIView {
        let wrap = UIStackView()
        let stacked = control === edidButton || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        wrap.axis = stacked ? .vertical : .horizontal
        wrap.alignment = stacked ? .fill : .center
        wrap.spacing = stacked ? 4 : 10
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = ThemePalette.secondaryText
        if !stacked {
            label.widthAnchor.constraint(equalToConstant: 88).isActive = true
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        wrap.addArrangedSubview(label)
        if control is UISwitch && !stacked { wrap.addArrangedSubview(UIView()) }
        wrap.addArrangedSubview(control)
        return wrap
    }

    private func makeNumberField(text: String, placeholder: String, id: String) -> UITextField {
        let field = UITextField()
        field.text = text
        field.placeholder = placeholder
        field.keyboardType = .numberPad
        field.textColor = ThemePalette.text
        field.backgroundColor = ThemePalette.field
        field.layer.cornerRadius = 10
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        field.leftViewMode = .always
        field.font = .systemFont(ofSize: 15)
        field.accessibilityIdentifier = id
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(dismissNumberKeyboard))
        ]
        toolbar.sizeToFit()
        field.inputAccessoryView = toolbar
        field.addAction(UIAction { [weak self] _ in
            self?.videoPresetControl?.selectedSegmentIndex = UISegmentedControl.noSegment
            self?.updateApplyState()
        }, for: .editingChanged)
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field else { return }
            DispatchQueue.main.async { self.scrollRectToVisible(field) }
        }, for: .editingDidBegin)
        return field
    }

    @objc private func dismissNumberKeyboard() {
        view.endEditing(true)
    }

    private func scrollRectToVisible(_ field: UITextField) {
        let rect = field.convert(field.bounds, to: scroll).insetBy(dx: 0, dy: -24)
        scroll.scrollRectToVisible(rect, animated: true)
    }

    private func vencTitle(_ value: String) -> String {
        value == "smart" ? "智能" : (value == "normal" ? "普通" : "选择模式")
    }

    private func rebuildResolutionMenu() {
        let actions = resolutionOptions.map { value in
            UIAction(title: value, state: selectedResolution == value ? .on : .off) { [weak self] _ in
                self?.selectedResolution = value
                self?.streamerDraft.resolution = value
                self?.updateStreamerButtonTitles()
                self?.updateApplyState()
            }
        }
        resolutionButton?.menu = UIMenu(children: actions)
    }

    private func rebuildVencMenu() {
        let options = [("smart", "智能"), ("normal", "普通")]
        let actions = options.map { value, title in
            UIAction(title: title, state: selectedVencMode == value ? .on : .off) { [weak self] _ in
                self?.selectedVencMode = value
                self?.streamerDraft.vencMode = value
                self?.updateStreamerButtonTitles()
                self?.updateApplyState()
            }
        }
        vencButton?.menu = UIMenu(children: actions)
    }

    private func updateStreamerButtonTitles() {
        resolutionButton?.configuration?.title = selectedResolution ?? "选择分辨率"
        vencButton?.configuration?.title = vencTitle(selectedVencMode ?? "")
        rebuildResolutionMenu()
        rebuildVencMenu()
    }

    private func currentDraft() -> NativeVideoSettingsDraft {
        var draft = streamerDraft
        draft.resolution = selectedResolution
        draft.vencMode = selectedVencMode
        if let field = fpsField { draft.desiredFPS = Int((field.text ?? "").trimmingCharacters(in: .whitespaces)) }
        if let field = bitrateField {
            draft.h264Bitrate = Int((field.text ?? "").trimmingCharacters(in: .whitespaces))
        }
        if let toggle = zeroDelaySwitch { draft.zeroDelay = toggle.isOn }
        return draft
    }

    private func updateApplyState() {
        guard let state = streamerState, let button = applyStreamerButton else { return }
        do {
            let changed = try NativeVideoSettingsAPI.query(draft: currentDraft(), state: state)
            if lastValidationMessage != nil {
                lastValidationMessage = nil
                videoMessage.text = ""
            }
            button.isEnabled = !busy && !changed.isEmpty
        } catch let error as NativeVideoSettingsError {
            lastValidationMessage = error.message
            videoMessage.text = error.message
            button.isEnabled = false
        } catch {
            button.isEnabled = false
        }
    }

    private func confirmStreamerApply() {
        guard !busy, let state = streamerState else { return }
        let draft = currentDraft()
        let query: [URLQueryItem]
        do {
            query = try NativeVideoSettingsAPI.query(draft: draft, state: state)
        } catch let error as NativeVideoSettingsError {
            videoMessage.text = error.message
            return
        } catch { return }
        guard !query.isEmpty else {
            videoMessage.text = "没有尚未应用的更改。"
            return
        }
        let changes = query.compactMap { item -> String? in
            guard let value = item.value else { return nil }
            switch item.name {
            case "resolution": return "传输分辨率  \(value)"
            case "desired_fps": return "帧率  \(value) fps"
            case "h264_bitrate": return "码率  \(value) Kbps"
            case "venc_mode": return "编码模式  \(vencTitle(value))"
            case "zero_delay": return "最低延迟  \(value == "true" ? "开启" : "关闭")"
            default: return nil
            }
        }
        let alert = UIAlertController(title: "应用视频流更改？",
                                      message: changes.joined(separator: "\n") + "\n\n视频可能短暂中断，其他连接也可能受影响。",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "应用", style: .default) { [weak self] _ in
            self?.applyStreamer(query: query, draft: draft)
        })
        present(alert, animated: true)
    }

    private func applyStreamer(query: [URLQueryItem], draft: NativeVideoSettingsDraft) {
        guard !busy else { return }
        busy = true
        videoMessage.text = "正在应用更改并等待设备确认…"
        operationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.services.applyStreamer(query, draft)
            guard !Task.isCancelled else { return }
            self.busy = false
            switch result {
            case .success(let state):
                self.streamerState = state
                self.streamerDraft = NativeVideoSettingsDraft.from(state)
                self.selectedResolution = self.streamerDraft.resolution
                self.selectedVencMode = self.streamerDraft.vencMode
                self.renderVideo()
                self.videoMessage.text = "更改已由设备确认并重新读取。"
            case .failure(let error):
                self.videoMessage.text = error.message
                self.updateApplyState()
            }
        }
    }

    private func renderEdid() {
        edidStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        edidButton = nil
        applyEdidButton = nil
        guard let load = edidLoad else { return }
        let device = load.presets ?? []
        edidSections = NativeDisplayPresets.sections(device: device)
        let edidPresets = edidSections.flatMap(\.presets)
        let currentNormalized = NativeEdidTools.normalize(load.current)
        selectedEdid = NativeVideoSettingsParser.matchingPreset(currentEDID: load.current, presets: edidPresets)
        let currentText: String
        if load.current.isEmpty {
            currentText = "出厂默认（未写入自定义显示配置）"
        } else if let match = selectedEdid {
            currentText = match.displayTitle
        } else if let normalized = currentNormalized {
            let resolution = NativeEdidTools.resolution(fromNormalized: normalized)
            currentText = "自定义 EDID\(resolution.map { "（\($0)）" } ?? "")"
        } else {
            currentText = "设备已保存的显示配置"
        }
        edidStack.addArrangedSubview(makeInfoRow("当前", currentText))
        let hint: String
        if edidPresets.isEmpty {
            hint = "已读取当前 EDID，设备预设不可用。可粘贴自定义 EDID 或打开完整网页版。"
        } else if load.isCometQ {
            hint = "已识别 Comet Q，最高支持 2K。请确认所选规格与设备兼容。"
        } else if device.isEmpty {
            hint = "设备预设不可用，已列出本地预设。请确认电脑和 KVM 支持所选分辨率和刷新率。"
        } else {
            hint = "优先选择设备预设。使用本地预设前，请确认电脑和 KVM 支持所选规格。"
        }
        edidMessage.text = hint
        let field = makeEdidField(current: currentNormalized, hint: hint)
        if !edidPresets.isEmpty {
            let button = makeMenuButton(title: "", id: "sessionEdidPreset", actions: [])
            edidButton = button
            rebuildEdidMenu(field: field, hint: hint)
            edidStack.addArrangedSubview(labeled("分辨率与刷新率", control: button))
        }
        edidStack.addArrangedSubview(field)
        let apply = makeActionButton("应用显示分辨率", id: "sessionApplyEdid")
        apply.addAction(UIAction { [weak self] _ in self?.confirmEdidApply() }, for: .touchUpInside)
        applyEdidButton = apply
        edidStack.addArrangedSubview(apply)
        let previous = profile.previousEdid
        if let backup = load.recoveryPreset(previous: previous), let resolution = backup.resolution {
            let restore = makeActionButton("恢复上次 EDID · " + resolution, id: "sessionRestoreEdid")
            restore.configuration?.baseBackgroundColor = ThemePalette.field
            restore.configuration?.baseForegroundColor = ThemePalette.text
            restore.addAction(UIAction { [weak self] _ in self?.confirmEdidApply(restoring: backup) }, for: .touchUpInside)
            edidStack.addArrangedSubview(restore)
        } else {
            let reason: String
            if currentNormalized == nil { reason = "当前值为空或无法识别，无法恢复。" }
            else if profile.key == nil { reason = "设备身份未确认，无法恢复。" }
            else if previous == nil { reason = "暂无备份，更改前会保存当前有效值。" }
            else if previous == currentNormalized { reason = "已是备份的配置。" }
            else { reason = "备份的分辨率未知或机型不支持，无法恢复。" }
            edidStack.addArrangedSubview(makeInfoRow("上次 EDID", reason))
        }
        addEdidWebLink()
        updateEdidApplyState()
    }

    private func makeEdidField(current: String?, hint: String) -> UITextField {
        let field = UITextField()
        field.accessibilityIdentifier = "sessionEdidCustom"
        field.accessibilityLabel = "自定义 EDID"
        field.placeholder = "粘贴 128 或 256 字节的十六进制 EDID"
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.borderStyle = .roundedRect
        field.clearButtonMode = .always
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.keyboardType = .asciiCapable
        field.returnKeyType = .done
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        field.addAction(UIAction { [weak field] _ in field?.resignFirstResponder() }, for: .editingDidEndOnExit)
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field else { return }
            DispatchQueue.main.async { self.scrollRectToVisible(field) }
        }, for: .editingDidBegin)
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field, !self.busy else { return }
            let raw = field.text ?? ""
            self.selectedEdid = nil
            if let value = NativeEdidTools.normalize(raw) {
                let name = NativeEdidTools.presetName(value).map { "自定义 EDID · \($0)" } ?? "自定义 EDID"
                let custom = NativeEdidPreset(name: name, edid: value,
                                              resolution: NativeEdidTools.resolution(fromNormalized: value))
                self.selectedEdid = custom
                self.edidMessage.text = value == current
                    ? "与当前 EDID 相同，无需应用。"
                    : (self.edidLoad?.advice(for: custom) ?? name + "。格式校验通过，请确认设备兼容。")
            } else {
                self.edidMessage.text = raw.isEmpty ? hint : "EDID 无效，请检查十六进制内容、长度、扩展块数量和校验和。"
            }
            self.rebuildEdidMenu(field: field, hint: hint)
            self.updateEdidApplyState()
        }, for: .editingChanged)
        return field
    }

    private func rebuildEdidMenu(field: UITextField, hint: String) {
        guard let edidButton, let load = edidLoad else { return }
        edidButton.configuration?.title = selectedEdid?.displayTitle ?? "选择显示分辨率预设"
        let groups = edidSections.map { section in
            let actions = section.presets.map { preset in
                let enabled = load.canApply(preset)
                let title = preset.displayTitle + (enabled ? "" : "（机型不支持）")
                return UIAction(title: title, attributes: enabled ? [] : .disabled,
                                state: selectedEdid?.edid == preset.edid ? .on : .off) { [weak self, weak field] _ in
                    guard let self, let field, !self.busy, enabled else { return }
                    field.resignFirstResponder()
                    field.text = ""
                    self.edidMessage.text = self.edidLoad?.advice(for: preset) ?? hint
                    self.selectedEdid = preset
                    self.rebuildEdidMenu(field: field, hint: hint)
                    self.updateEdidApplyState()
                }
            }
            return UIMenu(title: section.title, options: .displayInline, children: actions)
        }
        edidButton.menu = UIMenu(children: groups)
    }

    private func updateEdidApplyState() {
        guard let button = applyEdidButton, let load = edidLoad else { return }
        let current = NativeEdidTools.normalize(load.current)
        button.isEnabled = !busy && selectedEdid.map { load.canApply($0) && $0.edid != current } == true
    }

    private func confirmEdidApply(restoring backup: NativeEdidPreset? = nil) {
        guard !busy, let load = edidLoad, let preset = backup ?? selectedEdid, load.canApply(preset),
              preset.edid != NativeEdidTools.normalize(load.current) else { return }
        if let backup, backup != load.recoveryPreset(previous: profile.previousEdid) { return }
        let restoring = backup != nil
        let canBackUp = profile.key != nil && NativeEdidTools.resolution(fromNormalized: load.current) != nil
        let message = [preset.displayTitle, load.advice(for: preset),
                       canBackUp ? "写入前会在本机保存这台设备的当前 EDID。" : "当前配置无法备份恢复。",
                       "不兼容的显示配置可能导致黑屏。切换后可能需要重新连接，并在电脑端选择分辨率。"]
            .compactMap { $0 }.joined(separator: "\n\n")
        let alert = UIAlertController(
            title: restoring ? "恢复这台设备的上次 EDID？" : "将 EDID 写入设备？",
            message: message,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: restoring ? "确认恢复" : "确认应用", style: .destructive) { [weak self] _ in
            self?.applyEdid(preset, restoring: restoring)
        })
        present(alert, animated: true)
    }

    private func applyEdid(_ preset: NativeEdidPreset, restoring: Bool) {
        guard !busy, let load = edidLoad, load.canApply(preset),
              preset == (restoring ? load.recoveryPreset(previous: profile.previousEdid) : selectedEdid),
              preset.edid != NativeEdidTools.normalize(load.current) else { return }
        busy = true
        edidMessage.text = "正在应用显示配置并等待设备回读确认…"
        operationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.services.writeConfirmedEdid(preset, displayed: load, restoring: restoring,
                                                                profile: self.profile)
            guard !Task.isCancelled else { return }
            self.busy = false
            switch result {
            case .success(let current):
                self.edidLoad?.current = current
                self.renderEdid()
                self.edidMessage.text = (restoring ? "已恢复上次 EDID，设备回读一致。" : "设备已确认保存 EDID。") +
                    (self.edidLoad?.advice(for: preset) ?? "若画面尺寸未变，请在电脑上选择分辨率。")
            case .failure(let error):
                self.edidMessage.text = error.message
                self.updateEdidApplyState()
            }
        }
    }

    private func openFullWeb() {
        let action = services.openFullWeb
        dismiss(animated: true) { action() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            operationTask?.cancel()
        }
    }
}
