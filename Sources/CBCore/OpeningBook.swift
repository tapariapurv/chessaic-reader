import Foundation

/// The book that comes with the app: how often masters played each move and how it went.
/// Records of 20 bytes, sorted: position key (4), move (2), average Elo (2), White wins, draws, Black wins (4 each).
public final class OpeningBook {
    static let size = 20
    let b: Bytes
    public init(_ url: URL) throws { b = try Bytes(file: url) }

    public func moves(_ p: Position) -> [BookMove] {
        let k = Int(truncatingIfNeeded: Positions.key(p)), n = b.count / Self.size
        func key(_ i: Int) -> Int { b.le32(i * Self.size) }
        var lo = 0, hi = n
        while lo < hi { let m = (lo + hi) / 2; if UInt32(truncatingIfNeeded: key(m)) < UInt32(truncatingIfNeeded: k) { lo = m + 1 } else { hi = m } }
        let legal = Dictionary(p.legalMoves().map { (Int(Positions.pack($0)), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [BookMove] = []
        while lo < n, UInt32(truncatingIfNeeded: key(lo)) == UInt32(truncatingIfNeeded: k) {
            let at = lo * Self.size; lo += 1
            guard let m = legal[b.le16(at + 4)] else { continue }
            var x = BookMove(move: m); let w = b.le32(at + 8), l = b.le32(at + 16)
            x.elo = b.le16(at + 6); x.draws = b.le32(at + 12); x.wins = p.black ? l : w; x.losses = p.black ? w : l; x.games = x.total
            out.append(x)
        }
        return out.sorted { $0.games > $1.games }
    }

    #if !os(WASI)
    /// Makes the book from databases: games of two masters, the first 40 half-moves, moves played at least `least` times.
    public static func build(_ dbs: [Database], least: Int) -> Data {
        var all: [UInt64: (elo: Int, w: Int, d: Int, l: Int)] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: dbs.count) { i in
            var mine: [(UInt64, Int, String)] = []
            for g in 0..<dbs[i].count {
                let h = dbs[i].header(g)
                guard h.whiteElo >= 2200, h.blackElo >= 2200, ["1-0", "0-1", "1/2-1/2", "½-½"].contains(h.result), let game = try? dbs[i].game(g), game.start == .start else { continue }
                var p = game.start, n = 0
                game.walk { _, _, m, q in
                    mine.append((UInt64(Positions.key(p)) << 16 | UInt64(Positions.pack(m)), p.black ? h.blackElo : h.whiteElo, h.result)); p = q; n += 1; return n < 40
                }
            }
            lock.lock(); defer { lock.unlock() }
            for (k, e, r) in mine { var x = all[k] ?? (0, 0, 0, 0); x.elo += e; if r == "1-0" { x.w += 1 } else if r == "0-1" { x.l += 1 } else { x.d += 1 }; all[k] = x }
        }
        var out = Data()
        func put(_ v: Int, _ n: Int) { for i in 0..<n { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        for (k, x) in all.filter({ $0.value.w + $0.value.d + $0.value.l >= least }).sorted(by: { $0.key < $1.key }) {
            put(Int(k >> 16), 4); put(Int(k & 0xffff), 2); put(x.elo / (x.w + x.d + x.l), 2); put(x.w, 4); put(x.d, 4); put(x.l, 4)
        }
        return out
    }
    #endif
}
