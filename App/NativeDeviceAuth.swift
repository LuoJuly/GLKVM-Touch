import Foundation

enum NativeDeviceAuthCategory: String {
    case success
    case twoFactor
    case credentialsRejected
    case rateLimited
    case redirect
    case htmlRelay
    case invalidJSON
    case invalidToken
    case missingToken
    case serverError
    case network
    case cancelled

    var label: String {
        switch self {
        case .success: return "成功"
        case .twoFactor: return "需要两步验证"
        case .credentialsRejected: return "账号或密码被拒绝"
        case .rateLimited: return "请求过于频繁"
        case .redirect: return "重定向被阻止"
        case .htmlRelay: return "中继返回网页而非设备接口"
        case .invalidJSON: return "响应不是有效 JSON"
        case .invalidToken: return "设备令牌无效"
        case .missingToken: return "响应缺少设备令牌"
        case .serverError: return "服务端错误"
        case .network: return "网络不可用"
        case .cancelled: return "已取消"
        }
    }
}

enum NativeBootstrapCategory: String {
    case success
    case redirectFollowed
    case redirectBlocked
    case redirectLimit
    case httpFailure
    case network
    case cancelled

    var label: String {
        switch self {
        case .success: return "成功"
        case .redirectFollowed: return "同源重定向后成功"
        case .redirectBlocked: return "跨源或降级重定向被阻止"
        case .redirectLimit: return "重定向次数过多"
        case .httpFailure: return "网关返回错误状态"
        case .network: return "网络不可用"
        case .cancelled: return "已取消"
        }
    }
}

struct NativeStoredCookie: Equatable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expiresAt: Date?
    let secure: Bool
}

enum NativeSetCookieParser {
    static func headerValues(from response: HTTPURLResponse) -> [String] {
        var values: [String] = []
        for (key, value) in response.allHeaderFields {
            if String(describing: key).lowercased() == "set-cookie" {
                values.append(String(describing: value))
            }
        }
        return values
    }

    static func header(_ name: String, from response: HTTPURLResponse) -> String? {
        for (key, value) in response.allHeaderFields {
            if String(describing: key).lowercased() == name.lowercased() {
                return String(describing: value)
            }
        }
        return nil
    }

    static func authToken(from headers: [String], requestURL: URL? = nil,
                          now: Date = Date()) -> String? {
        for raw in headers {
            if raw.unicodeScalars.contains(where: { $0.value < 0x20 && $0.value != 0x09 }) {
                if raw.lowercased().contains("auth_token=") { return "\u{0}" }
                continue
            }
            for line in splitHeader(raw) {
                guard let cookie = parseCookie(line, requestURL: requestURL, now: now) else { continue }
                guard cookie.name == "auth_token" else { continue }
                if let expires = cookie.expiresAt, expires <= now { return nil }
                if let requestURL {
                    let requestPath = requestURL.path.isEmpty ? "/" : requestURL.path
                    guard pathMatches(cookie.path, requestPath: requestPath) else { return nil }
                }
                return cookie.value
            }
        }
        return nil
    }

    static func pathMatches(_ cookiePath: String, requestPath: String) -> Bool {
        if cookiePath == "/" { return true }
        if requestPath == cookiePath { return true }
        if requestPath.hasPrefix(cookiePath) {
            if cookiePath.hasSuffix("/") { return true }
            let next = requestPath.index(requestPath.startIndex, offsetBy: cookiePath.count)
            return requestPath[next] == "/"
        }
        return false
    }

    static func parse(headers: [String], requestURL: URL, now: Date = Date()) -> [NativeStoredCookie] {
        var result: [NativeStoredCookie] = []
        for raw in headers {
            for line in splitHeader(raw) {
                if let cookie = parseCookie(line, requestURL: requestURL, now: now) {
                    result.append(cookie)
                }
            }
        }
        return result
    }

    private static func splitHeader(_ raw: String) -> [String] {
        if raw.unicodeScalars.contains(where: { $0.value < 0x20 && $0.value != 0x09 }) {
            return []
        }
        var lines: [String] = []
        for line in raw.components(separatedBy: CharacterSet.newlines) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty { continue }
            lines.append(contentsOf: splitCombined(value))
        }
        return lines
    }

    private static func splitCombined(_ line: String) -> [String] {
        var result: [String] = []
        var start = line.startIndex
        var index = line.startIndex
        let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        while index < line.endIndex {
            if line[index] == "," {
                let next = line.index(after: index)
                let remainder = line[next...].drop(while: { $0 == " " || $0 == "\t" })
                if let eq = remainder.firstIndex(of: "=") {
                    let beforeSemi = remainder.firstIndex(of: ";").map { eq < $0 } ?? true
                    if beforeSemi {
                        let token = remainder[..<eq]
                        if !token.isEmpty && token.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
                            result.append(String(line[start..<index]))
                            start = next
                            index = next
                            continue
                        }
                    }
                }
            }
            index = line.index(after: index)
        }
        result.append(String(line[start...]))
        return result.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func parseCookie(_ line: String, requestURL: URL?, now: Date) -> NativeStoredCookie? {
        let parts = line.split(separator: ";", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
        let name = String(first[..<eq]).trimmingCharacters(in: .whitespaces)
        var value = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value.removeFirst()
            value.removeLast()
        }
        guard !name.isEmpty else { return nil }
        if name.unicodeScalars.contains(where: {
            $0.value <= 0x20 || $0.value == 0x7f || $0.value == 0x3b || $0.value == 0x2c
        }) {
            return nil
        }
        guard value.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return nil }
        var path: String?
        var domain: String?
        var expires: Date?
        var maxAge: TimeInterval?
        var secure = false
        for part in parts.dropFirst() {
            guard let split = part.firstIndex(of: "=") else {
                if part.lowercased() == "secure" { secure = true }
                continue
            }
            let key = String(part[..<split]).trimmingCharacters(in: .whitespaces).lowercased()
            let rawValue = String(part[part.index(after: split)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "path":
                if rawValue.hasPrefix("/") { path = rawValue }
            case "domain":
                let normalized = rawValue.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if !normalized.isEmpty { domain = normalized }
            case "max-age":
                if rawValue.isEmpty { maxAge = 0 }
                else if let seconds = TimeInterval(rawValue) { maxAge = seconds }
            case "expires":
                expires = parseDate(rawValue)
            default:
                break
            }
        }
        let requestHost = requestURL?.host?.lowercased() ?? ""
        let cookieDomain = domain ?? requestHost
        if let requestURL {
            let requestScheme = requestURL.scheme?.lowercased() ?? ""
            guard !requestHost.isEmpty, requestScheme == "https" || requestScheme == "wss" else { return nil }
            if cookieDomain != requestHost {
                guard name == "cloud-session",
                      requestHost.hasSuffix("." + cookieDomain),
                      let trusted = URL(string: "https://\(requestHost)"), Cloud.allowed(trusted),
                      let allowedDomain = URL(string: "https://\(cookieDomain)"), Cloud.allowed(allowedDomain) else {
                    return nil
                }
            }
        }
        let cookiePath: String
        if let path {
            cookiePath = path
        } else if let requestURL, !requestURL.path.isEmpty, requestURL.path != "/" {
            let urlPath = requestURL.path
            if let slash = urlPath.lastIndex(of: "/"), slash != urlPath.startIndex {
                cookiePath = String(urlPath[..<slash])
            } else {
                cookiePath = "/"
            }
        } else {
            cookiePath = "/"
        }
        let expiry: Date?
        if let maxAge {
            expiry = now.addingTimeInterval(maxAge)
        } else {
            expiry = expires
        }
        let storedDomain = requestHost.isEmpty ? cookieDomain : requestHost
        return NativeStoredCookie(name: name, value: value, domain: storedDomain,
                                  path: cookiePath, expiresAt: expiry, secure: secure)
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) { return date }
        formatter.dateFormat = "EEEE, dd-MMM-yy HH:mm:ss zzz"
        if let date = formatter.date(from: value) { return date }
        return nil
    }
}

final class NativeCookieJar {
    private let lock = NSLock()
    private var cookies: [NativeStoredCookie] = []
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func absorb(response: HTTPURLResponse, for url: URL) {
        absorb(headers: NativeSetCookieParser.headerValues(from: response), for: url)
    }

    func absorb(headers: [String], for url: URL) {
        let current = now()
        let parsed = NativeSetCookieParser.parse(headers: headers, requestURL: url, now: current)
        lock.lock()
        defer { lock.unlock() }
        cookies.removeAll { cookie in
            if let expires = cookie.expiresAt, expires <= current { return true }
            return false
        }
        for cookie in parsed {
            if cookie.name.lowercased() == "auth_token" { continue }
            cookies.removeAll {
                $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
            }
            if let expires = cookie.expiresAt, expires <= current { continue }
            cookies.append(cookie)
        }
    }

    private func matchingCookies(for url: URL) -> [NativeStoredCookie] {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || scheme == "wss", let host = url.host?.lowercased(), !host.isEmpty else {
            return []
        }
        let requestPath = url.path.isEmpty ? "/" : url.path
        let current = now()
        lock.lock()
        defer { lock.unlock() }
        cookies.removeAll { cookie in
            if let expires = cookie.expiresAt, expires <= current { return true }
            return false
        }
        return cookies.filter { cookie in
            if cookie.name.lowercased() == "auth_token" { return false }
            guard cookie.domain == host else { return false }
            if cookie.secure && scheme != "https" && scheme != "wss" { return false }
            return NativeSetCookieParser.pathMatches(cookie.path, requestPath: requestPath)
        }.sorted { lhs, rhs in
            if lhs.path.count != rhs.path.count { return lhs.path.count > rhs.path.count }
            return lhs.name < rhs.name
        }
    }

    func cookieHeader(for url: URL) -> String? {
        let matched = matchingCookies(for: url)
        guard !matched.isEmpty else { return nil }
        return matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func cookieFlags(for url: URL) -> (routeCookie: Bool, cloudSession: Bool) {
        let matched = matchingCookies(for: url)
        return (matched.contains { $0.name != "cloud-session" },
                matched.contains { $0.name == "cloud-session" })
    }

    func clear() {
        lock.lock()
        cookies.removeAll()
        lock.unlock()
    }
}

protocol NativeDeviceTransport: AnyObject {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func close()
}

extension NativeDeviceTransport {
    func close() {}
}

final class NativeURLSessionTransport: NativeDeviceTransport {
    private let session: URLSession

    init(timeout: TimeInterval = 15) {
        session = NativeHTTP.makeSession(timeout: timeout)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NativeSessionError.invalidResponse
        }
        return (data, http)
    }

    func close() {
        session.invalidateAndCancel()
    }
}

enum NativeRelayBootstrap {
    static let maxRedirects = 3

    static func redirectURL(_ location: String, relativeTo current: URL,
                            endpoint: NativeEndpoint) -> URL? {
        let lower = location.lowercased()
        guard !location.isEmpty, location.utf8.count <= 8192, !location.hasPrefix("//"),
              !location.hasPrefix("#"), !location.contains("\\"), !lower.contains("%5c"),
              !((lower.hasPrefix("http:") || lower.hasPrefix("https:")) && !lower.hasPrefix("https://")),
              location.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return nil }
        guard let target = URL(string: location, relativeTo: current)?.absoluteURL,
              target.scheme?.lowercased() == "https",
              target.host?.lowercased() == endpoint.host,
              (target.port ?? 443) == endpoint.port,
              target.user == nil, target.password == nil,
              !target.absoluteString.contains("\\") else { return nil }
        var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        guard let clean = components?.url, clean.scheme?.lowercased() == "https",
              clean.host?.lowercased() == endpoint.host,
              (clean.port ?? 443) == endpoint.port,
              clean.user == nil, clean.password == nil, clean.fragment == nil,
              !clean.absoluteString.contains("\\") else { return nil }
        return clean
    }
}
