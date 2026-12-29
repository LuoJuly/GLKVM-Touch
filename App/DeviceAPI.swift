import Foundation

typealias DeviceInfo = [String: Any]

struct DeviceHID {
    let active: String?
    let available: [String]
    let relative: Bool
    let jiggler: Bool?

    init(_ info: DeviceInfo) {
        let mouse = info["mouse"] as? DeviceInfo
        let output = mouse?["outputs"] as? DeviceInfo
        active = output?["active"] as? String
        available = output?["available"] as? [String] ?? []
        relative = ["usb_rel", "relative", "ps2"].contains(active ?? "") ||
            (active == nil && mouse?["absolute"] as? Bool == false)
        let state = info["jiggler"] as? DeviceInfo
        jiggler = state?["enabled"] as? Bool == true ? state?["active"] as? Bool : nil
    }

    func target(_ useRelative: Bool) -> String? {
        (useRelative ? ["usb_rel", "relative"] : ["usb", "absolute"]).first { available.contains($0) }
    }
}

enum DeviceEndpoint: String {
    case hid = "/api/hid", mouse = "/api/hid/set_params", typing = "/api/hid/print"
    case atx = "/api/atx", power = "/api/atx/click"
    case wol = "/api/wol/list", wake = "/api/wol/wake"
    case finger = "/api/fingerbot/exist", press = "/api/fingerbot/click"
    case media = "/api/msd", select = "/api/msd/set_params", connect = "/api/msd/set_connected"
    case upload = "/api/msd/write", download = "/api/msd/read", remove = "/api/msd/remove"

    var method: String {
        switch self {
        case .hid, .atx, .wol, .finger, .press, .media, .download: return "GET"
        default: return "POST"
        }
    }

    static func mac(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased().replacingOccurrences(of: "-", with: ":")
        guard value.range(of: #"^([0-9A-F]{2}:){5}[0-9A-F]{2}$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    static func canAttachDisc(_ state: DeviceInfo) -> Bool {
        guard let drive = state["drive"] as? DeviceInfo else { return false }
        return state["enabled"] as? Bool == true && state["online"] as? Bool != false &&
            state["busy"] as? Bool != true && drive["connected"] as? Bool == false
    }

    static func matchesReadOnlyDrive(_ state: DeviceInfo, name: String, iso: Bool, connected: Bool) -> Bool {
        matchesDrive(state, name: name, iso: iso, writable: false, connected: connected)
    }

    static func matchesDrive(_ state: DeviceInfo, name: String, iso: Bool, writable: Bool, connected: Bool) -> Bool {
        guard let drive = state["drive"] as? DeviceInfo else { return false }
        return drive["connected"] as? Bool == connected && drive["rw"] as? Bool == writable &&
            drive["cdrom"] as? Bool == iso && (drive["image"] as? DeviceInfo)?["name"] as? String == name
    }

    static func images(_ state: DeviceInfo) -> DeviceInfo? {
        (state["storage"] as? DeviceInfo)?["images"] as? DeviceInfo
    }

    static func canUseTemporary(_ state: DeviceInfo, name: String, size: Int) -> Bool {
        guard canAttachDisc(state), state["online"] as? Bool == true, state["busy"] as? Bool == false,
              let file = images(state)?[name] as? DeviceInfo else { return false }
        return file["size"] as? Int == size && file["complete"] as? Bool == true
    }

    static func canRemoveTemporary(_ state: DeviceInfo, name: String, size: Int) -> Bool {
        guard canUseTemporary(state, name: name, size: size),
              let drive = state["drive"] as? DeviceInfo, let image = drive["image"] as? DeviceInfo,
              image["name"] as? String == name, image["in_storage"] as? Bool == true,
              image["removable"] as? Bool == true else { return false }
        return true
    }

    static func validImage(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 255 && !name.contains("\\") &&
        !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } &&
        name.components(separatedBy: "/").allSatisfy { !["", ".", ".."].contains($0) }
    }

    static func result(_ data: Data, _ status: Int) throws -> DeviceInfo {
        guard (200..<300).contains(status),
              let root = try JSONSerialization.jsonObject(with: data) as? DeviceInfo,
              root["ok"] as? Bool == true else { throw NativeSessionError.invalidResponse }
        return root["result"] as? DeviceInfo ?? [:]
    }
}

extension NativeKVMDClient {
    func deviceInfo(_ api: DeviceEndpoint, _ params: [String: String] = [:],
                    text: String? = nil) async throws -> DeviceInfo {
        try Task.checkCancellation()
        let response = try await authenticatedAPI(method: api.method, path: api.rawValue,
            query: params.map { URLQueryItem(name: $0.key, value: $0.value) },
            body: text.map { Data($0.utf8) }, contentType: text == nil ? nil : "text/plain; charset=utf-8",
            timeout: api == .typing ? 60 : 15)
        try Task.checkCancellation()
        return try DeviceEndpoint.result(response.data, response.statusCode)
    }

    // Stream to/from disk. Redirects are refused even for uploads and signed relay URLs.
    func transferImage(_ name: String, upload: URL? = nil,
                       progress: (@MainActor @Sendable (Int64, Int64) -> Void)? = nil) async throws -> URL? {
        guard DeviceEndpoint.validImage(name), let token else { throw NativeSessionError.invalidResponse }
        let api: DeviceEndpoint = upload == nil ? .download : .upload
        var query = [URLQueryItem(name: "image", value: name)]
        if upload != nil { query.append(URLQueryItem(name: "remove_incomplete", value: "1")) }
        guard let url = endpoint.httpURL(path: api.rawValue, query: query) else { throw NativeSessionError.invalidOrigin }
        let session = NativeHTTP.makeSession(timeout: 3600)
        // This session contains one transfer. Sample its counters without replacing the
        // no-redirect delegate or interfering with URLSession's async cancellation.
        let monitor = Task {
            guard let progress else { return }
            while !Task.isCancelled {
                session.getAllTasks { tasks in
                    guard let task = tasks.first else { return }
                    let done = upload == nil ? task.countOfBytesReceived : task.countOfBytesSent
                    let total = upload == nil ? task.countOfBytesExpectedToReceive : task.countOfBytesExpectedToSend
                    Task { @MainActor in progress(done, total) }
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        defer { monitor.cancel(); session.invalidateAndCancel() }
        var request = NativeHTTP.request(url: url, method: api.method, token: token,
            contentType: upload == nil ? nil : "application/octet-stream", accept: "*/*",
            timeout: 3600, routingCookie: routingCookie(for: url))
        try Task.checkCancellation()
        if let upload {
            let access = upload.startAccessingSecurityScopedResource()
            defer { if access { upload.stopAccessingSecurityScopedResource() } }
            guard let length = try upload.resourceValues(forKeys: [.fileSizeKey]).fileSize, length > 0 else {
                throw NativeSessionError.invalidResponse
            }
            request.setValue(String(length), forHTTPHeaderField: "Content-Length")
            let (data, response) = try await session.upload(for: request, fromFile: upload)
            if (response as? HTTPURLResponse)?.statusCode == 507 { throw CocoaError(.fileWriteOutOfSpace) }
            let result = try DeviceEndpoint.result(data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            if let written = (result["image"] as? DeviceInfo)?["written"] as? Int, written != length { throw NativeSessionError.invalidResponse }
            return nil
        }
        let (temporary, response) = try await session.download(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType != "application/json", http.mimeType != "text/html" else {
            throw NativeSessionError.invalidResponse
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let target = directory.appendingPathComponent((name as NSString).lastPathComponent)
        do {
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return target
    }
}
