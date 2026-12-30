import Foundation

/// The Online Database: millions of games in one file that only ever grows at its end.
/// It is a row of blocks, one for each issue or part added: a key for every position (4 bytes), the names, one record a game, the moves (2 bytes each).
/// The keys are the position index, so nothing has to be built before the first search.
public final class GamesFile: Database, @unchecked Sendable {
    static let magic = 0x31474143, head = 32, record = 36   // "CAG1"
    struct Block { var b: Bytes, first: Int, games: Int, entries: Int, issue: Int, last: Bool, words: [String], records: Int, moves: Int }

    public let url: URL
    public var name: String { url.deletingPathExtension().lastPathComponent }
    public let count: Int
    let blocks: [Block]
    public let size: Int    // where the last whole block ends

    public init(_ url: URL) throws {
        self.url = url
        let b = try Bytes(file: url); var l: [Block] = [], at = 0, n = 0
        while at + Self.head <= b.count, b.le32(at) == Self.magic {
            let total = b.le32(at + 4), g = b.le32(at + 8), s = b.le32(at + 12), text = b.le32(at + 16), k = b.le32(at + 20)
            let words = Self.head + k * 4, records = words + (s + 1) * 4, moves = records + g * Self.record, chars = moves + k * 2
            guard total > 0, at + total <= b.count, chars + text <= total else { break }   // the rest of a download that was cut off
            let x = b.slice(at, total)
            l.append(Block(b: x, first: n, games: g, entries: k, issue: b.le32(at + 24), last: b.le32(at + 28) == 1, words: (0..<s).map { i in
                let a = x.le32(words + i * 4); return String(decoding: UnsafeRawBufferPointer(start: x.base + chars + a, count: max(0, min(x.le32(words + i * 4 + 4), text) - a)), as: UTF8.self)
            }, records: records, moves: moves))
            at += total; n += g
        }
        blocks = l; count = n; size = at
    }
    /// The issues of The Week in Chess that are in the file as a whole.
    public var issues: [Int] { Set(blocks.filter(\.last).map(\.issue)).sorted() }
    /// The day of the newest game.
    public var newest: Int { let today = 4000 << 9; return blocks.map { x in (0..<x.games).reduce(0) { let d = x.b.le32(x.records + $1 * Self.record + 4); return d < today ? max($0, d) : $0 } }.max() ?? 0 }

    private func find(_ i: Int) -> (Block, Int) {
        var a = 0, z = blocks.count
        while z - a > 1 { let m = (a + z) / 2; if blocks[m].first <= i { a = m } else { z = m } }
        return (blocks[a], blocks[a].records + (i - blocks[a].first) * Self.record)
    }
    private func span(_ x: Block, _ r: Int) -> Range<Int> {
        let a = x.b.le32(r), z = r + Self.record < x.moves ? x.b.le32(r + Self.record) : x.entries
        return a..<max(a, min(z, x.entries))
    }
    public func header(_ i: Int) -> Header {
        let (x, r) = find(i), b = x.b; var h = Header()
        func w(_ o: Int) -> String { let k = b.le16(r + o); return k < x.words.count ? x.words[k] : "" }
        h.id = i; h.date = b.le32(r + 4); h.white = w(16); h.black = w(18); h.event = w(20); h.site = w(22); h.eco = w(24)
        h.result = Self.results[min(b.u8(r + 26), 3)]; h.whiteElo = b.le16(r + 28); h.blackElo = b.le16(r + 30); h.round = b.le16(r + 32); h.subround = b.le16(r + 34)
        h.moves = span(x, r).count / 2
        return h
    }
    static let results = ["*", "1-0", "0-1", "1/2-1/2"]
    /// The players' FIDE numbers, 0 when unknown.
    public func fide(_ i: Int) -> (white: Int, black: Int) { let (x, r) = find(i); return (x.b.le32(r + 8), x.b.le32(r + 12)) }
    public func game(_ i: Int) throws -> Game {
        let (x, r) = find(i), s = span(x, r); var g = Game(), p = g.start, n = 0
        g.header = header(i)
        if x.issue > 0 { g.header.source = "The Week in Chess \(x.issue)" }
        let f = fide(i)
        if f.white > 0 { g.header.extra.append(("WhiteFideId", "\(f.white)")) }
        if f.black > 0 { g.header.extra.append(("BlackFideId", "\(f.black)")) }
        for e in s.dropLast() {
            let k = UInt16(x.b.le16(x.moves + e * 2))
            guard let m = p.legalMoves().first(where: { Positions.pack($0) == k }) else { throw CBError("This game could not be read.") }
            n = g.add(m, to: n); p.apply(m)
        }
        return g
    }
    /// The first time each game reaches a position, by looking through the keys of all blocks.
    func find(_ p: Position) -> [(game: Int, ply: Int, move: Move)] {
        let k = Positions.key(p), legal = Dictionary(p.legalMoves().map { (Positions.pack($0), $0) }, uniquingKeysWith: { a, _ in a })
        return parallel(blocks.count, least: 1) { n -> [(game: Int, ply: Int, move: Move)]? in
            let x = self.blocks[n], keys = UnsafeBufferPointer(start: (x.b.base + Self.head).assumingMemoryBound(to: UInt32.self), count: x.entries)
            var out: [(game: Int, ply: Int, move: Move)] = [], g = -1
            for e in 0..<x.entries where keys[e] == k {
                let m = UInt16(x.b.le16(x.moves + e * 2))
                var a = max(g, 0), z = x.games
                while z - a > 1 { let c = (a + z) / 2; if x.b.le32(x.records + c * Self.record) <= e { a = c } else { z = c } }
                if a == g { continue }
                guard let move = m == 0 ? .null : legal[m] else { continue }
                g = a; out.append((x.first + a, e - x.b.le32(x.records + a * Self.record), move))
            }
            return out
        }.flatMap { $0 }
    }
    /// Tells the same game from two sources: day, last position and the start of both names.
    fileprivate static func mark(_ white: String, _ black: String, _ date: Int, _ last: UInt32) -> UInt64 {
        var h = 0xCBF29CE484222325 ^ UInt64(last) ^ UInt64(date) << 32
        for s in [white, black] { for c in s.utf8.prefix(4) { h = (h ^ UInt64(c | 32)) &* 0x100000001B3 }; h = h &* 31 }
        return h
    }
    fileprivate func marks() -> Set<UInt64> {
        var s = Set<UInt64>(minimumCapacity: count)
        for x in blocks { for g in 0..<x.games {
            let r = x.records + g * Self.record, e = span(x, r)
            s.insert(Self.mark(x.words[x.b.le16(r + 16)], x.words[x.b.le16(r + 18)], x.b.le32(r + 4), UInt32(x.b.le32(Self.head + (e.upperBound - 1) * 4))))
        } }
        return s
    }
}

/// Adds games to a GamesFile. Games that are there already, or that do not begin from the usual position, are left out.
public final class GamesWriter {
    public let url: URL
    private var seen: Set<UInt64> = []
    /// ponytail: names have 16-bit numbers in a block, and 15,000 games cannot have more than 65,535 names between them.
    static let most = 15000

    public init(_ url: URL) throws {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { try Data().write(to: url); return }
        let f = try GamesFile(url), all = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        seen = f.marks()
        if let all, all.intValue > f.size {   // what an interrupted download left behind
            guard f.size > 0, let h = fopen(url.path, "r+b") else { throw CBError("“\(f.name)” is not a database this app can read.") }
            ftruncate(fileno(h), off_t(f.size)); fclose(h)
        }
    }
    /// Adds the games of a PGN file and tells how many were new.
    public func add(_ pgn: URL, issue: Int = 0) throws -> Int {
        let db = try PGNDatabase(pgn); var n = 0
        for a in stride(from: 0, to: db.count, by: Self.most) { n += try add(db, a..<min(db.count, a + Self.most), issue) }
        return n
    }
    /// Notes that all games of an issue have arrived: an empty block with its number.
    public func finish(issue: Int) throws { _ = try write(issue: issue, last: true, games: 0, words: [], keys: [], records: Data(), moves: []) }
    private func add(_ db: PGNDatabase, _ part: Range<Int>, _ issue: Int) throws -> Int {
        struct Line { var h: Header, keys: [UInt32], moves: [UInt16] }
        let usual = Positions.key(.start)
        let lines: [Line] = parallel(part.count) { i in
            guard let g = try? db.game(part.lowerBound + i), g.nodes.count > 1, Positions.key(g.start) == usual else { return nil }
            var l = Line(h: g.header, keys: [usual], moves: [])
            g.walk { _, _, m, q in if m.isNull { return false }; l.keys.append(Positions.key(q)); l.moves.append(Positions.pack(m)); return true }
            l.moves.append(0)
            return l
        }
        var words: [String: Int] = ["": 0], list = [""], keys: [UInt32] = [], moves: [UInt16] = [], records = Data(), games = 0
        func put(_ v: Int, _ size: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { records.append(contentsOf: $0.prefix(size)) } }
        func word(_ s: String) -> Int { if let n = words[s] { return n }; words[s] = list.count; list.append(s); return list.count - 1 }
        for l in lines where l.keys.count > 1 && seen.insert(GamesFile.mark(l.h.white, l.h.black, l.h.date, l.keys.last!)).inserted {
            func id(_ k: String) -> Int { Int(l.h.extra.first { $0.0 == k }?.1 ?? "") ?? 0 }
            put(keys.count, 4); put(l.h.date, 4); put(id("WhiteFideId"), 4); put(id("BlackFideId"), 4)
            for s in [l.h.white, l.h.black, l.h.event, l.h.site, l.h.eco] { put(word(s), 2) }
            put(GamesFile.results.firstIndex(of: l.h.result) ?? 0, 2)
            for v in [l.h.whiteElo, l.h.blackElo, l.h.round, l.h.subround] { put(min(max(v, 0), 65535), 2) }
            keys += l.keys; moves += l.moves; games += 1
        }
        return games == 0 ? 0 : try write(issue: issue, last: false, games: games, words: list, keys: keys, records: records, moves: moves)
    }
    private func write(issue: Int, last: Bool, games: Int, words: [String], keys: [UInt32], records: Data, moves: [UInt16]) throws -> Int {
        var text = Data(), ends: [UInt32] = [0]
        for s in words { text.append(contentsOf: s.utf8); ends.append(UInt32(text.count)) }
        var d = Data(), total = GamesFile.head + keys.count * 6 + ends.count * 4 + records.count + text.count
        let pad = (4 - total % 4) % 4; total += pad
        [GamesFile.magic, total, games, words.count, text.count, keys.count, issue, last ? 1 : 0].map { UInt32($0) }.withUnsafeBytes { d.append(contentsOf: $0) }
        keys.withUnsafeBytes { d.append(contentsOf: $0) }; ends.withUnsafeBytes { d.append(contentsOf: $0) }; d.append(records)
        moves.withUnsafeBytes { d.append(contentsOf: $0) }; d.append(text); d.append(Data(count: pad))
        guard let h = fopen(url.path, "ab") else { throw CBError("The Online Database could not be written.") }
        let ok = d.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, h) } == d.count
        guard fclose(h) == 0, ok else { throw CBError("The disk is full, so the games could not be saved.") }
        return games
    }
}
