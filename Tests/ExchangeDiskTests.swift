import XCTest
@testable import GLKVMTouch

final class ExchangeDiskTests: XCTestCase {
    private let root = (1 + 2 * 64) * 512
    private let payload = (1 + 2 * 64 + 32) * 512

    func testNewAndSeededVolumes() throws {
        let serial = try XCTUnwrap(ExchangeDisk.serial(for: "Touch-89ABCDEF-0123-4567-8901-123456789ABC.img"))
        XCTAssertEqual(serial, 0x89abcdef)
        XCTAssertNil(ExchangeDisk.serial(for: "Touch-unrelated.img"))
        let empty = try ExchangeDisk.make(serial: serial)
        XCTAssertEqual(empty.count, 16 * 1024 * 1024)
        XCTAssertEqual(Array(empty[510..<516]), [0x55, 0xaa, 0xf8, 0xff, 0xff, 0xff])
        XCTAssertEqual(try ExchangeDisk.files(in: empty, serial: serial), [])
        let file = ExchangeDisk.File(name: "中文资料 123456789 📱.txt", data: Data(repeating: 77, count: 2049))
        let volume = try ExchangeDisk.make(serial: serial, file: file)
        XCTAssertEqual(try ExchangeDisk.files(in: volume, serial: serial), [file])
        XCTAssertThrowsError(try ExchangeDisk.files(in: volume, serial: 1))
        XCTAssertThrowsError(try ExchangeDisk.files(in: Data(), serial: serial))
    }

    func testHostShortNamesAndFragmentedChain() throws {
        var volume = try ExchangeDisk.make(serial: 7)
        let slot = root + 32
        volume.replaceSubrange(slot..<(slot + 11), with: "TEST    TXT".utf8)
        volume[slot + 11] = 0x20
        volume[slot + 12] = 0x18
        volume[slot + 26] = 2
        volume[slot + 28] = 1
        volume[slot + 29] = 4
        for fat in [512, 512 + 64 * 512] {
            volume[fat + 4] = 9
            volume[fat + 18] = 0xff
            volume[fat + 19] = 0xff
        }
        volume[payload + 7 * 1024] = 42
        for (i, attr) in [0x10, 2, 4].enumerated() {
            let pos = slot + 32 * (i + 1)
            volume[pos] = 65
            volume[pos + 11] = UInt8(attr)
        }
        let expected = ExchangeDisk.File(name: "test.txt", data: Data(count: 1024) + Data([42]))
        XCTAssertEqual(try ExchangeDisk.files(in: volume, serial: 7), [expected])
        volume[516] = 2
        XCTAssertThrowsError(try ExchangeDisk.files(in: volume, serial: 7)) // FATs disagree
        volume[516 + 64 * 512] = 2
        XCTAssertThrowsError(try ExchangeDisk.files(in: volume, serial: 7)) // cycle
    }

    func testHostCannotEscapeExportDirectoryOrCorruptLayout() throws {
        for name in ["", "../text.txt", "a\\b", "x:y", "NUL.txt", ".hidden", "a."] {
            XCTAssertThrowsError(try ExchangeDisk.make(serial: 7, file: .init(name: name, data: Data())))
        }
        var volume = try ExchangeDisk.make(serial: 7, file: .init(name: "data.txt", data: Data()))
        volume[root + 33] = 47 // slash in a valid long-name record
        XCTAssertThrowsError(try ExchangeDisk.files(in: volume, serial: 7))
        volume[root + 33] = 100
        volume[13] = 128
        XCTAssertThrowsError(try ExchangeDisk.files(in: volume, serial: 7))
    }

    func testWritableDriveAndRemovalRequireFreshMatchingState() {
        let image: DeviceInfo = ["name": "a.img", "removable": true, "in_storage": true]
        let drive: DeviceInfo = ["image": image, "connected": false, "rw": true, "cdrom": false]
        let state: DeviceInfo = ["enabled": true, "online": true, "busy": false, "drive": drive,
            "storage": ["images": ["a.img": ["size": 100, "complete": true]]]]
        XCTAssertTrue(DeviceEndpoint.matchesDrive(state, name: "a.img", iso: false, writable: true, connected: false))
        XCTAssertFalse(DeviceEndpoint.matchesReadOnlyDrive(state, name: "a.img", iso: false, connected: false))
        XCTAssertTrue(DeviceEndpoint.canRemoveTemporary(state, name: "a.img", size: 100))
        XCTAssertFalse(DeviceEndpoint.canRemoveTemporary(state, name: "b.img", size: 100))
        XCTAssertFalse(DeviceEndpoint.canRemoveTemporary(state, name: "a.img", size: 101))
        for change: DeviceInfo in [["busy": true], ["online": false], ["storage": DeviceInfo()],
                                   ["drive": ["image": image, "connected": true]],
                                   ["drive": ["connected": false, "image": ["name": "a.img", "removable": false]]]] {
            let current = state.merging(change) { _, new in new }
            XCTAssertFalse(DeviceEndpoint.canRemoveTemporary(current, name: "a.img", size: 100))
        }
        XCTAssertEqual(DeviceEndpoint.remove.method, "POST")
    }
}
