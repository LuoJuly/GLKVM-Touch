import Foundation
import Security

struct CloudSession: Codable, Equatable {
    let account: String
    let token: String
}

enum CloudSessionError: Error, Equatable {
    case keychain(OSStatus)
}

protocol CloudSessionStore {
    func load() throws -> CloudSession?
    func save(_ session: CloudSession) throws
    func clear() throws
}

struct KeychainCloudSessionStore: CloudSessionStore {
    private let service = "io.github.luojuly.GLKVMTouch.cloud"
    private let account = "session"

    func load() throws -> CloudSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CloudSessionError.keychain(status)
        }
        guard let session = try? JSONDecoder().decode(CloudSession.self, from: data),
              !session.token.isEmpty, !session.account.isEmpty else {
            throw CloudSessionError.keychain(errSecDecode)
        }
        return session
    }

    func save(_ session: CloudSession) throws {
        let data = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let update = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw CloudSessionError.keychain(update) }
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw CloudSessionError.keychain(added) }
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CloudSessionError.keychain(status)
        }
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
