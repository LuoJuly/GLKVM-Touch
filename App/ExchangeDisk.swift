import Foundation

/// A standalone FAT16 volume in a new .img file. Never reads or writes a device partition.
enum ExchangeDisk {
    enum Failure: Error { case invalid, tooLarge, invalidName, empty }
    struct File: Equatable {
        let name: String
        let data: Data
    }

    static let size = 16 * 1024 * 1024
    static let maximumFileSize = 15 * 1024 * 1024
    private static let fatSize = 64 * 512
    private static let root = 512 + 2 * fatSize
    private static let payload = root + 512 * 32
    private static let clusterSize = 1024
    private static let clusterLimit = 2 + (size - payload) / clusterSize
    private static let longOffsets = [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30]

    static func serial(for name: String) -> UInt32? {
        guard name.hasPrefix("Touch-"), name.hasSuffix(".img") else { return nil }
        let id = String(name.dropFirst(6).dropLast(4))
        guard UUID(uuidString: id) != nil else { return nil }
        return UInt32(id.prefix(8), radix: 16)
    }

    private static func validName(_ name: String) -> Bool {
        let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        let stem = name.prefix { $0 != "." }.uppercased()
        let reserved = ["CON", "PRN", "AUX", "NUL", "COM[1-9]", "LPT[1-9]"]
        return !name.isEmpty && name.utf8.count <= 255 && !name.hasPrefix(".") &&
            !name.hasSuffix(".") && !name.hasSuffix(" ") && name.rangeOfCharacter(from: invalid) == nil &&
            stem.range(of: "^(" + reserved.joined(separator: "|") + ")$", options: .regularExpression) == nil
    }

    private static func checksum(_ alias: Data) -> UInt8 {
        alias.reduce(UInt8(0)) { (($0 >> 1) | ($0 << 7)) &+ $1 }
    }

    static func make(serial: UInt32, file: File? = nil) throws -> Data {
        if let file {
            guard file.data.count <= maximumFileSize else { throw Failure.tooLarge }
            guard validName(file.name) else { throw Failure.invalidName }
        }
        var image = Data(count: size)
        func put(_ offset: Int, _ value: Int, bytes: Int = 2) {
            for i in 0..<bytes { image[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        func ascii(_ offset: Int, _ value: String) {
            image.replaceSubrange(offset..<(offset + value.utf8.count), with: value.utf8)
        }
        // Superfloppy layout: boot sector, two FATs, 512 fixed root entries, 1 KiB clusters.
        image[0] = 0xeb; image[1] = 0x3c; image[2] = 0x90
        ascii(3, "MSDOS5.0")
        put(11, 512); image[13] = 2; put(14, 1); image[16] = 2
        put(17, 512); put(19, size / 512); image[21] = 0xf8; put(22, fatSize / 512)
        put(24, 32); put(26, 64); image[36] = 0x80; image[38] = 0x29
        put(39, Int(serial), bytes: 4)
        ascii(43, "GLKVM TOUCH"); ascii(54, "FAT16   ")
        image[62] = 0xeb; image[63] = 0xfe
        put(510, 0xaa55)
        put(512, 0xfff8); put(514, 0xffff)
        ascii(root, "GLKVM TOUCH"); image[root + 11] = 0x08
        if let file {
            // VFAT stores UTF-16 name fragments in reverse order before an 8.3 alias.
            let ext = (file.name as NSString).pathExtension.uppercased()
            let shortExt = ext.range(of: "^[A-Z0-9]{1,3}$", options: .regularExpression) == nil ? "BIN" : ext
            let alias = Data(("TRANSFER" + shortExt.padding(toLength: 3, withPad: " ", startingAt: 0)).utf8)
            let units = Array(file.name.utf16)
            let count = (units.count + 12) / 13
            let entry = root + 32 * (count + 1)
            for n in 1...count {
                let base = entry - n * 32
                image[base] = UInt8(n) | (n == count ? 0x40 : 0)
                image[base + 11] = 0x0f
                image[base + 13] = checksum(alias)
                for (j, offset) in longOffsets.enumerated() {
                    let i = (n - 1) * 13 + j
                    put(base + offset, i < units.count ? Int(units[i]) : (i == units.count ? 0 : 0xffff))
                }
            }
            image.replaceSubrange(entry..<(entry + 11), with: alias)
            image[entry + 11] = 0x20
            let today = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
            let year = min(127, max(0, (today.year ?? 1980) - 1980))
            let date = (year << 9) | ((today.month ?? 1) << 5) | (today.day ?? 1)
            for i in [16, 18, 24] { put(entry + i, date) }
            put(entry + 26, file.data.isEmpty ? 0 : 2)
            put(entry + 28, file.data.count, bytes: 4)
            let clusters = (file.data.count + clusterSize - 1) / clusterSize
            for i in 0..<clusters { put(512 + (i + 2) * 2, i == clusters - 1 ? 0xffff : i + 3) }
            image.replaceSubrange(payload..<(payload + file.data.count), with: file.data)
        }
        let mirror = 512 + fatSize
        let fat = image.subdata(in: 512..<mirror)
        image.replaceSubrange(mirror..<root, with: fat)
        return image
    }

    // The host can change the entire image. Accept only the original layout and bounded,
    // non-overlapping chains. Never follow directories or interpret a filename as a path.
    static func files(in image: Data, serial: UInt32) throws -> [File] {
        guard image.startIndex == 0, image.count == size else { throw Failure.invalid }
        func word(_ i: Int) -> Int { Int(image[i]) | (Int(image[i + 1]) << 8) }
        func dword(_ i: Int) -> Int { word(i) | (word(i + 2) << 16) }
        guard word(510) == 0xaa55, word(11) == 512, image[13] == 2, word(14) == 1, image[16] == 2,
              word(17) == 512, word(19) == size / 512, word(22) == fatSize / 512, dword(39) == Int(serial),
              image[512..<(512 + fatSize)] == image[(512 + fatSize)..<root] else { throw Failure.invalid }
        var files: [File] = []
        var used = Set<Int>()
        var names = Set<String>()
        var longEntries: [Int] = []
        for i in stride(from: root, to: payload, by: 32) {
            if image[i] == 0 { break }
            if image[i] == 0xe5 { longEntries.removeAll(); continue }
            if image[i + 11] == 0x0f { longEntries.append(i); continue }
            defer { longEntries.removeAll() }
            guard image[i + 11] & 0x1e == 0 else { continue } // hidden, system, label, directory
            let alias = image[i..<(i + 11)]
            let name: String
            if longEntries.isEmpty {
                func shortName(_ range: Range<Int>, lower: UInt8) throws -> String {
                    guard let part = String(data: image[range], encoding: .ascii) else { throw Failure.invalidName }
                    let value = part.trimmingCharacters(in: .whitespaces)
                    return image[i + 12] & lower == 0 ? value : value.lowercased()
                }
                let base = try shortName(i..<(i + 8), lower: 8)
                let ext = try shortName((i + 8)..<(i + 11), lower: 16)
                name = ext.isEmpty ? base : base + "." + ext
            } else {
                guard longEntries.count <= 20 else { throw Failure.invalid }
                var units: [UInt16] = []
                for (index, offset) in longEntries.reversed().enumerated() {
                    let n = index + 1
                    guard image[offset] == UInt8(n | (n == longEntries.count ? 0x40 : 0)),
                          image[offset + 13] == checksum(alias) else { throw Failure.invalid }
                    units += longOffsets.map { UInt16(word(offset + $0)) }
                }
                let decoded = units.prefix { $0 != 0 }
                name = String(decoding: decoded, as: UTF16.self)
                guard name.utf16.elementsEqual(decoded) else { throw Failure.invalidName }
            }
            if name.hasPrefix("."), !name.contains("/"), !name.contains("\\") { continue }
            guard validName(name), names.insert(name.lowercased()).inserted else { throw Failure.invalidName }
            let length = dword(i + 28)
            var cluster = word(i + 26)
            guard length <= size - payload, length > 0 || cluster == 0 else { throw Failure.invalid }
            var data = Data()
            while data.count < length {
                guard cluster >= 2, cluster < clusterLimit, used.insert(cluster).inserted else { throw Failure.invalid }
                let start = payload + (cluster - 2) * clusterSize
                data.append(image[start..<(start + min(clusterSize, length - data.count))])
                cluster = word(512 + 2 * cluster)
            }
            guard length == 0 || cluster >= 0xfff8 else { throw Failure.invalid }
            files.append(File(name: name, data: data))
        }
        return files
    }
}
