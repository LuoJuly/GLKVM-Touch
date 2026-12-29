import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class KeyboardAlternateTests: XCTestCase {
    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for child in view.subviews {
            if let match = find(id, in: child) { return match }
        }
        return nil
    }

    private func control(_ id: String, in keys: Keys) throws -> UIButton {
        try XCTUnwrap(find(id, in: keys.view) as? UIButton, id)
    }

    private func hold(_ button: UIButton, preview: String) async throws {
        let primary = button.currentTitle
        button.sendActions(for: .touchDown)
        XCTAssertEqual(button.currentTitle, primary)
        for _ in 0..<40 {
            if button.currentTitle == preview { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(button.currentTitle, preview)
    }

    func testDigitsAndSymbolsPreviewThenSendOnePhysicalChord() async throws {
        for compact in [true, false] {
            let keys = Keys(compact: compact)
            keys.view.frame = CGRect(x: 0, y: 0, width: 390, height: compact ? 300 : 600)
            keys.view.layoutIfNeeded()
            var sent: [[String]] = []
            keys.send = { sent.append($0) }
            let prefix = compact ? "compactKey-" : "key-"
            let pager = try XCTUnwrap(find("pcKeyPager", in: keys.view) as? UIScrollView)
            for (label, preview, code) in [("8", "*", "Digit8"), ("=", "+", "Equal")] {
                if label == "=" { pager.contentOffset = CGPoint(x: pager.bounds.width, y: 0) }
                let button = try control(prefix + label, in: keys)
                try await hold(button, preview: preview)
                XCTAssertTrue(sent.isEmpty)
                button.sendActions(for: .touchUpInside)
                XCTAssertEqual(button.currentTitle, label)
                button.sendActions(for: .touchDown)
                button.sendActions(for: .touchUpInside)
                XCTAssertEqual(sent, [["ShiftLeft", code], [code]])
                sent.removeAll()
            }
        }
    }

    func testAlternateMergesAndConsumesLatchedModifiers() async throws {
        let keys = Keys(compact: true)
        keys.view.layoutIfNeeded()
        var sent: [[String]] = []
        keys.send = { sent.append($0) }
        try control("compactKey-Ctrl", in: keys).sendActions(for: .touchUpInside)
        try control("compactKey-Shift", in: keys).sendActions(for: .touchUpInside)
        let digit = try control("compactKey-1", in: keys)
        try await hold(digit, preview: "!")
        XCTAssertTrue(sent.isEmpty)
        digit.sendActions(for: .touchUpInside)
        digit.sendActions(for: .touchDown)
        digit.sendActions(for: .touchUpInside)
        XCTAssertEqual(sent, [["ControlLeft", "ShiftLeft", "Digit1"], ["Digit1"]])
    }

    func testInterruptedHoldsRestoreTitleAndSendNothing() async throws {
        let keys = Keys(compact: true)
        keys.view.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
        keys.view.layoutIfNeeded()
        keys.send = { XCTFail("Unexpected chord \($0)") }
        let digit = try control("compactKey-2", in: keys)
        for event in [UIControl.Event.touchDragExit, .touchUpOutside, .touchCancel] {
            try await hold(digit, preview: "@")
            digit.sendActions(for: event)
            XCTAssertEqual(digit.currentTitle, "2")
            if event == .touchDragExit { digit.sendActions(for: .touchUpInside) }
        }
        let pager = try XCTUnwrap(find("pcKeyPager", in: keys.view) as? UIScrollView)
        try await hold(digit, preview: "@")
        pager.contentOffset = CGPoint(x: pager.bounds.width, y: 0)
        XCTAssertEqual(digit.currentTitle, "2")
        digit.sendActions(for: .touchUpInside)
        let symbol = try control("compactKey-/", in: keys)
        try await hold(symbol, preview: "?")
        try control("keyboardTab-1", in: keys).sendActions(for: .touchUpInside)
        XCTAssertEqual(symbol.currentTitle, "/")
        try control("keyboardTab-0", in: keys).sendActions(for: .touchUpInside)
        symbol.sendActions(for: .touchUpInside)
        symbol.sendActions(for: .touchDown)
        keys.notifyClosed()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(symbol.currentTitle, "/")
    }
}
