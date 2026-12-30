import Foundation

public struct Query: Equatable, Sendable {
    public var text = "", white = "", black = "", eitherColor = true, event = "", annotator = "", source = "", team = ""
    /// 0 everything, 1 texts, 2 games.
    public var only = 0
    public var yearFrom = 0, yearTo = 0, eloMin = 0, ecoFrom = "", ecoTo = "", result = "", movesMax = 0, medals = 0
    public var comment = ""
    public var position: Position?
    /// What happened in the main line; all the chosen themes must occur.
    public var material: Material?, themes: Set<Theme> = [], manoeuvre: Manoeuvre?, endgame = ""
    public init() {}
    public var isEmpty: Bool { self == Query() }
    public var needsGame: Bool { position != nil || !comment.isEmpty || material != nil || manoeuvre != nil || !themes.isEmpty || !endgame.isEmpty }

    func has(_ a: String, _ b: String) -> Bool { b.isEmpty || a.range(of: b, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    public func matches(_ h: Header) -> Bool {
        if only == (h.isText ? 2 : 1) { return false }
        if h.isText { return self == { var q = Query(); q.text = text; q.only = only; return q }() && has(h.white, text) }
        for t in text.split(separator: " ").map(String.init)
        where ![h.white, h.black, h.event, h.site, h.annotator, h.eco, h.result, h.year == 0 ? "" : "\(h.year)"].contains(where: { has($0, t) }) { return false }
        guard has(h.white, white) && has(h.black, black) || eitherColor && has(h.black, white) && has(h.white, black) else { return false }
        return (has(h.event, event) || has(h.site, event)) && has(h.annotator, annotator) && has(h.source, source) && (has(h.whiteTeam, team) || has(h.blackTeam, team))
            && (yearFrom == 0 || h.year >= yearFrom) && (yearTo == 0 || h.year > 0 && h.year <= yearTo)
            && (eloMin == 0 || max(h.whiteElo, h.blackElo) >= eloMin)
            && (ecoFrom.isEmpty || h.eco >= ecoFrom.uppercased()) && (ecoTo.isEmpty || !h.eco.isEmpty && String(h.eco.prefix(3)) <= ecoTo.uppercased())
            && (result.isEmpty || h.result == result) && (movesMax == 0 || h.moves <= movesMax) && (medals == 0 || h.medals & medals != 0)
    }
    func matches(_ g: Game) -> Bool {
        if !comment.isEmpty, !g.nodes.contains(where: { $0.notes.contains { if case .text(let t, _, _) = $0 { return has(t, comment) }; return false } }) { return false }
        return find(g) != nil
    }
    /// The node where the searched position or pattern is on the board, 0 when none was asked for, nil when the game has it not.
    public func find(_ g: Game) -> Int? {
        var at = 0
        if let position { guard let n = g.reaches(position) else { return nil }; at = n }
        if let material { guard let n = material.find(g) else { return nil }; at = n }
        if let manoeuvre { guard let n = manoeuvre.find(g) else { return nil }; at = n }
        if !themes.isEmpty || !endgame.isEmpty {
            let k = g.keys()
            for t in themes { guard let n = k.themes[t] else { return nil }; at = n }
            if !endgame.isEmpty { guard let e = k.endgames.first(where: { $0.name.hasPrefix(endgame) }) else { return nil }; at = e.node }
        }
        return at
    }
}

extension Game {
    /// The node of the main line where the pieces stand as in `p`.
    public func reaches(_ p: Position) -> Int? {
        var q = start, n = 0
        while true {
            if q.board == p.board && q.black == p.black { return n }
            guard let x = next(n) else { return nil }
            q.apply(nodes[x].move); n = x
        }
    }
}

/// Runs `body` over 0..<n on all cores in blocks; results keep their order. `cancelled` is polled between blocks.
public func parallel<T>(_ n: Int, least: Int = 64, cancelled: @escaping () -> Bool = { false }, _ body: @escaping (Int) -> T?) -> [T] {
    guard n > 0 else { return [] }
    let block = max(least, n / 256), blocks = (n + block - 1) / block
    var parts = [[T]](repeating: [], count: blocks)
    parts.withUnsafeMutableBufferPointer { p in
        nonisolated(unsafe) let p = p
        func run(_ b: Int) { if !cancelled() { p[b] = (b * block..<min(n, (b + 1) * block)).compactMap(body) } }
        #if os(WASI)
        for b in 0..<blocks { run(b) }
        #else
        DispatchQueue.concurrentPerform(iterations: blocks) { b in autoreleasepool { run(b) } }
        #endif
    }
    return Array(parts.joined())
}

public func search(_ db: Database, _ q: Query, cancelled: @escaping () -> Bool = { false }) -> [Int] {
    parallel(db.count, cancelled: cancelled) { i in
        let h = db.header(i)
        guard !h.isDeleted, q.matches(h) else { return nil }
        if q.needsGame { guard !h.isText, let g = try? db.game(i), q.matches(g) else { return nil } }
        return i
    }
}

/// Moves played from `p` in the main lines of a database, and the games that reached it.
public func reference(_ db: Database, _ p: Position, _ f: ReferenceFilter = .init(), in x: Positions? = nil, cancelled: @escaping () -> Bool = { false }) -> (moves: [BookMove], games: [Int]) {
    let known = x?.find(p) ?? (db as? GamesFile)?.find(p)
    let hits: [(Int, Move, Header)] = parallel(known?.count ?? db.count, cancelled: cancelled) { n in
        let i = known?[n].game ?? n, h = db.header(i)
        guard !h.isText, !h.isDeleted, f.matches(h) else { return nil }
        if let known { return (i, known[n].move, h) }
        guard let g = try? db.game(i), let at = g.reaches(p) else { return nil }
        return (i, g.next(at).map { g.nodes[$0].move } ?? .null, h)
    }
    return (tally(hits, p), hits.map(\.0))
}
func tally(_ hits: [(Int, Move, Header)], _ p: Position) -> [BookMove] {
    var by: [Move: (BookMove, Int, Int)] = [:]
    for (_, m, h) in hits where !m.isNull {
        var (b, sum, rated) = by[m] ?? (BookMove(move: m), 0, 0)
        b.games += 1
        if h.result == "1/2-1/2" { b.draws += 1 } else if h.result == (p.black ? "0-1" : "1-0") { b.wins += 1 } else if h.result == (p.black ? "1-0" : "0-1") { b.losses += 1 }
        let e = p.black ? h.blackElo : h.whiteElo
        if e > 0 { sum += e; rated += 1 }
        by[m] = (b, sum, rated)
    }
    let moves = by.values.map { b, s, n in var b = b; b.elo = n > 0 ? s / n : 0; return b }
    return moves.sorted { $0.games > $1.games }
}

// MARK: Reports

public struct Tally: Identifiable, Sendable {
    public var id: String, games = 0, white = 0, draws = 0, black = 0, points = 0.0, detail = ""
    public var score: Double { games == 0 ? 0 : points * 100 / Double(games) }
}

public enum Report {
    static func points(_ r: String) -> Double? { ["1-0": 1, "0-1": 0, "1/2-1/2": 0.5][r] }

    public static func players(_ hs: [Header]) -> [Tally] {
        var d: [String: (Tally, Int)] = [:]
        for h in hs where !h.isText {
            for (n, elo, w) in [(h.white, h.whiteElo, true), (h.black, h.blackElo, false)] where !n.isEmpty {
                var (t, top) = d[n] ?? (Tally(id: n), 0)
                t.games += 1; top = max(top, elo)
                if let p = points(h.result) { t.points += w ? p : 1 - p }
                d[n] = (t, top)
            }
        }
        return d.values.map { t, e in var t = t; t.detail = e > 0 ? "\(e)" : ""; return t }.sorted { ($1.games, $0.id) < ($0.games, $1.id) }
    }
    public static func group(_ hs: [Header], _ key: (Header) -> String) -> [Tally] {
        var d: [String: Tally] = [:]
        for h in hs where !h.isText {
            let k = key(h)
            if k.isEmpty { continue }
            var t = d[k] ?? Tally(id: k)
            t.games += 1
            if let p = points(h.result) { t.points += p; if p == 1 { t.white += 1 } else if p == 0 { t.black += 1 } else { t.draws += 1 } }
            d[k] = t
        }
        return d.values.sorted { $0.id < $1.id }
    }

    public struct Row: Identifiable, Sendable { public var id: String, points = 0.0, tiebreak = 0.0, played = 0, cells: [String: String] = [:] }
    /// Cross table of one event, best score first; ties by Sonneborn-Berger.
    public static func crosstable(_ hs: [Header]) -> [Row] {
        var d: [String: Row] = [:]
        let games = hs.compactMap { h in points(h.result).map { (h, $0) } }.filter { !$0.0.isText && !$0.0.white.isEmpty && !$0.0.black.isEmpty }
        for (h, p) in games {
            for (a, b, s) in [(h.white, h.black, p), (h.black, h.white, 1 - p)] {
                var r = d[a] ?? Row(id: a)
                r.points += s; r.played += 1; r.cells[b, default: ""] += s == 1 ? "1" : s == 0 ? "0" : "½"
                d[a] = r
            }
        }
        for (h, p) in games { d[h.white]!.tiebreak += p * d[h.black]!.points; d[h.black]!.tiebreak += (1 - p) * d[h.white]!.points }
        return d.values.sorted { ($1.points, $1.tiebreak, $0.id) < ($0.points, $0.tiebreak, $1.id) }
    }
}

/// Opening names by ECO range.
public func openingName(_ eco: String) -> String {
    let c = String(eco.prefix(3))
    guard c.count == 3 else { return "" }
    return ecoNames.last { $0.0 <= c && $0.0.first == c.first }?.1 ?? ""
}
private let ecoNames: [(String, String)] = [
    ("A00", "Irregular openings"), ("A01", "Larsen’s Opening"), ("A02", "Bird’s Opening"), ("A04", "Réti Opening"), ("A10", "English Opening"), ("A40", "Queen’s Pawn Game"),
    ("A43", "Old Benoni"), ("A45", "Trompowsky and Queen’s Pawn"), ("A48", "London and Torre System"), ("A50", "Indian Defences"), ("A51", "Budapest Gambit"), ("A53", "Old Indian Defence"), ("A56", "Benoni Defence"),
    ("A57", "Benko Gambit"), ("A60", "Modern Benoni"), ("A80", "Dutch Defence"), ("B00", "King’s Pawn, uncommon"), ("B01", "Scandinavian Defence"), ("B02", "Alekhine Defence"),
    ("B06", "Modern Defence"), ("B07", "Pirc Defence"), ("B10", "Caro-Kann Defence"), ("B20", "Sicilian Defence"), ("B22", "Sicilian, Alapin"), ("B23", "Sicilian, Closed"),
    ("B27", "Sicilian Defence"), ("B30", "Sicilian, Rossolimo and Sveshnikov"), ("B34", "Sicilian, Accelerated Dragon"), ("B40", "Sicilian, Kan and Taimanov"), ("B50", "Sicilian Defence"), ("B51", "Sicilian, Moscow"),
    ("B53", "Sicilian Defence"), ("B56", "Sicilian, Classical"), ("B70", "Sicilian, Dragon"), ("B80", "Sicilian, Scheveningen"), ("B90", "Sicilian, Najdorf"), ("C00", "French Defence"), ("C20", "Open Game"),
    ("C23", "Bishop’s Opening"), ("C25", "Vienna Game"), ("C30", "King’s Gambit"), ("C40", "King’s Knight Opening"), ("C41", "Philidor Defence"), ("C42", "Petroff Defence"), ("C44", "Scotch and Ponziani"),
    ("C46", "Three and Four Knights"), ("C50", "Italian Game"), ("C55", "Two Knights Defence"), ("C60", "Ruy Lopez"), ("C80", "Ruy Lopez, Open"), ("C84", "Ruy Lopez, Closed"), ("C89", "Ruy Lopez, Marshall"), ("C90", "Ruy Lopez, Closed"),
    ("D00", "Queen’s Pawn Game"), ("D06", "Queen’s Gambit"), ("D07", "Chigorin Defence"), ("D10", "Slav Defence"), ("D20", "Queen’s Gambit Accepted"), ("D30", "Queen’s Gambit Declined"), ("D32", "Tarrasch Defence"),
    ("D35", "Queen’s Gambit Declined"), ("D43", "Semi-Slav Defence"), ("D50", "Queen’s Gambit Declined, Classical"), ("D70", "Neo-Grünfeld"), ("D80", "Grünfeld Defence"), ("E00", "Catalan Opening"), ("E10", "Blumenfeld and Bogo-Indian"), ("E12", "Queen’s Indian Defence"),
    ("E20", "Nimzo-Indian Defence"), ("E60", "King’s Indian Defence"),
]
