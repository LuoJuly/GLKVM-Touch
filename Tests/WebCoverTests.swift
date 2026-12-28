import XCTest
@testable import GLKVMTouch

@MainActor
final class WebCoverTests: XCTestCase {
    func testCoverPolicyTransitionsLoginRevealDisappearTimeoutAndFullPageEscape() {
        XCTAssertTrue(WebCoverPolicy.shouldShow(eligible: true, desktopActive: false,
                                                loginDetected: false, timedOut: false))
        XCTAssertFalse(WebCoverPolicy.shouldShow(eligible: true, desktopActive: true,
                                                 loginDetected: false, timedOut: false))
        XCTAssertFalse(WebCoverPolicy.shouldShow(eligible: true, desktopActive: false,
                                                 loginDetected: true, timedOut: false))
        XCTAssertTrue(WebCoverPolicy.shouldShow(eligible: true, desktopActive: false,
                                                loginDetected: false, timedOut: false))
        XCTAssertFalse(WebCoverPolicy.shouldShow(eligible: true, desktopActive: false,
                                                 loginDetected: false, timedOut: true))
        XCTAssertFalse(WebCoverPolicy.shouldShow(eligible: false, desktopActive: false,
                                                 loginDetected: false, timedOut: false))
        XCTAssertFalse(WebCoverPolicy.shouldShow(eligible: false, desktopActive: true,
                                                 loginDetected: false, timedOut: false))
    }

    func testPracticeNativeAndFullPageNeverUseDeviceWebLoadingCover() throws {
        let practice = Console(practice: true)
        practice.open()
        XCTAssertFalse(practice.isWebLoadingCoverVisible)
        XCTAssertFalse(practice.isWebDesktopPending)
        practice.close()

        let url = try XCTUnwrap(URL(string: "https://192.168.1.50"))
        let identity = try XCTUnwrap(DeviceCredentialIdentity.local(url: url))
        let native = Console(practice: false, local: url, deviceIdentity: identity)
        native.open()
        XCTAssertTrue(native.isNativeTransport)
        XCTAssertFalse(native.isWebLoadingCoverVisible)
        XCTAssertFalse(native.isWebDesktopPending)
        native.close()

        let cloud = Console(practice: false)
        XCTAssertFalse(cloud.isWebDesktopPending)
        cloud.close()
    }
}
