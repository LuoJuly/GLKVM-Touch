import Foundation
import Security

/// Only entries deliberately added in the editor are retained. No typing history.
struct KeyboardShelf: Codable, Equatable {
    static let builtIns: [(title: String, chord: String)] = [
        ("复制", "Ctrl+C"), ("粘贴", "Ctrl+V"), ("剪切", "Ctrl+X"),
        ("全选", "Ctrl+A"), ("撤销", "Ctrl+Z"), ("保存", "Ctrl+S"),
        ("关闭窗口", "Alt+F4"), ("关闭标签页", "Ctrl+W"), ("显示桌面", "Win+D"),
        ("任务视图", "Win+Tab"), ("投影", "Win+P"), ("切换输入语言", "Alt+Shift"),
        ("切换窗口", "Alt+Tab"), ("安全选项", "Ctrl+Alt+Del"), ("查找", "Ctrl+F"),
        ("任务管理器", "Ctrl+Shift+Esc"), ("运行", "Win+R"), ("文件资源管理器", "Win+E")
    ]

    enum Entry: Codable, Equatable {
        case chord(String)
        case phrase(name: String, text: String)

        var title: String {
            switch self {
            case .chord(let value): return value
            case .phrase(let name, _): return name
            }
        }

        var purpose: String? {
            guard case .chord(let chord) = self else { return nil }
            return KeyboardShelf.builtIns.first { $0.chord == chord }?.title
        }

        var isPhrase: Bool {
            if case .phrase = self { return true }
            return false
        }

        var valid: Bool {
            switch self {
            case .chord(let value): return KeyboardInput.isCustomChord(value)
            case .phrase(let name, let text):
                return (1...10).contains(name.count) && name.utf8.count <= 80 &&
                    name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    name.rangeOfCharacter(from: .controlCharacters) == nil &&
                    KeyboardInput.phraseChords(text) != nil
            }
        }
    }

    private(set) var favorites: [Entry] = []
    private(set) var others: [Entry] = KeyboardShelf.builtIns.map { Entry.chord($0.chord) }
    var entries: [Entry] { favorites + others }
    var valid: Bool {
        let names = Set(entries.map(\.title))
        return entries.count <= Self.builtIns.count + 32 && names.count == entries.count &&
            entries.allSatisfy(\.valid) && entries.filter { $0.purpose != nil }.count == Self.builtIns.count
    }

    mutating func put(_ entry: Entry, replacing original: Entry? = nil) -> Bool {
        var draft = self
        if let original {
            guard original.purpose == nil else { return false }
            if let index = favorites.firstIndex(of: original) { draft.favorites[index] = entry }
            else if let index = others.firstIndex(of: original) { draft.others[index] = entry }
            else { return false }
        } else {
            draft.others.insert(entry, at: 0)
        }
        guard draft.valid else { return false }
        self = draft
        return true
    }

    mutating func remove(_ entry: Entry) {
        guard entry.purpose == nil else { return }
        favorites.removeAll { $0 == entry }
        others.removeAll { $0 == entry }
    }

    mutating func toggleFavorite(_ entry: Entry) {
        if let index = favorites.firstIndex(of: entry) {
            others.insert(favorites.remove(at: index), at: 0)
        } else if let index = others.firstIndex(of: entry) {
            favorites.append(others.remove(at: index))
        }
    }

    mutating func move(favorite: Bool, from: Int, to: Int) {
        var group = favorite ? favorites : others
        guard group.indices.contains(from), group.indices.contains(to) else { return }
        let entry = group.remove(at: from)
        group.insert(entry, at: to)
        if favorite { favorites = group } else { others = group }
    }

    mutating func clearPhrases() {
        favorites.removeAll { $0.isPhrase }
        others.removeAll { $0.isPhrase }
    }
}

// Keep both the contents and titles out of defaults, synchronization, device backups and logs.
enum KeyboardShelfStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.luojuly.GLKVMTouch.keyboard",
         kSecAttrAccount as String: "shortcuts-v1",
         kSecAttrSynchronizable as String: false]
    }

    static func read() throws -> KeyboardShelf {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { return KeyboardShelf() }
        guard status == errSecSuccess, let data = value as? Data,
              let shelf = try? JSONDecoder().decode(KeyboardShelf.self, from: data), shelf.valid
        else { throw CredentialStoreError.keychain(status == errSecSuccess ? errSecDecode : status) }
        return shelf
    }

    static func write(_ shelf: KeyboardShelf) throws {
        guard shelf.valid else { throw CredentialStoreError.keychain(errSecParam) }
        if shelf == KeyboardShelf() {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw CredentialStoreError.keychain(status)
            }
            return
        }
        let data = try JSONEncoder().encode(shelf)
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
    }
}
