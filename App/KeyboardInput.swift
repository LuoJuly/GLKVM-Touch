import UIKit

// The stream accepts physical key codes. Each inner array is one chord.
enum KeyboardInput {
    static let digits = Array(zip("1234567890", "!@#$%^&*()"))
    static let symbols: [(String, String, String)] = [
        ("\u{60}", "~", "Backquote"), ("-", "_", "Minus"), ("=", "+", "Equal"),
        ("\\", "|", "Backslash"), ("[", "{", "BracketLeft"), ("]", "}", "BracketRight"),
        (";", ":", "Semicolon"), ("'", "\"", "Quote"), (",", "<", "Comma"),
        (".", ">", "Period"), ("/", "?", "Slash")
    ]
    static let modifiers = ["Ctrl": "ControlLeft", "Shift": "ShiftLeft", "Alt": "AltLeft", "Win": "MetaLeft"]
    static let modifierOrder = ["Ctrl", "Alt", "Shift", "Win"]
    static let shortcutGroups: [(String, [String])] = [
        ("字母", Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map { String($0) }),
        ("数字", Array("0123456789").map { String($0) }),
        ("功能键", (1...12).map { "F\($0)" }),
        ("编辑与导航", ["Tab", "Esc", "空格", "退格", "回车", "Ins", "Del", "Home", "End", "PgUp", "PgDn",
                       "←", "↑", "↓", "→", "Prt", "Pau", "Scr", "菜单", "Caps"]),
        ("符号", symbols.map { $0.0 })
    ]
    // Compose physical keys only. Shift is an explicit modifier even for letter keys.
    static func customChord(modifiers selected: Set<String>, key: String?) -> String? {
        guard !selected.isEmpty, selected.isSubset(of: Set(modifierOrder)) else { return nil }
        var labels = modifierOrder.filter { selected.contains($0) }
        if let key {
            guard shortcutGroups.contains(where: { $0.1.contains(key) }) else { return nil }
            labels.append(key)
        }
        return labels.count >= 2 ? labels.joined(separator: "+") : nil
    }

    static func isCustomChord(_ value: String) -> Bool {
        let parts = value.components(separatedBy: "+")
        let key = parts.last.flatMap { modifiers[$0] == nil ? $0 : nil }
        let selected = Set(parts.dropLast(key == nil ? 0 : 1))
        return customChord(modifiers: selected, key: key) == value
    }

    static func phraseChords(_ text: String) -> [[String]]? {
        guard (1...64).contains(text.utf8.count), text.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return committedText(text)
    }

    static let keypadRows = [
        ["Num", "÷", "*", "−"], ["7", "8", "9", "+"], ["4", "5", "6", "退格"],
        ["1", "2", "3", "Tab"], ["0", ".", "确认"]
    ]
    static func keypadCode(_ label: String) -> String? {
        guard keypadRows.contains(where: { $0.contains(label) }) else { return nil }
        if label == "." { return "NumpadDecimal" }
        if label.first?.isNumber == true { return "Numpad" + label }
        return chord(label).first
    }
    private static let special = [
        "Esc":"Escape", "退格":"Backspace", "空格":"Space", "回车":"Enter", "Del":"Delete",
        "↑":"ArrowUp", "←":"ArrowLeft", "↓":"ArrowDown", "→":"ArrowRight",
        "PgUp":"PageUp", "PgDn":"PageDown", "Caps":"CapsLock", "菜单":"ContextMenu",
        "Ins":"Insert", "Prt":"PrintScreen", "Scr":"ScrollLock", "Pau":"Pause",
        "Num":"NumLock", "÷":"NumpadDivide", "*":"NumpadMultiply", "−":"NumpadSubtract",
        "+":"NumpadAdd", "确认":"NumpadEnter"
    ]

    private static let textCodes: [String: [String]] = {
        var result = [" ":["Space"], "\t":["Tab"], "\n":["Enter"], "\r":["Enter"], "\r\n":["Enter"]]
        for ch in "abcdefghijklmnopqrstuvwxyz" {
            let upper = ch.uppercased()
            result[String(ch)] = ["Key" + upper]
            result[upper] = ["ShiftLeft", "Key" + upper]
        }
        for (digit, symbol) in digits {
            let code = "Digit" + String(digit)
            result[String(digit)] = [code]
            result[String(symbol)] = ["ShiftLeft", code]
        }
        for (plain, shifted, code) in symbols {
            result[plain] = [code]
            result[shifted] = ["ShiftLeft", code]
        }
        return result
    }()

    static func chord(_ label: String) -> [String] {
        if let single = special[label] { return [single] }
        return label.split(separator: "+").map {
            let key = String($0)
            return modifiers[key] ?? special[key] ?? textCodes[key]?.last ?? key
        }
    }

    static func committedText(_ text: String) -> [[String]]? {
        var result: [[String]] = []
        for ch in text {
            guard let chord = textCodes[String(ch)] else { return nil }
            result.append(chord)
        }
        return result
    }
}

// Keep UIKit's full input method, including composition and candidate selection.
// Never forward provisional marked text, or retain a history of committed input.
final class SystemKeyField: UITextField, UITextFieldDelegate {
    var onKeys: (([String]) -> Void)?
    var onUnsupported: (() -> Void)?
    private var accepting = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        autocapitalizationType = .none
        autocorrectionType = .no
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        keyboardType = .default
        returnKeyType = .default
        textColor = .clear
        tintColor = .clear
        accessibilityLabel = "远程系统输入法"
        addTarget(self, action: #selector(changed), for: .editingChanged)
    }
    required init?(coder: NSCoder) { fatalError() }

    func beginInput() -> Bool {
        accepting = becomeFirstResponder()
        return accepting
    }

    func endInput() {
        accepting = false
        resignFirstResponder()
        text = ""
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        accepting = false
        text = ""
    }

    @objc private func changed() {
        // Some IMEs finalize the marked range after the change notification.
        DispatchQueue.main.async { [weak self] in self?.flushCommitted() }
    }

    override func unmarkText() {
        super.unmarkText()
        changed()
    }

    private func flushCommitted() {
        guard accepting, isFirstResponder, markedTextRange == nil,
              let committed = text, !committed.isEmpty else { return }
        text = ""
        guard let chords = KeyboardInput.committedText(committed) else {
            onUnsupported?()
            return
        }
        for chord in chords { onKeys?(chord) }
    }

    override func deleteBackward() {
        if accepting && !hasText && markedTextRange == nil { onKeys?(["Backspace"]) }
        else { super.deleteBackward() }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard accepting, markedTextRange == nil else { return false }
        flushCommitted()
        onKeys?(["Enter"])
        return false
    }
}
