import XCTest
import UIKit
@testable import GLKVMTouch

@MainActor
final class KeyboardShortcutTests: XCTestCase {
    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for child in view.subviews {
            if let match = find(id, in: child) { return match }
        }
        return nil
    }

    func testShortcutsSendOneChordAndReleaseInReverse() throws {
        let keys = Keys(compact: true)
        var sent: [[String]] = []
        keys.send = { sent.append($0) }
        func button(_ id: String) throws -> UIButton {
            try XCTUnwrap(find(id, in: keys.view) as? UIButton)
        }
        let shift = try button("compactKey-Shift")
        shift.sendActions(for: .touchUpInside)
        try button("keyboardTab-1").sendActions(for: .touchUpInside)
        shift.sendActions(for: .touchUpInside) // stale event from the hidden PC tab
        var mapper = NativeHIDMapper()
        for (chord, codes) in [
            ("Ctrl+Shift+Esc", ["ControlLeft", "ShiftLeft", "Escape"]),
            ("Win+R", ["MetaLeft", "KeyR"]), ("Win+E", ["MetaLeft", "KeyE"]),
            ("Ctrl+F", ["ControlLeft", "KeyF"]), ("Ctrl+Alt+Del", ["ControlLeft", "AltLeft", "Delete"])
        ] {
            let key = try button("compactKey-" + chord)
            key.sendActions(for: .touchDown)
            key.sendActions(for: .touchCancel)
            XCTAssertTrue(sent.isEmpty)
            key.sendActions(for: .touchUpInside)
            XCTAssertEqual(sent, [codes])
            let down = codes.map { NativeHIDEvent.key(code: $0, down: true) }
            let up = codes.reversed().map { NativeHIDEvent.key(code: $0, down: false) }
            XCTAssertEqual(mapper.handle(Command(op: "keys", codes: try XCTUnwrap(sent.first))), down + up)
            sent.removeAll()
        }
        try button("keyboardTab-0").sendActions(for: .touchUpInside)
        try button("compactKey-Alt+F4").sendActions(for: .touchUpInside)
        XCTAssertTrue(sent.isEmpty)
    }

    func testAllShortcutKeysHaveReadablePurposeAndTouchTargetsAfterRotation() throws {
        let keys = Keys(compact: true)
        let tab = try XCTUnwrap(find("keyboardTab-1", in: keys.view) as? UIButton)
        tab.sendActions(for: .touchUpInside)
        let grid = try XCTUnwrap(find("keyboardShortcuts", in: keys.view) as? UIScrollView)
        let buttons = grid.subviews.compactMap { $0 as? KeyboardPressButton }
        XCTAssertEqual(buttons.count, 18)
        XCTAssertEqual(Set(buttons.compactMap { $0.accessibilityIdentifier }).count, buttons.count)
        XCTAssertEqual(buttons.map { $0.currentTitle ?? "" }, [
            "Ctrl+C", "Ctrl+V", "Ctrl+X", "Ctrl+A", "Ctrl+Z", "Ctrl+S",
            "Alt+F4", "Ctrl+W", "Win+D", "Win+Tab", "Win+P", "Alt+Shift",
            "Alt+Tab", "Ctrl+Alt+Del", "Ctrl+F", "Ctrl+Shift+Esc", "Win+R", "Win+E"
        ])
        for size in [CGSize(width: 320, height: 204), CGSize(width: 800, height: 218)] {
            keys.view.frame = CGRect(origin: .zero, size: size)
            keys.view.layoutIfNeeded()
            XCTAssertEqual(grid.bounds.width, grid.contentSize.width, accuracy: 1)
            if size.width == 320 {
                XCTAssertGreaterThan(grid.contentSize.height, grid.bounds.height)
                XCTAssertTrue(buttons.allSatisfy {
                    $0.frame.minY >= grid.bounds.height - 0.5 || $0.frame.maxY <= grid.bounds.height + 0.5
                })
            }
            for (i, button) in buttons.enumerated() {
                XCTAssertEqual(button.titleLabel?.numberOfLines, 1)
                XCTAssertTrue(button.accessibilityLabel?.contains("，") == true)
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                XCTAssertGreaterThanOrEqual(button.bounds.width, 90)
                XCTAssertLessThanOrEqual(button.frame.maxY, grid.contentSize.height + 0.5)
                XCTAssertFalse(buttons.prefix(i).contains { $0.frame.intersects(button.frame) })
            }
        }
    }
}
