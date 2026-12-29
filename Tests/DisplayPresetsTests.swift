import XCTest
@testable import GLKVMTouch

final class DisplayPresetsTests: XCTestCase {
    private var catalog: [NativeEdidPreset] {
        NativeDisplayPresets.sections(device: []).flatMap(\.presets)
    }

    func testAllDisplayProfilesAndTimings() throws {
        let profiles = catalog
        XCTAssertEqual(profiles.count, 25)
        XCTAssertEqual(Set(profiles.map(\.edid)).count, 25)
        XCTAssertEqual(Set(profiles.map(\.displayTitle)).count, 25)
        let expected: [String: Int] = [
            "800×600": 1, "1024×768": 2, "1280×720": 1, "1280×800": 1, "1440×900": 1,
            "1600×900": 1, "1600×1200": 2, "1680×1050": 1, "1920×1080": 3, "1920×1200": 2,
            "1920×1280": 1, "2560×1080": 1, "2560×1440": 3, "2560×1600": 2,
            "2560×1664": 1, "3440×1440": 1, "3840×2160": 1
        ]
        XCTAssertEqual(Dictionary(grouping: profiles, by: { $0.resolution ?? "" }).mapValues(\.count), expected)
        XCTAssertEqual(profiles.filter { $0.edid.count == 256 }.count, 3)
        for profile in profiles {
            let bytes = try XCTUnwrap(NativeEdidTools.bytes(fromNormalized: profile.edid))
            XCTAssertEqual(bytes.count, 128 * (Int(bytes[126]) + 1))
            XCTAssertEqual(Array(bytes[12..<16]), [0, 0, 0, 0])
            for start in stride(from: 0, to: bytes.count, by: 128) {
                XCTAssertEqual(bytes[start..<(start + 128)].reduce(UInt8(0), &+), 0)
            }
            let title = try XCTUnwrap(NativeEdidTools.presetName(profile.edid))
            if profile.edid == NativeDisplayPresets.optional120Code {
                XCTAssertTrue(title.hasSuffix("90 Hz"))
            } else {
                let refresh = try XCTUnwrap(title.components(separatedBy: " · ").last)
                XCTAssertTrue(profile.displayTitle.contains(refresh))
            }
            if bytes.count == 256 {
                XCTAssertEqual(bytes[128], 2)
                let end = 128 + Int(bytes[130])
                XCTAssertTrue((132...255).contains(end))
                var position = 132
                while position < min(end, 255) {
                    position += 1 + Int(bytes[position] & 31)
                }
                XCTAssertEqual(position, end, profile.name)
            }
        }
    }

    func testUHDAndHighRefreshModes() throws {
        let uhd = try XCTUnwrap(catalog.first { $0.resolution == "3840×2160" })
        XCTAssertTrue(uhd.name.contains("30 Hz"))
        let aoc = try XCTUnwrap(catalog.first { $0.edid == NativeDisplayPresets.optional120Code })
        XCTAssertEqual(aoc.resolution, "1920×1080")
        XCTAssertTrue(aoc.name.contains("可选 120 Hz"))
        let bytes = try XCTUnwrap(NativeEdidTools.bytes(fromNormalized: aoc.edid))
        XCTAssertEqual(bytes[144], 63) // CTA VIC for 1080p120.
        let offset = 128 + Int(bytes[130])
        XCTAssertEqual(Array(bytes[offset..<(offset + 8)]), [0x86, 0x6f, 0x80, 0xa0, 0x70, 0x38, 0x40, 0x40])
        var load = NativeEdidLoad(current: "", presets: nil, presetsError: .unavailable)
        XCTAssertTrue(load.canApply(uhd))
        XCTAssertTrue(load.advice(for: aoc)?.contains("手动选择") == true)
        for model in ["GL-RMQ1", "rmq1", "Comet Q"] {
            load.model = model
            XCTAssertFalse(load.canApply(uhd))
        }
        load.model = "rm10"
        XCTAssertTrue(load.canApply(uhd))
        let short = try XCTUnwrap(catalog.first { $0.edid.count == 256 })
        XCTAssertTrue(load.advice(for: short)?.contains("音频") == true)
    }

    func testPartialListPrefersDeviceButKeepsOtherTimingsAndChromaticities() throws {
        let qhd = try XCTUnwrap(catalog.first { $0.resolution == "2560×1440" })
        let device = NativeEdidPreset(name: "Office", edid: qhd.edid, resolution: qhd.resolution)
        let sections = NativeDisplayPresets.sections(device: [device, device])
        let all = sections.flatMap(\.presets)
        XCTAssertEqual(sections.first?.presets, [device])
        XCTAssertEqual(all.count, 25)
        XCTAssertEqual(all.filter { $0.resolution == "2560×1440" }.count, 3)
        XCTAssertEqual(all.filter { $0.resolution == "1920×1080" }.count, 3)
        XCTAssertEqual(NativeVideoSettingsParser.matchingPreset(currentEDID: qhd.edid, presets: all), device)
        XCTAssertEqual(NativeDisplayPresets.sections(device: catalog).count, 1)
    }
}
