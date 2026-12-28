import Foundation
import Security

enum ChinaCloudError: Error, Equatable {
    case offline
    case network
    case server
    case cancelled
    case sessionExpired
    case captcha
    case rejected(Int)
    case invalidRequest
    case invalidResponse
    case invalidRelay
    case crypto
}

struct ChinaCloudDevice: Equatable, Identifiable {
    let name: String
    let displayStatus: String
    let deviceIp: String
    let model: String
    let mac: String
    let version: String
    var id: String { mac.isEmpty ? name : mac }
    var isOnline: Bool { displayStatus == "001" }
}

enum ChinaCloudLoginResult: Equatable {
    case authenticated(String)
    case twoFactor(pendingToken: String, username: String, email: String)
}

enum ChinaCloudCrypto {
    private static let spki = Data(base64Encoded: "MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBAItoR8lrBZ/ZaJZ3XvvgP8I31ImaTwbEPzPElmIZAasWoAzw3InqMVyeL7rTlFS3TFz3HMKBnrFlr463Bu19Tz0CAwEAAQ==")!
    private static let publicKey: SecKey? = {
        let der = spki.dropFirst(20)
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        return SecKeyCreateWithData(Data(der) as CFData, attrs as CFDictionary, nil)
    }()

    static func encryptData(_ data: Data) throws -> Data {
        guard let key = publicKey else { throw ChinaCloudError.crypto }
        var error: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data as CFData, &error) else {
            throw ChinaCloudError.crypto
        }
        return encrypted as Data
    }

    static func encrypt(_ text: String) throws -> String {
        try encryptData(Data(text.utf8)).base64EncodedString()
    }
}

protocol ChinaCloudTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private final class ChinaCloudNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ChinaCloudURLTransport: ChinaCloudTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.scheme == "https", url.host == "api.glkvm.cn", url.port == nil else {
            throw ChinaCloudError.invalidRequest
        }
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let redirect = ChinaCloudNoRedirect()
        let (data, response) = try await session.data(for: request, delegate: redirect)
        guard let http = response as? HTTPURLResponse else { throw ChinaCloudError.invalidResponse }
        return (data, http)
    }
}

enum ChinaCloudDeviceID {
    static func current(_ defaults: UserDefaults = .standard) -> String {
        let key = "chinaCloudDeviceId"
        if let saved = defaults.string(forKey: key), saved.utf8.count == 32,
           saved.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }) { return saved }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(id, forKey: key)
        return id
    }
}

struct ChinaCloudClient {
    var transport: ChinaCloudTransport
    var token: String
    var deviceId: String
    var now: () -> Date

    init(transport: ChinaCloudTransport = ChinaCloudURLTransport(), token: String = "",
         deviceId: String = ChinaCloudDeviceID.current(), now: @escaping () -> Date = Date.init) {
        self.transport = transport
        self.token = token
        self.deviceId = deviceId
        self.now = now
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [],
                         body: [String: Any]? = nil, version: Bool = false) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.glkvm.cn"
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url, url.scheme == "https", url.host == "api.glkvm.cn", url.port == nil else {
            throw ChinaCloudError.invalidRequest
        }
        let millis = Int64((now().timeIntervalSince1970 * 1000).rounded(.down))
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue(token, forHTTPHeaderField: "token")
        req.setValue(try ChinaCloudCrypto.encrypt(String(millis)), forHTTPHeaderField: "signature")
        if version { req.setValue("1.8.2", forHTTPHeaderField: "version") }
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else {
                throw ChinaCloudError.invalidRequest
            }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
        }
        return req
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        do {
            try Task.checkCancellation()
            let (data, response) = try await transport.send(request)
            try Task.checkCancellation()
            if response.statusCode == 401 { throw ChinaCloudError.sessionExpired }
            guard (200..<300).contains(response.statusCode) else { throw ChinaCloudError.server }
            return data
        } catch let error as ChinaCloudError {
            throw error
        } catch is CancellationError {
            throw ChinaCloudError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw ChinaCloudError.cancelled
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                throw ChinaCloudError.offline
            default: throw ChinaCloudError.network
            }
        } catch {
            throw ChinaCloudError.network
        }
    }

    private func envelope(_ data: Data) throws -> (code: Int, info: Any?, msg: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let code = (root["code"] as? NSNumber)?.intValue else { throw ChinaCloudError.invalidResponse }
        return (code, root["info"], root["msg"] as? String)
    }

    private func failure(_ code: Int) -> ChinaCloudError? {
        switch code {
        case 0: return nil
        case 10000002, -1002, -1010, -1011: return .sessionExpired
        case 10000007: return .captcha
        default: return .rejected(code)
        }
    }

    private func token(from info: Any?) -> String? {
        if let value = info as? String { return value.isEmpty ? nil : value }
        if let object = info as? [String: Any], let value = object["token"] as? String {
            return value.isEmpty ? nil : value
        }
        return nil
    }

    func login(name: String, password: String) async throws -> ChinaCloudLoginResult {
        let account = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else { throw ChinaCloudError.invalidRequest }
        let body: [String: Any] = [
            "name": account,
            "password": try ChinaCloudCrypto.encrypt(password),
            "loginType": "kvmWeb",
            "deviceId": deviceId,
            "businessType": "kvm",
            "deviceType": "web",
            "osType": "ios",
            "appId": 3
        ]
        let req = try request("POST", "/cloud-basic/cloud/v4/auth/login", body: body, version: true)
        let env = try envelope(try await perform(req))
        if env.code == -2010 {
            guard let pending = token(from: env.info) else { throw ChinaCloudError.invalidResponse }
            let meta = Self.jsonObject(env.msg)
            return .twoFactor(pendingToken: pending,
                              username: meta["username"] as? String ?? "",
                              email: meta["email"] as? String ?? "")
        }
        if let error = failure(env.code) { throw error }
        guard let result = token(from: env.info) else { throw ChinaCloudError.invalidResponse }
        return .authenticated(result)
    }

    func verifyOTP(pendingToken: String, code: String) async throws -> String {
        let digits = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pendingToken.isEmpty, digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw ChinaCloudError.invalidRequest
        }
        let body: [String: Any] = ["token": pendingToken, "code": digits, "flag": false, "loginDevice": "kvmWeb"]
        let req = try request("POST", "/cloud-basic/cloud/v2/user/check", body: body)
        let env = try envelope(try await perform(req))
        if let error = failure(env.code) { throw error }
        guard let result = token(from: env.info) else { throw ChinaCloudError.invalidResponse }
        return result
    }

    func devices() async throws -> [ChinaCloudDevice] {
        let req = try request("GET", "/sdwan/web-kvm/device",
                              query: [URLQueryItem(name: "searchText", value: ""),
                                      URLQueryItem(name: "sort", value: "deviceBindTime:desc")])
        let env = try envelope(try await perform(req))
        if let error = failure(env.code) { throw error }
        let rows: [Any]
        if let list = env.info as? [Any] { rows = list }
        else if let object = env.info as? [String: Any] {
            if let list = object["list"] as? [Any] { rows = list }
            else if let records = object["records"] as? [Any] { rows = records }
            else { throw ChinaCloudError.invalidResponse }
        } else if env.info == nil || env.info is NSNull { rows = [] }
        else { throw ChinaCloudError.invalidResponse }
        let devices = rows.compactMap(Self.device)
        if !rows.isEmpty && devices.isEmpty { throw ChinaCloudError.invalidResponse }
        return devices
    }

    func access(mac: String) async throws -> URL {
        let value = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ChinaCloudError.invalidRequest }
        let req = try request("GET", "/sdwan/web-kvm/device/access",
                              query: [URLQueryItem(name: "mac", value: value)])
        let env = try envelope(try await perform(req))
        if let error = failure(env.code) { throw error }
        guard let object = env.info as? [String: Any], let raw = object["url"] as? String,
              let url = URL(string: raw), Cloud.allowed(url) else { throw ChinaCloudError.invalidRelay }
        return url
    }

    private static func jsonObject(_ text: String?) -> [String: Any] {
        guard let text, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private static func device(_ item: Any) -> ChinaCloudDevice? {
        guard let d = item as? [String: Any] else { return nil }
        func str(_ keys: String...) -> String {
            for key in keys {
                if let value = d[key] as? String, !value.isEmpty { return value }
                if let value = d[key] as? NSNumber { return value.stringValue }
            }
            return ""
        }
        let name = str("deviceName", "name")
        let mac = str("mac")
        guard !name.isEmpty || !mac.isEmpty else { return nil }
        return ChinaCloudDevice(name: name, displayStatus: str("displayStatus"),
                                deviceIp: str("deviceIp"), model: str("model"),
                                mac: mac, version: str("version"))
    }
}
