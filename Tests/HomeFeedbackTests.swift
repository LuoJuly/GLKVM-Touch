import UIKit
import XCTest
@testable import GLKVMTouch

@MainActor
final class HomeFeedbackTests: XCTestCase {
    func testCloudColumnWhileResizing() {
        let home = Home()
        for width: CGFloat in [320, 390, 440, 1024, 375] {
            home.frame = CGRect(x: 0, y: 0, width: width, height: 850)
            home.setNeedsLayout()
            home.layoutIfNeeded()
            let frame = home.cloudHome.convert(home.cloudHome.bounds, to: home)
            XCTAssertEqual(frame.width, min(620, width - 28), accuracy: 1)
            XCTAssertEqual(frame.midX, width / 2, accuracy: 1)
        }
    }

    func testMouseFeedbackIsNonInteractiveAndReplacesPriorText() {
        let badge = MouseFeedback(frame: .zero)
        let safe = CGRect(x: 54, y: 12, width: 720, height: 320)
        badge.show(.drag, in: safe)
        XCTAssertEqual(badge.text, "拖动")
        badge.show(.rightClick, in: safe)
        XCTAssertEqual(badge.text, "鼠标右键")
        XCTAssertTrue(safe.contains(badge.frame))
        XCTAssertFalse(badge.isUserInteractionEnabled)
        badge.clear()
        XCTAssertTrue(badge.isHidden)
    }
}
