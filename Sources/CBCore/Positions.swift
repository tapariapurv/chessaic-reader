import Foundation

/// Every position of every game of a database in memory, six bytes each, so stepping through a game can look up each position at once.
public final class Positions: Sendable {
    private let first: [Int]        // where each game begins in the lists below, and the end
    private let keys: [UInt32]
    private let moves: [UInt16]     // the move played there; 0 at the end of a game

    private let big: GamesFile?     // a file that brings its own index

    public init?(_ db: Database, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void = { _ in }) {
        big = db as? GamesFile
        if big != nil { first = [0]; keys = []; moves = []; return }
        let total = Double(db.count)
        let l: [([UInt32], [UInt16])] = parallel(db.count, cancelled: cancelled) { i in
            if i % 256 == 0 { progress(Double(i) / total) }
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
    /// The index as it was kept on disk, unless the database has changed since (`stamp` says which state of it).
    public init?(file: URL, stamp: [Int]) {
        big = nil
        guard let d = try? Data(contentsOf: file), d.count >= 32 else { return nil }
        let h: [Int64] = Self.array(d, 0, 4), n = Int(h[2]), k = Int(h[3])
        guard h[0] == Int64(stamp[0]), h[1] == Int64(stamp[1]), n > 0, k >= 0, d.count == 32 + n * 8 + k * 6 else { return nil }
        first = (Self.array(d, 32, n) as [Int64]).map { Int($0) }; keys = Self.array(d, 32 + n * 8, k); moves = Self.array(d, 32 + n * 8 + k * 4, k)
        guard first.last == k else { return nil }
    }
    public func write(to file: URL, stamp: [Int]) throws {
        var d = Data()
        ([stamp[0], stamp[1], first.count, keys.count] + first).map(Int64.init).withUnsafeBytes { d.append(contentsOf: $0) }
        keys.withUnsafeBytes { d.append(contentsOf: $0) }; moves.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: file)
    }
    private static func array<T>(_ d: Data, _ at: Int, _ n: Int) -> [T] {
        [T](unsafeUninitializedCapacity: n) { b, c in _ = d.copyBytes(to: UnsafeMutableRawBufferPointer(b), from: at..<at + n * MemoryLayout<T>.stride); c = n }
    }
    /// The index of a database file: from the folder if it is there and up to date, else built and kept there.
    public static func of(_ db: Database, path: String, folder: URL?, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void = { _ in }) -> Positions? {
        guard !(db is GamesFile), let folder, let a = try? FileManager.default.attributesOfItem(atPath: path), let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return Positions(db, cancelled: cancelled, progress: progress) }
        let stamp = [size.intValue, Int(truncatingIfNeeded: Int64(date.timeIntervalSince1970))]
        var h: UInt64 = 0xCBF29CE484222325; for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001B3 }
        let file = folder.appendingPathComponent(String(h, radix: 16) + ".positions")
        if let x = Positions(file: file, stamp: stamp), x.first.count == db.count + 1 { return x }
        guard let x = Positions(db, cancelled: cancelled, progress: progress) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try? x.write(to: file, stamp: stamp)
        return x
    }
    static func pack(_ m: Move) -> UInt16 { UInt16(m.from) | UInt16(m.to) << 6 | UInt16(m.promo) << 12 }
    static func key(_ p: Position) -> UInt32 {
        let w = unsafeBitCast(p.board, to: SIMD8<UInt64>.self); var h: UInt64 = p.black ? 0x9E3779B97F4A7C15 : 0x2545F4914F6CDD1D
        for i in 0..<8 { h = (h ^ w[i]) &* 0xFF51AFD7ED558CCD; h ^= h >> 32 }
        return UInt32(truncatingIfNeeded: h)
    }
    /// The games that reach a position, each once, with the ply and the move played there (null at the end of a game).
    public func find(_ p: Position) -> [(game: Int, ply: Int, move: Move)] {
        if let big { return big.find(p) }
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
