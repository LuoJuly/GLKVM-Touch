import Foundation
import XCTest
@testable import GLKVMTouch

final class ClipboardDiscTests: XCTestCase {
    private let sector = 2048

    // Decode the on-disc fields independently of the writer.
    private func number(_ image: Data, at offset: Int, width: Int, bigEndian: Bool) -> Int {
        var value = 0
        for i in 0..<width {
            let index = bigEndian ? i : width - 1 - i
            value = value * 256 + Int(image[offset + index])
        }
        return value
    }

    private func both(_ image: Data, at offset: Int, width: Int = 4) -> Int {
        let little = number(image, at: offset, width: width, bigEndian: false)
        XCTAssertEqual(little, number(image, at: offset + width, width: width, bigEndian: true),
                       "Endian mismatch at byte \(offset)")
        return little
    }

    func testPrimaryDescriptorPathTablesAndRoot() throws {
        let content = Data("第一行\r\n第二行🙂\n".utf8)
        let disc = try ClipboardDisc.make(data: content, fileName: "TEXT.TXT")
        guard disc.count == 300 * sector else { return XCTFail("Invalid minimum CD track length") }
        let pvd = 16 * sector
        XCTAssertTrue(disc.prefix(pvd).allSatisfy { $0 == 0 })
        XCTAssertEqual(Array(disc[pvd..<(pvd + 7)]), [1, 67, 68, 48, 48, 49, 1])
        let end = 17 * sector
        XCTAssertEqual(Array(disc[end..<(end + 7)]), [255, 67, 68, 48, 48, 49, 1])
        XCTAssertEqual(String(decoding: disc[(pvd + 40)..<(pvd + 72)], as: UTF8.self),
                       "GLKVM_CLIP".padding(toLength: 32, withPad: " ", startingAt: 0))
        XCTAssertEqual(both(disc, at: pvd + 80) * sector, disc.count)
        XCTAssertEqual(both(disc, at: pvd + 120, width: 2), 1)
        XCTAssertEqual(both(disc, at: pvd + 124, width: 2), 1)
        XCTAssertEqual(both(disc, at: pvd + 128, width: 2), sector)
        XCTAssertEqual(disc[pvd + 881], 1)
        for offset in [813, 830, 847, 864] {
            let start = pvd + offset
            XCTAssertTrue(disc[start..<(start + 16)].allSatisfy { (48...57).contains($0) })
            XCTAssertEqual(disc[start + 16], 0)
        }

        let root = both(disc, at: pvd + 158)
        guard root == 20 else { return XCTFail("Invalid root extent") }
        XCTAssertEqual(both(disc, at: pvd + 132), 10)
        for (address, bigEndian) in [(140, false), (148, true)] {
            let table = number(disc, at: pvd + address, width: 4, bigEndian: bigEndian)
            guard table == (bigEndian ? 19 : 18) else { return XCTFail("Invalid path table") }
            let path = table * sector
            XCTAssertEqual(disc[path], 1)
            XCTAssertEqual(disc[path + 1], 0)
            XCTAssertEqual(number(disc, at: path + 2, width: 4, bigEndian: bigEndian), root)
            XCTAssertEqual(number(disc, at: path + 6, width: 2, bigEndian: bigEndian), 1)
            XCTAssertEqual(disc[path + 8], 0)
            XCTAssertEqual(disc[path + 9], 0)
        }
        let directory = root * sector
        for offset in [pvd + 156, directory, directory + 34] {
            XCTAssertEqual(disc[offset], 34)
            XCTAssertEqual(both(disc, at: offset + 2), root)
            XCTAssertEqual(both(disc, at: offset + 10), sector)
            XCTAssertEqual(disc[offset + 25], 2)
            XCTAssertEqual(both(disc, at: offset + 28, width: 2), 1)
            XCTAssertEqual(disc[offset + 32], 1)
            XCTAssertEqual(disc[offset + 33], offset == directory + 34 ? 1 : 0)
        }
        checkFile(disc, payload: content, identifier: "TEXT.TXT;1")
    }

    private func checkFile(_ image: Data, payload: Data, identifier: String) {
        let offset = 20 * sector + 68
        guard image.count >= 21 * sector else { return XCTFail("Truncated root directory") }
        XCTAssertEqual(image[offset], 44)
        XCTAssertEqual(image[offset + 25], 0)
        XCTAssertEqual(both(image, at: offset + 28, width: 2), 1)
        XCTAssertEqual(Int(image[offset + 32]), identifier.utf8.count)
        let name = (offset + 33)..<(offset + 33 + identifier.utf8.count)
        XCTAssertEqual(String(decoding: image[name], as: UTF8.self), identifier)
        XCTAssertTrue(image[name.upperBound..<(21 * sector)].allSatisfy { $0 == 0 })
        let start = both(image, at: offset + 2) * sector
        let size = both(image, at: offset + 10)
        XCTAssertEqual(start, 21 * sector)
        XCTAssertEqual(size, payload.count)
        guard start + size <= image.count else { return XCTFail("File outside volume") }
        XCTAssertEqual(image[start..<(start + size)], payload)
        XCTAssertTrue(image.suffix(from: start + size).allSatisfy { $0 == 0 })
    }

    func testBinaryReadbackAndSectorBoundaries() throws {
        for count in [1, 2047, 2048, 2049, 279 * sector, 279 * sector + 1, 16 * 1024 * 1024] {
            var payload = Data(repeating: 0xA5, count: count)
            payload[0] = 0
            payload[count - 1] = 0xFF
            let disc = try ClipboardDisc.make(data: payload, fileName: "IMAGE.PNG")
            let blocks = max(300, 21 + (count + sector - 1) / sector)
            guard disc.count == blocks * sector else { return XCTFail("Wrong image size for \(count) bytes") }
            XCTAssertEqual(both(disc, at: 16 * sector + 80), blocks)
            checkFile(disc, payload: payload, identifier: "IMAGE.PNG;1")
        }
    }

    func testRejectsEmptyOversizedAndUnapprovedNames() {
        XCTAssertThrowsError(try ClipboardDisc.make(data: Data(), fileName: "TEXT.TXT"))
        let tooLarge = Data(count: 16 * 1024 * 1024 + 1)
        XCTAssertThrowsError(try ClipboardDisc.make(data: tooLarge, fileName: "IMAGE.PNG"))
        for name in ["", "OTHER.TXT", "text.txt", "TEXT.TXT;1", "IMAGE.PNG\0", "../TEXT.TXT",
                     "/IMAGE.PNG", "C:\\TEXT.TXT", "图像.PNG"] {
            XCTAssertThrowsError(try ClipboardDisc.make(data: Data([1]), fileName: name))
        }
    }
}
