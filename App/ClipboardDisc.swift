import Foundation

/// ISO 9660 level 1. One root directory, one contiguous file, no host paths.
enum ClipboardDisc {
    enum Failure: Error { case invalidName, invalidSize }
    static let maximumDataLength = 16 * 1024 * 1024

    static func make(data: Data, fileName: String) throws -> Data {
        guard fileName == "TEXT.TXT" || fileName == "IMAGE.PNG" else { throw Failure.invalidName }
        guard (1...maximumDataLength).contains(data.count) else { throw Failure.invalidSize }

        // ECMA-119 uses 2048-byte sectors. Sectors 0–15 are the empty system area.
        let sector = 2048
        let primary = 16 * sector, terminator = 17 * sector
        let pathL = 18, pathM = 19, root = 20, file = 21
        // Linux USB mass-storage gadgets reject CD-ROM tracks shorter than 300 sectors.
        let sectors = max(300, file + (data.count + sector - 1) / sector)
        var image = Data(count: sectors * sector)

        func write(_ bytes: [UInt8], at offset: Int) {
            image.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        }
        func little(_ value: Int, bytes: Int) -> [UInt8] {
            (0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        func both(_ value: Int, bytes: Int, at offset: Int) {
            let lowFirst = little(value, bytes: bytes)
            write(lowFirst + Array(lowFirst.reversed()), at: offset)
        }

        // Volume dates are decimal ASCII, directory dates are binary. GMT offset is zero.
        let now = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: Date())
        let year = min(2155, max(1900, now.year ?? 2000))
        let month = now.month ?? 1, day = now.day ?? 1
        let hour = now.hour ?? 0, minute = now.minute ?? 0, second = now.second ?? 0
        let timestamp = String(format: "%04d%02d%02d%02d%02d%02d%02d", year, month, day, hour,
                               minute, second, (now.nanosecond ?? 0) / 10_000_000)
        let recorded = [year - 1900, month, day, hour, minute, second, 0].map { UInt8($0) }

        func record(at offset: Int, id: [UInt8], extent: Int, size: Int, directory: Bool) {
            // The 33-byte header and identifier together must have an even length.
            image[offset] = UInt8(33 + id.count + (id.count.isMultiple(of: 2) ? 1 : 0))
            both(extent, bytes: 4, at: offset + 2)
            both(size, bytes: 4, at: offset + 10)
            write(recorded, at: offset + 18)
            image[offset + 25] = directory ? 2 : 0
            both(1, bytes: 2, at: offset + 28)
            image[offset + 32] = UInt8(id.count)
            write(id, at: offset + 33)
        }

        // Primary volume descriptor and volume descriptor set terminator.
        for offset in [primary, terminator] {
            image[offset] = offset == primary ? 1 : 255
            write(Array("CD001".utf8), at: offset + 1)
            image[offset + 6] = 1
        }
        for field in [8..<72, 190..<813] {
            write(Array(repeating: 0x20, count: field.count), at: primary + field.lowerBound)
        }
        write(Array("GLKVM_CLIP".utf8), at: primary + 40)
        write(Array("GLKVM TOUCH".utf8), at: primary + 574)
        both(sectors, bytes: 4, at: primary + 80)
        both(1, bytes: 2, at: primary + 120) // One volume in the set.
        both(1, bytes: 2, at: primary + 124)
        both(sector, bytes: 2, at: primary + 128)
        both(10, bytes: 4, at: primary + 132) // One root path record.
        write(little(pathL, bytes: 4), at: primary + 140)
        write(Array(little(pathM, bytes: 4).reversed()), at: primary + 148)
        record(at: primary + 156, id: [0], extent: root, size: sector, directory: true)
        for offset in [813, 830] { write(Array(timestamp.utf8), at: primary + offset) }
        for offset in [847, 864] { write(Array(repeating: 0x30, count: 16), at: primary + offset) }
        image[primary + 881] = 1

        // Type L and M path tables. The root is its own parent (directory number 1).
        for lba in [pathL, pathM] {
            let offset = lba * sector
            image[offset] = 1
            let location = little(root, bytes: 4), parent = little(1, bytes: 2)
            write(lba == pathL ? location : Array(location.reversed()), at: offset + 2)
            write(lba == pathL ? parent : Array(parent.reversed()), at: offset + 6)
        }

        record(at: root * sector, id: [0], extent: root, size: sector, directory: true)
        record(at: root * sector + 34, id: [1], extent: root, size: sector, directory: true)
        record(at: root * sector + 68, id: Array((fileName + ";1").utf8),
               extent: file, size: data.count, directory: false)
        let start = file * sector
        image.replaceSubrange(start..<(start + data.count), with: data)
        return image
    }
}
