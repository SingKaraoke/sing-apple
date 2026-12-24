#if os(macOS)
import Foundation

/// The version of the Android app this Mac offers at /sing.apk, read from the file itself.
enum ApkVersion {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (url: URL, stamp: Date, version: String?)?

    static func of(_ apk: URL) -> String? {
        guard let stamp = (try? FileManager.default.attributesOfItem(atPath: apk.path))?[.modificationDate] as? Date else { return nil }
        if let c = lock.withLock({ cached }), c.url == apk, c.stamp == stamp { return c.version }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", apk.path, "AndroidManifest.xml"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let version = versionName(manifest: data)
        lock.withLock { cached = (apk, stamp, version) }
        return version
    }

    /// Android stores its manifest as binary XML: a table of strings, a table of attribute ids, then the elements.
    static func versionName(manifest d: Data) -> String? {
        let b = [UInt8](d)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard u16(0) == 0x0003 else { return nil }
        var strings = 0, ids: [Int] = [], at = u16(2)
        while at + 8 <= b.count {
            let type = u16(at), header = u16(at + 2), size = u32(at + 4)
            guard size >= 8 else { return nil }
            switch type {
            case 0x0001: strings = at
            case 0x0180: ids = stride(from: at + header, to: min(at + size, b.count), by: 4).map(u32)
            case 0x0102:
                // The first element is <manifest>; versionName is attribute 0x0101021c.
                let ext = at + header, first = ext + u16(ext + 8), step = u16(ext + 10)
                guard step > 0 else { return nil }
                for i in 0..<u16(ext + 12) {
                    let a = first + i * step, name = u32(a + 4)
                    guard ids.indices.contains(name), ids[name] == 0x0101021c, b.indices.contains(a + 15), b[a + 15] == 0x03 else { continue }
                    return string(u32(a + 16))
                }
                return nil
            default: break
            }
            at += size
        }
        func string(_ i: Int) -> String? {
            guard strings > 0, i < u32(strings + 8) else { return nil }
            let utf8 = u32(strings + 16) & 0x100 != 0
            var o = strings + u32(strings + 20) + u32(strings + u16(strings + 2) + i * 4)
            guard o + 4 <= b.count else { return nil }
            if utf8 {
                o += b[o] & 0x80 != 0 ? 2 : 1
                let n = Int(b[o])
                guard n < 0x80, o + 1 + n <= b.count else { return nil }
                return String(decoding: b[(o + 1)..<(o + 1 + n)], as: UTF8.self)
            }
            let n = u16(o)
            guard n < 0x8000, o + 2 + n * 2 <= b.count else { return nil }
            return String(decoding: (0..<n).map { UInt16(u16(o + 2 + $0 * 2)) }, as: UTF16.self)
        }
        return nil
    }
}
#endif
