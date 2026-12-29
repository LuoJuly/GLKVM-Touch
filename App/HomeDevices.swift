import UIKit

/// Use the same per-account, per-device identity as the session preferences.
extension RemotePreferences {
    var pinnedDevice: Bool { key != nil && defaults.bool(forKey: scoped("homePinned")) }
    var lastConnection: Date? {
        guard key != nil else { return nil }
        return defaults.object(forKey: scoped("homeConnected")) as? Date
    }
    var lastConnectionText: String? {
        guard let date = lastConnection else { return nil }
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = calendar.isDateInToday(date) ? "今天 HH:mm" :
            calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? "MM/dd HH:mm" : "yyyy/MM/dd HH:mm"
        return "上次连接 " + formatter.string(from: date)
    }
    func recordConnection(at date: Date = Date()) {
        guard key != nil else { return }
        set(date, "homeConnected")
    }
    func toggleDevicePin() {
        guard key != nil else { return }
        set(!pinnedDevice, "homePinned")
    }
    func forgetHomeEntry() {
        guard key != nil else { return }
        set(nil, "homePinned")
        set(nil, "homeConnected")
    }

    @MainActor
    func pinButton(name: String, identifier: String, onChange: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = identifier
        let pinned = pinnedDevice
        button.accessibilityLabel = (pinned ? "取消收藏 " : "收藏置顶 ") + name
        button.accessibilityTraits = pinned ? [.button, .selected] : .button
        button.setImage(UIImage(systemName: pinned ? "star.fill" : "star"), for: .normal)
        button.tintColor = pinned ? .systemOrange : ThemePalette.secondaryText
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.addAction(UIAction { _ in
            self.toggleDevicePin()
            onChange()
        }, for: .touchUpInside)
        return button
    }
}

enum SavedDeviceStatus: String {
    case reachable = "可达"
    case unreachable = "暂不可达"
    case untrusted = "证书未通过"
    case unknown = "状态未知"

    static func classify(_ error: Error) -> Self {
        switch (error as? URLError)?.code {
        case .userAuthenticationRequired: return .reachable
        case .cannotFindHost, .cannotConnectToHost, .timedOut, .networkConnectionLost:
            return .unreachable
        case .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .serverCertificateUntrusted:
            return .untrusted
        default: return .unknown
        }
    }
}

/// A one-shot check of the saved HTTPS origins. A response, even 401 or 405,
/// indicates reachability only. Never follow a redirect or respond with credentials.
final class SavedDeviceProbe: NSObject, URLSessionTaskDelegate {
    static func request(for record: LocalSession) -> URLRequest? {
        guard let url = Cloud.localURL(record.address), url.scheme == "https" else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        return request
    }

    static func check(_ records: [LocalSession]) async -> [String: SavedDeviceStatus] {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 5
        let session = URLSession(configuration: config, delegate: SavedDeviceProbe(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var statuses: [String: SavedDeviceStatus] = [:]
        var remaining = records.compactMap { request(for: $0) }.makeIterator()
        await withTaskGroup(of: (String, SavedDeviceStatus).self) { group in
            for _ in 0..<4 {
                guard !Task.isCancelled, let next = remaining.next() else { break }
                group.addTask { await check(next, session: session) }
            }
            for await (name, result) in group {
                guard !Task.isCancelled else { group.cancelAll(); break }
                statuses[name] = result
                if let next = remaining.next() {
                    group.addTask { await check(next, session: session) }
                }
            }
        }
        return statuses
    }

    private static func check(_ request: URLRequest, session: URLSession) async -> (String, SavedDeviceStatus) {
        guard let url = request.url, !Task.isCancelled else { return ("", .unknown) }
        let name = LocalSession.endpoint(url)
        do {
            let (_, response) = try await session.data(for: request)
            return (name, response is HTTPURLResponse ? .reachable : .unknown)
        } catch { return (name, .classify(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }
}
