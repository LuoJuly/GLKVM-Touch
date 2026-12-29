import XCTest
@testable import GLKVMTouch

final class DisplayPresetsTests: XCTestCase {
    func testFallbacksHaveValidTimingsAndBothEDIDChecksums() throws {
        let profiles = NativeDisplayPresets.fallback(for: "")
        XCTAssertEqual(profiles.compactMap { $0.resolution }, [
            "1280×720", "1280×800", "1440×900", "1600×1200",
            "1680×1050", "1920×1080", "1920×1200", "2560×1440"
        ])
        for profile in profiles {
            let bytes = try XCTUnwrap(NativeEdidTools.bytes(fromNormalized: profile.edid))
            XCTAssertEqual(bytes.count, 256)
            XCTAssertEqual(bytes[126], 1)
            XCTAssertEqual(bytes.prefix(128).reduce(UInt8(0), &+), 0)
            XCTAssertEqual(bytes.suffix(128).reduce(UInt8(0), &+), 0)
            XCTAssertEqual(Array(bytes[12..<16]), [0, 0, 0, 0])
            XCTAssertTrue(NativeEdidTools.presetName(profile.edid)?.hasSuffix("60 Hz") == true)
            XCTAssertEqual(NativeDisplayPresets.fallback(for: profile.edid).first, profile)
        }
    }
}
