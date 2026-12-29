import XCTest
import UIKit
@testable import GLKVMTouch

final class KeyboardShelfTests: XCTestCase {
    func testShelfRetainsAllPresetsAndOrderingAcrossSaveAndClear() throws {
        var shelf = KeyboardShelf()
        XCTAssertTrue(shelf.valid)
        XCTAssertEqual(shelf.entries.count, 18)
        let first = shelf.entries[0]
        let other = shelf.entries[5]
        let text = KeyboardShelf.Entry.phrase(name: "常用地址", text: "https://example.com/")
        let custom = KeyboardShelf.Entry.chord("Ctrl+Shift+S")
        XCTAssertTrue(shelf.put(custom))
        XCTAssertTrue(shelf.put(text))
        XCTAssertFalse(shelf.put(custom))
        XCTAssertFalse(shelf.put(.chord("Ctrl+C")))
        XCTAssertFalse(shelf.put(.chord("Win+F2"), replacing: first))
        shelf.remove(first)
        XCTAssertTrue(shelf.entries.contains(first))
        shelf.toggleFavorite(other)
        shelf.toggleFavorite(text)
        shelf.move(favorite: true, from: 1, to: 0)
        XCTAssertEqual(shelf.favorites, [text, other])
        shelf.move(favorite: false, from: 1, to: 0)
        XCTAssertEqual(shelf.others.first, first)
        XCTAssertTrue(shelf.put(.chord("Win+F2"), replacing: custom))
        let saved = try JSONEncoder().encode(shelf)
        var loaded = try JSONDecoder().decode(KeyboardShelf.self, from: saved)
        XCTAssertEqual(shelf, loaded)
        loaded.clearPhrases()
        XCTAssertEqual(loaded.favorites, [other])
        XCTAssertFalse(loaded.entries.contains(text))
        XCTAssertTrue(loaded.entries.contains(.chord("Win+F2")))
        loaded.toggleFavorite(other)
        loaded.remove(.chord("Win+F2"))
        XCTAssertTrue(loaded.favorites.isEmpty)
        XCTAssertEqual(loaded.entries.count, 18)
        XCTAssertTrue(loaded.valid)
    }

    func testOnlyWhitelistedPhysicalChordsCanBeSaved() throws {
        let chord = try XCTUnwrap(KeyboardInput.customChord(modifiers: ["Win", "Ctrl", "Shift"], key: "→"))
        XCTAssertEqual(KeyboardInput.chord(chord), ["ControlLeft", "ShiftLeft", "MetaLeft", "ArrowRight"])
        let supported = Set((0...231).compactMap { HIDKeyboard.code(forUsage: $0) })
        for (_, labels) in KeyboardInput.shortcutGroups {
            for key in labels {
                let shortcut = try XCTUnwrap(KeyboardInput.customChord(modifiers: ["Ctrl"], key: key))
                XCTAssertTrue(KeyboardInput.isCustomChord(shortcut), key)
                XCTAssertTrue(Set(KeyboardInput.chord(shortcut)).isSubset(of: supported), key)
            }
        }
        for invalid in ["", "Ctrl", "Ctrl+Ctrl", "Ctrl+Shift+A+B", "Ctrl++A", "Ctrl+foo", "Alt+F13", "a"] {
            XCTAssertFalse(KeyboardInput.isCustomChord(invalid), invalid)
        }
    }

    func testPhraseIsAtomicAndNeverAddsSubmitOrTab() {
        XCTAssertEqual(KeyboardInput.phraseChords("Az+ 9"),
                       [["ShiftLeft", "KeyA"], ["KeyZ"], ["ShiftLeft", "Equal"], ["Space"], ["Digit9"]])
        XCTAssertEqual(KeyboardInput.phraseChords(String(repeating: "x", count: 64))?.count, 64)
        for invalid in ["", "A中", "x\t", "a\r", "b\n", "a\u{7F}", String(repeating: "x", count: 65)] {
            XCTAssertNil(KeyboardInput.phraseChords(invalid))
        }
        var shelf = KeyboardShelf()
        XCTAssertFalse(shelf.put(.phrase(name: "", text: "hello")))
        XCTAssertFalse(shelf.put(.phrase(name: "Ctrl+C", text: "hello")))
        XCTAssertFalse(shelf.put(.phrase(name: "换行", text: "hello\n")))
        XCTAssertEqual(shelf, KeyboardShelf())
    }

    @MainActor
    func testKeypadSendsNumpadUsageOnlyWhenVisibleAndIgnoresLatchedModifier() throws {
        func find(_ id: String, _ view: UIView) -> UIButton? {
            if view.accessibilityIdentifier == id { return view as? UIButton }
            for child in view.subviews {
                if let result = find(id, child) { return result }
            }
            return nil
        }
        for compact in [true, false] {
            let keys = Keys(compact: compact)
            keys.view.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
            var sent: [[String]] = []
            keys.send = { sent.append($0) }
            let shift = compact ? "compactKey-Shift" : "key-Shift"
            try XCTUnwrap(find(shift, keys.view)).sendActions(for: .touchUpInside)
            let zero = try XCTUnwrap(find("keyboardNumpad-0", keys.view))
            zero.sendActions(for: .touchUpInside)
            XCTAssertTrue(sent.isEmpty)
            try XCTUnwrap(find("keyboardTab-3", keys.view)).sendActions(for: .touchUpInside)
            keys.view.layoutIfNeeded()
            XCTAssertFalse(keys.usesSystemInput)
            for (name, code) in [("0", "Numpad0"), ("9", "Numpad9"), (".", "NumpadDecimal"), ("+", "NumpadAdd"),
                                 ("确认", "NumpadEnter"), ("Num", "NumLock"), ("退格", "Backspace")] {
                let key = try XCTUnwrap(find("keyboardNumpad-" + name, keys.view))
                XCTAssertGreaterThan(key.bounds.width, 44)
                key.sendActions(for: .touchUpInside)
                XCTAssertEqual(sent, [[code]])
                sent.removeAll()
            }
            try XCTUnwrap(find("keyboardTab-0", keys.view)).sendActions(for: .touchUpInside)
            zero.sendActions(for: .touchUpInside)
            XCTAssertTrue(sent.isEmpty)
        }
    }
}
