import Foundation

/// Every position of every game of a database in memory, six bytes each, so stepping through a game can look up each position at once.
public final class Positions: Sendable {
    private let first: [Int]        // where each game begins in the lists below, and the end
    private let keys: [UInt32]
    private let moves: [UInt16]     // the move played there; 0 at the end of a game

    public init?(_ db: Database, cancelled: @escaping () -> Bool = { false }) {
        let l: [([UInt32], [UInt16])] = parallel(db.count, cancelled: cancelled) { i in
            guard let g = try? db.game(i), !g.header.isText, !g.header.isDeleted else { return ([], []) }
            var k = [Self.key(g.start)], m: [UInt16] = []
            g.walk { _, _, x, q in k.append(Self.key(q)); m.append(Self.pack(x)); return true }
            return (k, m + [0])
        }
        if cancelled() { return nil }
        var at = [0], n = 0; at.reserveCapacity(l.count + 1)
        for x in l { n += x.0.count; at.append(n) }
        first = at; keys = l.flatMap(\.0); moves = l.flatMap(\.1)
    }
    private static func pack(_ m: Move) -> UInt16 { UInt16(m.from) | UInt16(m.to) << 6 | UInt16(m.promo) << 12 }
    private static func key(_ p: Position) -> UInt32 {
        let w = unsafeBitCast(p.board, to: SIMD8<UInt64>.self); var h: UInt64 = p.black ? 0x9E3779B97F4A7C15 : 0x2545F4914F6CDD1D
        for i in 0..<8 { h = (h ^ w[i]) &* 0xFF51AFD7ED558CCD; h ^= h >> 32 }
        return UInt32(truncatingIfNeeded: h)
    }
    /// The games that reach a position, each once, with the ply and the move played there (null at the end of a game).
    public func find(_ p: Position) -> [(game: Int, ply: Int, move: Move)] {
        let k = Self.key(p); var at: [Int] = []
        keys.withUnsafeBufferPointer { b in for i in 0..<b.count where b[i] == k { at.append(i) } }
        // A move that is not legal here gives away the rare other position with the same short key.
        let legal = Dictionary(p.legalMoves().map { (Self.pack($0), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [(game: Int, ply: Int, move: Move)] = [], g = 0
        for i in at {
            if i >= first[g + 1] {   // the last game that begins at or before i
                var a = g, b = first.count - 1
                while b - a > 1 { let m = (a + b) / 2; if first[m] <= i { a = m } else { b = m } }
                g = a
            }
            if out.last?.game == g { continue }
            guard let m = moves[i] == 0 ? .null : legal[moves[i]] else { continue }
            out.append((g, i - first[g], m))
        }
        return out
    }
}
