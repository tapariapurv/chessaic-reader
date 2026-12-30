import Foundation

public struct BookMove: Sendable {
    public var move: Move, games = 0, wins = 0, draws = 0, losses = 0, elo = 0, symbol = "", main = false, avoid = false, cp: Int?, mate: Int?
    public init(move: Move) { self.move = move }
    public var total: Int { wins + draws + losses }
    /// Score in per cent for the side that plays the move.
    public var score: Double { total == 0 ? 0 : (Double(wins) + Double(draws) / 2) * 100 / Double(total) }
}

/// ChessBase opening book (.ctg with .cto and .ctb).
public final class CTGBook {
    let pages: Bytes, slots: Bytes, slotCount: Int, low: Int, high: Int
    public let name: String

    public init(_ url: URL) throws {
        let stem = url.deletingPathExtension()
        let title = stem.lastPathComponent
        func f(_ e: String) throws -> Bytes {
            if let b = try? Bytes(file: stem.appendingPathExtension(e)) { return b }
            if let b = try? Bytes(file: stem.appendingPathExtension(e.uppercased())) { return b }
            throw CBError("The book file “\(title).\(e)” is missing.")
        }
        let s = try f("cto"), b = try f("ctb"), n = s.be32(4)
        name = title; pages = try f("ctg"); slots = s; slotCount = n; low = b.be32(4); high = b.be32(8)
        guard s.be32(0) == 0x100001, b.be32(0) == 0xc0001, 16 + n * 4 <= s.count else { throw CBError("“\(title)” is not a ChessBase book.") }
    }

    private struct Entry { var moves: Bytes, stats: Bytes }

    /// The stored form always has White to move, and the king on files e–h when nobody may castle.
    static func normalize(_ p: Position) -> (Position, flipped: Bool, mirrored: Bool) {
        var q = p
        if p.black {
            for s in 0..<64 { let x = p.board[s]; q.board[s / 8 * 8 + 7 - s % 8] = x == 0 ? 0 : x ^ 8 }
            q.castling = p.castling >> 2 | (p.castling & 3) << 2; q.black = false
        }
        let mirror = q.castling == 0 && (q.kingSquare(false) ?? 63) < 32
        if mirror {
            let r = q
            for s in 0..<64 { q.board[(7 - s / 8) * 8 + s % 8] = r.board[s] }
            if q.ep >= 0 { q.ep = 7 - q.ep }
        }
        // En passant counts only when the capture is legal.
        if q.ep >= 0, !q.legalMoves().contains(where: { q.at(Int($0.from)) == 6 && Int($0.to) / 8 == q.ep && $0.from / 8 != $0.to / 8 && q.at(Int($0.to)) == 0 }) { q.ep = -1 }
        return (q, p.black, mirror)
    }

    static func keys(_ p: Position) -> [[UInt8]] {
        var bits: [UInt8] = []
        func put(_ v: Int, _ n: Int) { for i in (0..<n).reversed() { bits.append(UInt8(v >> i & 1)) } }
        for s in 0..<64 {
            let x = p.at(s), c = x >> 3
            switch x & 7 {
            case 1: put(0b100000 | c, 6); case 2: put(0b100010 | c, 6); case 3: put(0b10010 | c, 5)
            case 4: put(0b10100 | c, 5); case 5: put(0b10110 | c, 5); case 6: put(0b110 | c, 3)
            default: put(0, 1)
            }
        }
        let tail = (p.ep >= 0 ? 3 : 0) + (p.castling != 0 ? 4 : 0)
        let rem = (bits.count + tail) % 8
        func finish(_ pad: Int) -> [UInt8] {
            var b = bits + [UInt8](repeating: 0, count: pad)
            func put(_ v: Int, _ n: Int) { for i in (0..<n).reversed() { b.append(UInt8(v >> i & 1)) } }
            if p.ep >= 0 { put(p.ep, 3) }
            if p.castling != 0 {   // black O-O, black O-O-O, white O-O, white O-O-O
                for r in [8, 4, 2, 1] { b.append(p.castling & r != 0 ? 1 : 0) }
            }
            var k = [UInt8(b.count / 8 + 1) | (p.castling != 0 ? 0x40 : 0) | (p.ep >= 0 ? 0x20 : 0)]
            for i in stride(from: 0, to: b.count, by: 8) { k.append(b[i..<i + 8].reduce(0) { $0 << 1 | $1 }) }
            return k
        }
        if rem != 0 { return [finish(8 - rem)] }
        if tail == 0 { return [finish(8)] }
        return p.ep >= 0 && p.castling == 0 ? [finish(0), finish(8)] : [finish(0)]
    }

    private func find(_ key: [UInt8]) -> Entry? {
        var state = 0, sum: UInt32 = 0
        for b in key { for n in [Int(b & 15), Int(b >> 4)] { state = (state + (15 - n) * 4 + 1) & 63; sum &+= BookTables.hash[state] } }
        for b in 0..<31 {
            let mask = 1 << b - 1, slot = Int(truncatingIfNeeded: sum) & mask + mask
            if slot < low { continue }
            if slot < slotCount, case let raw = slots.be32(16 + slot * 4), UInt32(truncatingIfNeeded: raw) != .max, let e = search(pages.slice((raw + 1) * 4096, 4096), key) { return e }
            if slot >= high { break }
        }
        return nil
    }
    private func search(_ pg: Bytes, _ key: [UInt8]) -> Entry? {
        var p = 4
        for _ in 0..<pg.be16(0) {
            let k = pg.u8(p) & 31, m = pg.u8(p + k)
            guard k >= 2, m >= 1, p + k + m + 33 <= pg.count else { return nil }
            if k == key.count, (0..<k).allSatisfy({ pg.u8(p + $0) == Int(key[$0]) }) {
                return Entry(moves: pg.slice(p + k + 1, m - 1), stats: pg.slice(p + k + m, 33))
            }
            p += k + m + 33
        }
        return nil
    }
    private func lookup(_ p: Position) -> Entry? { for k in Self.keys(p) { if let e = find(k) { return e } }; return nil }

    public func moves(_ pos: Position) -> [BookMove] {
        let (p, flipped, mirrored) = Self.normalize(pos)
        guard let e = lookup(p) else { return [] }
        let legal = p.legalMoves()
        var out: [BookMove] = []
        for i in stride(from: 0, to: e.moves.count - 1, by: 2) {
            let c = BookTables.moves[e.moves.u8(i)]
            guard c != 0 else { continue }
            let pieces = (0..<64).filter { p.at($0) == c >> 9 }, o = c >> 6 & 7
            guard o < pieces.count else { continue }
            let f = pieces[o], t = sq((f / 8 + c >> 3 & 7) & 7, (f % 8 + c & 7) & 7)
            guard let m = legal.first(where: { $0.from == f && $0.to == t }) else { continue }
            func real(_ s: UInt8) -> Int { var a = Int(s) / 8, b = Int(s) % 8; if mirrored { a = 7 - a }; if flipped { b = 7 - b }; return sq(a, b) }
            var b = BookMove(move: Move(real(m.from), real(m.to), promo: Int(m.promo), castle: m.castle))
            let sym = ["", "!", "?", "!!", "??", "!?", "?!"], n = e.moves.u8(i + 1) & 31
            b.symbol = n < sym.count ? sym[n] : ""
            // Statistics live in the position the move leads to, seen from the other side.
            if let s = lookup(Self.normalize(p.after(m)).0)?.stats {
                b.games = s.be24(0); b.losses = s.be24(3); b.wins = s.be24(6); b.draws = s.be24(9)
                let rated = s.be24(23)
                b.elo = rated > 0 ? s.be32(26) / rated : 0
                b.main = s.u8(30) & 0x80 != 0; b.avoid = s.u8(30) & 0x40 != 0
            }
            out.append(b)
        }
        return out.sorted { $0.games > $1.games }
    }
}
