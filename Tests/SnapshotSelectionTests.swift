import XCTest
@testable import GLKVMTouch

final class SnapshotSelectionTests: XCTestCase {
    private let source = CGSize(width: 3840, height: 2160)
    private let frame = CGRect(x: 0, y: 100, width: 320, height: 180)

    func testReverseDragAndLetterboxPreserveOriginalPixelScale() {
        let selected = SnapshotSelection.pixels(for: CGRect(x: 200, y: 200, width: -100, height: -140),
                                                in: frame, imageSize: source)
        XCTAssertEqual(selected, CGRect(x: 1200, y: 0, width: 1200, height: 1200))
        XCTAssertEqual(SnapshotSelection.pixels(for: CGRect(x: -30, y: 30, width: 400, height: 400),
                                                in: frame, imageSize: source),
                       CGRect(origin: .zero, size: source))
    }

    func testZoomedPannedAndRotatedFrameMapToPixelsNotPoints() {
        let zoomed = CGRect(x: -640, y: -360, width: 1280, height: 720)
        XCTAssertEqual(SnapshotSelection.pixels(for: CGRect(x: 0, y: 0, width: 100.5, height: 50.25),
                                                in: zoomed, imageSize: source),
                       CGRect(x: 1920, y: 1080, width: 302, height: 151))
        XCTAssertEqual(SnapshotSelection.pixels(for: CGRect(x: 80, y: 160, width: 90, height: 160),
                                                in: CGRect(x: 80, y: 0, width: 180, height: 320),
                                                imageSize: CGSize(width: 2160, height: 3840)),
                       CGRect(x: 0, y: 1920, width: 1080, height: 1920))
    }

    func testInvalidSelectionCannotFallBackToFullScreenshot() {
        for rect in [CGRect.zero, .null, .infinite, CGRect(x: 10, y: 2, width: 12, height: 30),
                     CGRect(x: CGFloat.nan, y: 100, width: 20, height: 40)] {
            XCTAssertNil(SnapshotSelection.pixels(for: rect, in: frame, imageSize: source))
        }
        XCTAssertNil(SnapshotSelection.pixels(for: frame, in: .zero, imageSize: source))
        XCTAssertNil(SnapshotSelection.pixels(for: frame, in: frame, imageSize: .zero))
    }
}
