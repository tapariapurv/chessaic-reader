import Foundation

public struct GuidingText: Sendable {
    public var title = "", body = "", isHTML = false
    public init(title: String = "", body: String = "", isHTML: Bool = false) { self.title = title; self.body = body; self.isHTML = isHTML }
}

public protocol Database: AnyObject {
    var name: String { get }
    var url: URL { get }
    var count: Int { get }
    func header(_ i: Int) -> Header          // i is 0-based
    func game(_ i: Int) throws -> Game
    func text(_ i: Int) throws -> GuidingText
}
extension Database {
    public func text(_ i: Int) throws -> GuidingText { throw CBError("This entry is not a text.") }
}

/// Little-endian entity file: .cbp .cbt .cbc .cbs .cbe
private struct Entities {
    var b: Bytes?, rec = 0, head = 28
    init(_ u: URL) {
        guard let x = try? Bytes(file: u), x.le32(8) == 1234567890 else { return }
        b = x; rec = 9 + x.le32(12); head = 28 + min(x.le32(24), 64)
    }
    subscript(_ id: Int) -> Bytes? {
        guard let b, id != 0xffffff, head + (id + 1) * rec <= b.count else { return nil }
        let r = b.slice(head + id * rec, rec)
        return r.le32s(0) == -999 ? nil : r.from(9)
    }
}

public final class CBHDatabase: Database {
    public let url: URL
    public let name: String
    public let count: Int
    let h: Bytes, g: Bytes, a: Bytes?
    private let players, events, annotators, sources: Entities

    public init(_ url: URL) throws {
        self.url = url
        let stem = url.deletingPathExtension()
        name = stem.lastPathComponent
        func f(_ e: String) -> URL {
            let u = stem.appendingPathExtension(e)
            return FileManager.default.fileExists(atPath: u.path) ? u : stem.appendingPathExtension(e.uppercased())
        }
        h = try Bytes(file: url)
        guard h.count >= 46 else { throw CBError("“\(name)” is not a ChessBase database.") }
        do { g = try Bytes(file: f("cbg")) } catch { throw CBError("The moves file “\(name).cbg” is missing.") }
        a = try? Bytes(file: f("cba"))
        players = Entities(f("cbp")); events = Entities(f("cbt")); annotators = Entities(f("cbc")); sources = Entities(f("cbs"))
        count = h.count / 46 - 1
    }

    @inline(__always) private func rec(_ i: Int) -> Bytes { h.slice((i + 1) * 46, 46) }
    private func player(_ id: Int) -> String {
        guard let p = players[id] else { return "" }
        let l = p.text(0, 30), f = p.text(30, 20)
        return f.isEmpty ? l : l + ", " + f
    }

    public func header(_ i: Int) -> Header {
        let r = rec(i)
        var x = Header()
        x.id = i; x.isText = r.u8(0) & 2 != 0; x.isDeleted = r.u8(0) & 0x80 != 0 || r.u8(0) & 1 == 0
        func event(_ id: Int) {
            guard let e = events[id] else { return }
            x.event = e.text(0, 40); x.site = e.text(40, 30)
            if x.date == 0 { x.date = e.le32(0x46) }
        }
        if x.isText {
            event(r.be24(7)); x.source = sources[r.be24(10)]?.text(0, 25) ?? ""; x.annotator = annotators[r.be24(13)]?.text(0, 45) ?? ""
            x.round = r.u8(16); x.subround = r.u8(17)
            x.white = (try? text(i))?.title ?? ""
            return x
        }
        x.white = player(r.be24(9)); x.black = player(r.be24(0x0c))
        x.date = r.be24(0x18)
        event(r.be24(0x0f))
        x.annotator = annotators[r.be24(0x12)]?.text(0, 45) ?? ""
        x.source = sources[r.be24(0x15)]?.text(0, 25) ?? ""
        x.result = [0: "0-1", 1: "1/2-1/2", 2: "1-0", 3: "Line", 4: "0-1", 5: "1/2-1/2", 6: "1-0", 7: "0-0"][r.u8(0x1b)] ?? "*"
        x.round = r.u8(0x1d); x.subround = r.u8(0x1e)
        x.whiteElo = r.be16(0x1f); x.blackElo = r.be16(0x21)
        let e = r.be16(0x23)
        if (128..<64128).contains(e) { let c = e / 128 - 1; x.eco = "\(Character(UnicodeScalar(UInt8(65 + c / 100))))" + String(format: "%02d", c % 100) }
        x.medals = r.be16(0x25); x.flags = r.be32(0x27); x.moves = r.u8(0x2d)
        return x
    }

    private func record(_ off: Int) throws -> Bytes {
        guard off > 0, off + 4 <= g.count else { throw CBError("This entry points outside the moves file.") }
        return g.slice(off, max(4, g.be24(off + 1)))
    }

    public func game(_ i: Int) throws -> Game {
        let r = rec(i)
        var x = try decodeMoves(try record(r.be32(1)))
        x.header = header(i)
        let ao = r.be32(5)
        if ao > 0, let a, ao + 14 <= a.count {
            parseItems(a.slice(ao, a.be32(ao + 10)), from: 14) { pos, n in
                let k = pos < 0 ? 0 : pos
                if k < x.nodes.count { x.nodes[k].notes.append(n) }
            }
        }
        return x
    }

    public func text(_ i: Int) throws -> GuidingText {
        let b = try record(rec(i).be32(1)).from(4)
        var p = 4, t = GuidingText()
        let ver = b.le16(0)
        func pick(_ l: [(Int, String)]) -> String { (l.first { $0.0 == 0 && !$0.1.isEmpty } ?? l.first { !$0.1.isEmpty })?.1 ?? "" }
        var titles: [(Int, String)] = []
        for _ in 0..<min(b.le16(2), 32) { let l = b.le16(p + 2); titles.append((b.le16(p), b.text(p + 4, l))); p += 4 + l }
        t.title = pick(titles)
        p += 1
        let n = b.le16(p); p += 2
        var bodies: [(Int, String)] = []
        t.isHTML = ver == 3
        for _ in 0..<min(n, 32) where p < b.count {
            let l = ver == 3 ? b.le32(p + 2) : b.le16(p + 2), s = p + (ver == 3 ? 6 : 4)
            bodies.append((b.le16(p), b.text(s, l))); p = s + l + (ver == 3 ? 4 : 0)
        }
        t.body = pick(bodies)
        return t
    }
}
