import CLZMA
import Foundation

/// Unpacks NSIS installers (the EXEs ChessBase ships its trainers in) without running them.
public final class NSISInstaller {
    public struct Item { public var path: String; var offset: Int64 }
    public private(set) var items: [Item] = []
    private let file: FileHandle
    private var lzma: OpaquePointer?
    private var position: Int64 = 0
    private let total: UInt64

    /// nil when the file is not an NSIS installer of the supported (solid LZMA) kind.
    public init?(_ url: URL) {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
        file = f
        total = (try? f.seekToEnd()) ?? 0; try? f.seek(toOffset: 0)
        guard let head = try? f.read(upToCount: 1 << 20) else { return nil }
        let b = Bytes(head)
        let magic = Array("NullsoftInst".utf8)
        guard let o = stride(from: 0, to: b.count - 40, by: 512).first(where: { o in UInt32(truncatingIfNeeded: b.le32(o + 4)) == 0xdeadbeef && magic.indices.allSatisfy { b.u8(o + 8 + $0) == Int(magic[$0]) } }) else { return nil }
        guard b.u8(o + 28) == 0x5d, b.u8(o + 29) == 0 else { return nil }
        try? f.seek(toOffset: UInt64(o + 33))
        lzma = ria_lzma_new(b.slice(o + 28, 5).array, { ctx, buf, n in
            let h = Unmanaged<FileHandle>.fromOpaque(ctx!).takeUnretainedValue()
            return max(0, read(h.fileDescriptor, buf, n))
        }, Unmanaged.passUnretained(f).toOpaque())
        guard lzma != nil, let l = try? take(4), case let n = Bytes(l).le32(0), n == b.le32(o + 20), n < 64 << 20, let h = try? take(n) else { return nil }
        parse(Bytes(h))
        position = 0
        if items.isEmpty { return nil }
    }
    deinit { ria_lzma_free(lzma); try? file.close() }

    private func take(_ n: Int) throws -> [UInt8] {
        var a = [UInt8](repeating: 0, count: n), got = 0
        while got < n {
            let r = a.withUnsafeMutableBufferPointer { ria_lzma_decode(lzma, $0.baseAddress! + got, n - got) }
            guard r > 0 else { throw CBError("The installer is damaged or incomplete.") }
            got += Int(r)
        }
        position += Int64(n)
        return a
    }

    private func parse(_ h: Bytes) {
        let entries = h.le32(4 + 16), count = h.le32(4 + 20), strings = h.le32(4 + 24)
        let unicode = h.le16(strings) == 0
        var out = ""
        // Variables: $INSTDIR 21, $OUTDIR 22, $PLUGINSDIR 26. Others (the chosen data folder) count as the install root.
        func string(_ i: Int) -> String {
            var p = strings + i * (unicode ? 2 : 1), s = "", raw: [UInt8] = []
            func flush() { s += cbText(Bytes(raw)); raw = [] }
            func variable(_ n: Int) { flush(); s += n == 22 ? out : n == 26 ? "$PLUGINSDIR" : "" }
            while p < h.count {
                if unicode {
                    let c = h.le16(p); p += 2
                    if c == 0 { break }
                    if (1...4).contains(c) {
                        let v = h.le16(p); p += 2
                        if c == 3 { variable(v & 0x7f | v >> 1 & 0x3f80) } else if c == 4 { s.unicodeScalars.append(UnicodeScalar(v) ?? "_") }
                    } else { s.unicodeScalars.append(UnicodeScalar(c) ?? "_") }
                } else {
                    let c = h.u8(p); p += 1
                    if c == 0 { break }
                    if c >= 0xfc {
                        if c == 0xfc { raw.append(UInt8(h.u8(p))); p += 1; continue }
                        if c == 0xfd { variable(h.u8(p) & 0x7f | (h.u8(p + 1) & 0x7f) << 7) }
                        p += 2
                    } else { raw.append(UInt8(c)) }
                }
            }
            flush()
            return s
        }
        for i in 0..<min(count, 1 << 20) {
            let e = entries + i * 28
            func arg(_ k: Int) -> Int { h.le32(e + 4 + (k - 1) * 4) }
            switch h.le32(e) {
            case 11 where arg(2) != 0: out = string(arg(1))
            case 20:
                let n = string(arg(2)), path = n.contains("$PLUGINSDIR") || out.contains("$PLUGINSDIR") ? "" : out + "\\" + n
                if !path.isEmpty { items.append(Item(path: path, offset: Int64(UInt32(truncatingIfNeeded: arg(3))))) }
            default: break
            }
        }
        items.sort { $0.offset < $1.offset }
    }

    /// Writes all files below `dir`, reading the archive once from front to back.
    public func extract(to dir: URL, progress: (Double, String) -> Bool = { _, _ in true }) throws -> [URL] {
        var out: [URL] = [], last: (Int64, URL)?
        for it in items {
            let dest = try safePath(it.path, in: dir)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let l = last, l.0 == it.offset {
                if l.1 != dest { try? FileManager.default.removeItem(at: dest); try FileManager.default.copyItem(at: l.1, to: dest); out.append(dest) }
                continue
            }
            guard it.offset >= position else { throw CBError("The installer’s file table is damaged.") }
            while position < it.offset { _ = try take(Int(min(1 << 20, it.offset - position))) }
            var left = Bytes(try take(4)).le32(0) & 0x7fffffff
            FileManager.default.createFile(atPath: dest.path, contents: nil)
            let w = try FileHandle(forWritingTo: dest)
            defer { try? w.close() }
            while left > 0 {
                let c = try take(min(left, 1 << 20)); left -= c.count
                try w.write(contentsOf: c)
                let done = Double(try file.offset()) / Double(max(total, 1))
                if !progress(min(done, 1), dest.lastPathComponent) { throw CancellationError() }
            }
            out.append(dest); last = (it.offset, dest)
        }
        return out
    }
}
