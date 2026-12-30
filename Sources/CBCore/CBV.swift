#if canImport(CommonCrypto)
import CommonCrypto
#else
import CLZMA
#endif
import Foundation

/// ChessBase archives: .cbv, and .cbz (the same container under DES with a password).
public enum CBVArchive {
    public struct WrongPassword: Error {}

    private static func isContainer(_ b: Bytes) -> Bool { b.le16(0) == 8 && b.u8(4) == 173 && b.u8(5) == 0 && b.u8(6) == 3 && b.u8(7) == 0 }

    /// Extracts every member into `dir` and returns the files written.
    public static func extract(_ url: URL, to dir: URL, password: String? = nil, progress: (Double) -> Void = { _ in }) throws -> [URL] {
        var b = try Bytes(file: url)
        if !isContainer(b) {
            guard url.pathExtension.lowercased() == "cbz" else { throw CBError("“\(url.lastPathComponent)” is not a ChessBase archive.") }
            guard let password else { throw WrongPassword() }
            let head = try des(b.slice(0, 8), password)
            guard isContainer(Bytes(head)) else { throw WrongPassword() }
            b = Bytes(try des(b.slice(0, b.count & ~7), password))
        }
        let n = b.le16(2)
        guard n > 0, 8 + n * 173 <= b.count else { throw CBError("The archive is damaged.") }
        var out: [URL] = []
        for i in 0..<n {
            let r = b.slice(8 + i * 173, 173)
            let off = r.le32(128), packed = r.le32(132), size = r.le32(136)
            guard off == r.le32(149), packed == r.le64(157), size == r.le64(165), off + packed <= b.count else { throw CBError("The archive is damaged.") }
            let dest = try safePath(r.text(0, 128), in: dir)
            let data = try unpack(b.slice(off, packed), size: size)
            guard data.count == size else { throw CBError("“\(dest.lastPathComponent)” is damaged inside the archive.") }
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(data).write(to: dest)
            out.append(dest)
            progress(Double(i + 1) / Double(n))
        }
        return out
    }

    static func key(_ password: String) -> [UInt8] {
        let p = Array(password.utf8)
        if p.isEmpty { return [UInt8](repeating: 0, count: 8) }
        if p.count <= 8 { return (0..<8).map { p[$0 % p.count] } }
        var k = [UInt8](repeating: 0, count: 8)
        for (i, c) in p.enumerated() { k[i % 8] = k[i % 8] << 1 ^ c }
        return k
    }
    static func des(_ b: Bytes, _ password: String, encrypt: Bool = false) throws -> Data {
        #if canImport(CommonCrypto)
        var out = Data(count: b.count), n = 0
        let st = out.withUnsafeMutableBytes {
            CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                    key(password), 8, nil, b.base, b.count, $0.baseAddress, b.count, &n)
        }
        guard st == kCCSuccess else { throw CBError("The archive could not be decrypted.") }
        return out
        #else
        var out = b.array
        ria_des(key(password), &out, out.count, encrypt ? 1 : 0)
        return Data(out)
        #endif
    }

    static func unpack(_ b: Bytes, size: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(min(size, 1 << 30))
        var p = 0
        while p + 4 <= b.count {
            let n = b.le16(p); p += 4
            guard n > 0, p + n <= b.count else { throw CBError("The archive is damaged.") }
            let d = b.slice(p + 1, n - 1)
            switch b.u8(p) {
            case 0: out += d.array
            case 1: try lz(d, &out)
            case 2: out += try huffman(d)
            case 3: try lz(Bytes(try huffman(d)), &out)
            default: throw CBError("The archive uses an unknown compression.")
            }
            p += n
            if out.count > size { throw CBError("The archive is damaged.") }
        }
        return out
    }

    private static func lz(_ d: Bytes, _ out: inout [UInt8]) throws {
        var p = 0
        while p < d.count {
            if d.count - p == 1 { out.append(UInt8(d.u8(p))); return }
            let control = d.le16(p); p += 2
            for bit in 0..<16 where p < d.count {
                if control & (0x8000 >> bit) == 0 { out.append(UInt8(d.u8(p))); p += 1; continue }
                let hi = d.u8(p) >> 4, lo = d.u8(p) & 15, b1 = d.u8(p + 1)
                switch hi {
                case 0: out.append(contentsOf: repeatElement(UInt8(b1), count: lo + 3)); p += 2
                case 1: out.append(contentsOf: repeatElement(UInt8(d.u8(p + 2)), count: lo + b1 << 4 + 0x13)); p += 3
                default:
                    let off = b1 << 4 + lo + 3
                    let len = hi == 2 ? d.u8(p + 2) + 0x10 : hi
                    p += hi == 2 ? 3 : 2
                    guard off <= out.count else { throw CBError("The archive is damaged.") }
                    var s = out.count - off
                    for _ in 0..<len { out.append(out[s]); s += 1 }
                }
            }
        }
    }

    private static func huffman(_ d: Bytes) throws -> [UInt8] {
        var pos = 0
        func bits(_ n: Int) -> Int { var v = 0; for _ in 0..<n { v = v << 1 | (d.u8(pos >> 3) >> (7 - pos & 7) & 1); pos += 1 }; return v }
        let count = bits(16)
        // Direct table: 15-bit prefix -> symbol << 4 | length.
        var table = [UInt16](repeating: 0, count: 1 << 15), kraft = 0
        for s in 0..<256 {
            let n = bits(4)
            if n == 0 { continue }
            let code = bits(n) << (15 - n)
            kraft += 1 << (16 - n)
            for i in code..<code + 1 << (15 - n) { table[i] = UInt16(s << 4 | n) }
        }
        guard kraft == 1 << 16 else { throw CBError("The archive is damaged.") }
        var out = [UInt8](); out.reserveCapacity(count)
        for _ in 0..<count {
            guard pos < d.count * 8 else { throw CBError("The archive is damaged.") }
            let i = pos >> 3, w = d.u8(i) << 16 | d.u8(i + 1) << 8 | d.u8(i + 2)
            let e = Int(table[w >> (9 - pos & 7) & 0x7fff])
            out.append(UInt8(e >> 4)); pos += e & 15
        }
        return out
    }
}

/// Resolves an archive's own file name below `dir`; refuses anything that could land outside.
public func safePath(_ name: String, in dir: URL) throws -> URL {
    let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init).filter { $0 != "." }
    guard !parts.isEmpty, !parts.contains(".."), !name.contains("\0"), !parts[0].hasSuffix(":") else { throw CBError("The archive holds an unsafe file name: \(name)") }
    return parts.reduce(dir) { $0.appendingPathComponent($1) }
}
