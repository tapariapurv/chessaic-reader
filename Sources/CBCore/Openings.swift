import Foundation

// MARK: Names

/// Opening names by position, from the lichess chess-openings tables (CC0), so transpositions are found.
public enum Openings {
    struct Spot: Hashable { let board: SIMD64<UInt8>, black: Bool; init(_ p: Position) { board = p.board; black = p.black } }
    nonisolated(unsafe) private static var book: [Spot: (eco: String, name: String)] = [:]
    /// Reads "ECO <tab> name <tab> moves" lines. Call once, before the first look-up.
    public static func load(_ tsv: String) {
        var d: [Spot: (eco: String, name: String)] = [:]
        for line in tsv.split(whereSeparator: \.isNewline) {
            let c = line.split(separator: "\t").map(String.init)
            guard c.count == 3, c[0].count == 3, var p = Optional(Position.start) else { continue }
            var ok = true
            for w in c[2].split(separator: " ") where w.last != "." { guard let m = p.parseSAN(String(w)) else { ok = false; break }; p.apply(m) }
            if ok { d[Spot(p)] = (c[0], c[1].replacingOccurrences(of: "Defense", with: "Defence").replacingOccurrences(of: "'", with: "’")) }
        }
        book = d
    }
    public static var isLoaded: Bool { !book.isEmpty }
    public static func name(_ p: Position) -> (eco: String, name: String)? { book[Spot(p)] }
    /// The last named position of the main line.
    public static func classify(_ g: Game) -> (eco: String, name: String, ply: Int)? {
        guard g.start.board == Position.start.board else { return nil }
        var r: (String, String, Int)?, ply = 0
        g.walk { _, _, _, q in ply += 1; if let e = book[Spot(q)] { r = (e.eco, e.name, ply) }; return ply < 40 }
        return r
    }
    /// "Sicilian Defence: Najdorf Variation, English Attack" without what follows the first comma.
    public static func family(_ name: String) -> String { String(name.prefix { $0 != "," }) }
}

// MARK: Filters

public enum Speed: Int, CaseIterable, Codable, Sendable {
    case classical, rapid, blitz, bullet, correspondence
    public var name: String { "\(self)".capitalized }
    /// From the time control when the game states one, else from the name of the event. Classical when nothing says otherwise.
    public static func of(_ h: Header) -> Speed {
        if let t = h.extra.first(where: { $0.0 == "TimeControl" })?.1, let c = t.split(separator: ":").first {
            if c.contains("/") { let p = c.split(separator: "/"); if p.count == 2, let s = Int(p[1].prefix { $0.isNumber }) { return s >= 86400 ? .correspondence : s < 600 ? .blitz : s < 3600 ? .rapid : .classical } }
            let p = c.split(separator: "+").map { Int($0) }
            if let base = p.first ?? nil { let s = base + 40 * ((p.count > 1 ? p[1] : 0) ?? 0); return s < 180 ? .bullet : s < 600 ? .blitz : s < 3600 ? .rapid : .classical }
        }
        let e = (h.event + " " + h.site).lowercased()
        return e.contains("bullet") ? .bullet : e.contains("blitz") ? .blitz : e.contains("rapid") || e.contains("active") ? .rapid : e.contains("corr") || e.contains("iccf") || e.contains("email") ? .correspondence : .classical
    }
}

public struct ReferenceFilter: Hashable, Codable, Sendable {
    /// `color` 0 either, 1 the player has White, 2 Black.
    public var player = "", color = 0, yearFrom = 0, yearTo = 0, eloMin = 0, speeds: Set<Speed> = []
    public init() {}
    public var isEmpty: Bool { self == ReferenceFilter() }
    public func matches(_ h: Header) -> Bool {
        if !player.isEmpty {
            let q = Query(), w = q.has(h.white, player), b = q.has(h.black, player)
            guard color == 0 ? w || b : color == 1 ? w : b else { return false }
        }
        return (yearFrom == 0 || h.year >= yearFrom) && (yearTo == 0 || h.year > 0 && h.year <= yearTo)
            && (eloMin == 0 || min(h.whiteElo, h.blackElo) >= eloMin) && (speeds.isEmpty || speeds.contains(.of(h)))
    }
}

// MARK: Report

/// Everything a database says about an opening position.
public struct OpeningReport: Sendable {
    public struct Line: Identifiable, Sendable { public var id: Int, moves: [Move], tally: Tally }
    public struct Plan: Identifiable, Sendable { public var id: String { text }; public let text: String, games: Int, score: Double, example: (game: Int, node: Int) }
    public struct Model: Identifiable, Sendable { public let id: Int, node: Int, header: Header }
    public let position: Position, name: String, all: Tally, moves: [BookMove], games: [Int]
    public let lines: [Line], white: [Plan], black: [Plan], models: [Model], years: [Tally], ratings: [Tally], players: [Tally], themes: [Tally], endgames: [Tally]
    /// Mean length in moves, share of draws before move 25, and the first game that is dated.
    public let length: Int, shortDraws: Double, first: Header?
    /// How many games the database has with this position, when the report studies only an even sample of them.
    public var sampledFrom: Int? = nil
}

private func add(_ t: inout Tally, _ r: String) {
    t.games += 1
    if let p = Report.points(r) { t.points += p; if p == 1 { t.white += 1 } else if p == 0 { t.black += 1 } else { t.draws += 1 } }
}

/// The routes the pieces of each side take in the next moves: "Nb1-d2-f1", "h2-h4". Exchanges and castling are named as such.
func routes(_ g: Game, from n: Int, plies: Int) -> [(text: String, black: Bool, node: Int)] {
    var p = g.position(at: n), x = n, live: [Int: String] = [:], out: [(String, Bool, Int)] = [], left = plies
    while left > 0, let y = g.next(x) {
        let m = g.nodes[y].move, a = Int(m.from), b = Int(m.to), k = kind(p.board[a])
        if m.castle { out.append((b / 8 == 6 ? "O-O" : "O-O-O", p.black, y)) }
        else if !m.isNull {
            let takes = p.board[b] != 0 || k == 6 && a / 8 != b / 8
            live[b] = nil   // whatever stood there is gone
            let route = (live.removeValue(forKey: a) ?? (k == 6 ? "" : String(kindLetters[k])) + squareName(a)) + (takes ? "x" : "-") + squareName(b)
            // A capture ends a route: what comes after it is no longer the same plan.
            if !takes { live[b] = route }
            out.append((route, p.black, y))
        }
        p.apply(m); x = y; left -= 1
    }
    return out
}

/// The commonest routes, longer ones first when nearly as common, each shown once.
func plans(_ all: [(route: String, game: Int, node: Int, points: Double?)], games: Int, limit: Int = 8) -> [OpeningReport.Plan] {
    var d: [String: (n: Int, p: Double, scored: Int, at: (Int, Int))] = [:]
    for r in all { var x = d[r.route] ?? (0, 0, 0, (r.game, r.node)); x.n += 1; if let p = r.points { x.p += p; x.scored += 1 }; d[r.route] = x }
    let least = max(2, games / 50)
    func steps(_ s: String) -> Double { Double(s.count { $0 == "-" || $0 == "x" }) }
    let ranked = d.filter { $0.value.n >= least }.sorted { (Double($0.value.n) * steps($0.key), $1.key) > (Double($1.value.n) * steps($1.key), $0.key) }
    var out: [OpeningReport.Plan] = []
    for (t, x) in ranked where !out.contains(where: { $0.text.hasPrefix(t) || t.hasPrefix($0.text) }) {
        out.append(.init(text: t, games: x.n, score: x.scored == 0 ? 0 : x.p * 100 / Double(x.scored), example: x.at))
        if out.count == limit { break }
    }
    return out
}

public func openingReport(_ db: Database, _ p: Position, _ f: ReferenceFilter = .init(), in x: Positions? = nil, cancelled: @escaping () -> Bool = { false }) -> OpeningReport? {
    struct Hit { var i: Int, node: Int, h: Header, line: [Move], routes: [(text: String, black: Bool, node: Int)], keys: GameKeys, plies: Int }
    // ponytail: every game is replayed, so very common positions use every n-th game; store themes in the index if exact counts matter
    let found = (x?.find(p) ?? (db as? GamesFile)?.find(p))?.map(\.game), step = max(1, (found?.count ?? 0) / 3000)
    let known = found.map { f in stride(from: 0, to: f.count, by: step).map { f[$0] } }
    let hits: [Hit] = parallel(known?.count ?? db.count, cancelled: cancelled) { n in
        let i = known?[n] ?? n, h = db.header(i)
        guard !h.isText, !h.isDeleted, f.matches(h), let g = try? db.game(i), let n = g.reaches(p) else { return nil }
        let m = g.mainline
        return Hit(i: i, node: n, h: h, line: m.drop { $0 <= n }.prefix(12).map { g.nodes[$0].move }, routes: routes(g, from: n, plies: 24), keys: g.keys(), plies: m.count)
    }
    guard !hits.isEmpty, !cancelled() else { return nil }
    var all = Tally(id: "All"), years: [Int: Tally] = [:], bands: [Int: Tally] = [:], players: [String: Tally] = [:], themes: [Theme: Tally] = [:], ends: [String: Tally] = [:], short = 0, length = 0
    for x in hits {
        let r = x.h.result, pts = Report.points(r)
        add(&all, r); length += x.plies
        if r == "1/2-1/2", x.plies < 50 { short += 1 }
        if x.h.year > 0 { add(&years[x.h.year, default: Tally(id: "\(x.h.year)")], r) }
        let elo = (x.h.whiteElo + x.h.blackElo) / 2
        if x.h.whiteElo > 0, x.h.blackElo > 0 { let b = elo < 1600 ? 0 : min(6, (elo - 1600) / 200 + 1); add(&bands[b, default: Tally(id: ["Below 1600", "1600–1799", "1800–1999", "2000–2199", "2200–2399", "2400–2599", "2600 and above"][b])], r) }
        // Players who chose this position: the side that made the last move into it.
        let who = p.black ? x.h.white : x.h.black
        if !who.isEmpty { var t = players[who] ?? Tally(id: who); t.games += 1; if let pts { t.points += p.black ? pts : 1 - pts }; t.detail = String(max(Int(t.detail) ?? 0, p.black ? x.h.whiteElo : x.h.blackElo)); players[who] = t }
        for (t, n) in x.keys.themes where n > x.node { add(&themes[t, default: Tally(id: t.name)], r) }
        for e in Set(x.keys.endgames.map { String($0.name.prefix { $0 != ":" }) }) { add(&ends[e, default: Tally(id: e)], r) }
    }
    // Main lines: follow the branches that keep at least a tenth of the games.
    var lines: [OpeningReport.Line] = []
    func grow(_ path: [Move], _ l: [Hit]) {
        let k = path.count, next = Dictionary(grouping: l.filter { $0.line.count > k }) { $0.line[k] }.sorted { ($0.value.count, $1.key.uci) > ($1.value.count, $0.key.uci) }
        let keep = next.filter { $0.value.count >= max(2, hits.count / 12) }
        if keep.isEmpty || k >= 12 { if !path.isEmpty { var t = Tally(id: "\(lines.count)"); l.forEach { add(&t, $0.h.result) }; lines.append(.init(id: lines.count, moves: path, tally: t)) }; return }
        keep.forEach { grow(path + [$0.key], $0.value) }
    }
    grow([], hits)
    lines.sort { $0.tally.games > $1.tally.games }
    func plan(_ blk: Bool) -> [OpeningReport.Plan] {
        plans(hits.flatMap { x -> [(route: String, game: Int, node: Int, points: Double?)] in
            let s = Report.points(x.h.result).map { blk ? 1 - $0 : $0 }
            var seen = Set<String>()
            return x.routes.filter { $0.black == blk && seen.insert($0.text).inserted }.map { ($0.text, x.i, $0.node, s) }
        }, games: hits.count)
    }
    // Model games: strong players, a clear result, long enough to show the plans.
    func worth(_ x: Hit) -> Double { Double(min(x.h.whiteElo, x.h.blackElo)) + (x.h.medals != 0 ? 150 : 0) + (30...110 ~= x.plies ? 100 : 0) + (x.h.result == "1/2-1/2" || x.h.result == "*" ? -400 : 0) }
    let best = hits.sorted { (worth($0), $1.i) > (worth($1), $0.i) }
    let models = (best.filter { $0.h.result == "1-0" }.prefix(5) + best.filter { $0.h.result == "0-1" }.prefix(5)).sorted { worth($0) > worth($1) }
    var name = Openings.name(p)?.name ?? "", at = hits[0]
    if name.isEmpty, let g = try? db.game(at.i) { var n = 0; g.walk { x, _, _, q in if let e = Openings.name(q) { name = e.name }; n = x; return n != at.node }; at = hits[0] }
    if name.isEmpty { name = openingName(hits[0].h.eco) }
    var report = OpeningReport(position: p, name: name, all: all, moves: tally(hits.map { ($0.i, $0.line.first ?? .null, $0.h) }, p), games: hits.map(\.i),
        lines: Array(lines.prefix(10)), white: plan(false), black: plan(true), models: models.map { .init(id: $0.i, node: $0.node, header: $0.h) },
        years: years.sorted { $0.key < $1.key }.map(\.value), ratings: bands.sorted { $0.key < $1.key }.map(\.value),
        players: Array(players.values.sorted { ($0.games, $1.id) > ($1.games, $0.id) }.prefix(12)),
        themes: themes.values.sorted { $0.games > $1.games }, endgames: ends.values.sorted { $0.games > $1.games },
        length: length / hits.count / 2, shortDraws: Double(short) / Double(hits.count), first: hits.filter { $0.h.year > 0 }.min { ($0.h.date, $0.i) < ($1.h.date, $1.i) }?.h)
    if step > 1 { report.sampledFrom = found?.count }
    return report
}

// MARK: Novelty

public struct Novelty: Sendable {
    /// How many earlier games had each position of the main line; the count after move n is at n - 1.
    public let known: [Int]
    /// The first new move, and the earlier games that had the position before it, the strongest first.
    public let node: Int?, before: [Int]
}

/// Looks up where a game first left the earlier games of a database. Games without a date count as earlier only when this one has none either.
public func novelty(_ g: Game, in db: Database, index: Positions? = nil, cancelled: @escaping () -> Bool = { false }) -> Novelty? {
    let line = g.mainline; guard !line.isEmpty else { return nil }
    var spot: [Openings.Spot: Int] = [:], ply = 0
    g.walk { _, _, _, q in ply += 1; spot[Openings.Spot(q)] = ply; return ply < 80 }
    let moves = line.prefix(80).map { g.nodes[$0].move }, h = g.header, twin = sameGame(h)
    var seen: [Int: [Int]] = [:]
    if let index { for n in Set(spot.values) { if cancelled() { return nil }; for x in index.find(g.position(at: line[n - 1])) where x.ply <= 90 { seen[x.game, default: []].append(n) } } }
    let some = index == nil ? nil : Array(seen)
    let hits: [(i: Int, elo: Int, on: [Int])] = parallel(some?.count ?? db.count, cancelled: cancelled) { n in
        let i = some?[n].key ?? n, x = db.header(i)
        guard !x.isText, !x.isDeleted, h.date == 0 || x.date > 0 && x.date <= h.date else { return nil }
        if let some, !twin(x) { return (i, x.whiteElo + x.blackElo, some[n].value) }
        guard let o = try? db.game(i) else { return nil }
        if twin(x), o.mainline.prefix(40).map({ o.nodes[$0].move }) == Array(moves.prefix(40)) { return nil }   // the game itself
        var on: [Int] = [], k = 0
        o.walk { _, _, _, q in k += 1; if let p = spot[Openings.Spot(q)] { on.append(p) }; return k < 90 }
        return on.isEmpty ? nil : (i, x.whiteElo + x.blackElo, on)
    }
    if cancelled() { return nil }
    var known = [Int](repeating: 0, count: moves.count)
    for x in hits { for p in Set(x.on) where p <= known.count { known[p - 1] += 1 } }
    let new = (known.lastIndex { $0 > 0 } ?? -1) + 1   // the move after the last known position
    let last = hits.filter { $0.on.contains(new) }.sorted { ($0.elo, $1.i) > ($1.elo, $0.i) }
    return Novelty(known: known, node: new < line.count ? line[new] : nil, before: last.map(\.i))
}
/// The same two players on the same day, or without days in the same year.
func sameGame(_ h: Header) -> (Header) -> Bool {
    let a = surname(h.white), b = surname(h.black)
    return { x in x.year == h.year && surname(x.white) == a && surname(x.black) == b }
}

// MARK: Repertoire

extension Game {
    /// Brings another game in as variations, sharing the moves both have. The first game keeps the main line. False when the other one starts elsewhere.
    @discardableResult public mutating func merge(_ o: Game, comment: String? = nil, plies: Int = .max) -> Bool {
        guard let root = o.start.board == start.board && o.start.black == start.black ? 0 : reaches(o.start) else { return false }
        if nodes.count == 1 && header.white.isEmpty && header.black.isEmpty { start = o.start }
        var todo = [(0, root, 0)], end = root
        let main = Set(o.mainline)
        while let (n, at, depth) = todo.popLast() {
            if depth >= plies { continue }
            for c in o.nodes[n].children.reversed() {
                let count = nodes.count, x = play(o.nodes[c].move, at: at)
                if x == count { nodes[x].notes = o.nodes[c].notes.filter { if case .eval = $0 { return false }; return true } }
                if main.contains(c) { end = x }
                todo.append((c, x, depth + 1))
            }
        }
        if let comment, !comment.isEmpty, !nodes[end].notes.contains(where: { if case .text(let t, _, _) = $0 { return t.contains(comment) }; return false }) { nodes[end].notes.append(.text(comment, lang: 0, before: false)) }
        return true
    }
    /// One game out of many: the first is the main line, every other ends in a comment that says who played it.
    public static func merged(_ l: [Game], plies: Int = .max) -> Game? {
        guard var g = l.first else { return nil }
        for o in l.dropFirst() { g.merge(o, comment: o.header.title, plies: plies) }
        return g
    }
}
extension Header {
    /// "Tal–Smyslov, Candidates 1959 1-0"
    public var title: String {
        let who = [white, black].filter { !$0.isEmpty }.joined(separator: "–"), place = [event.isEmpty ? site : event, year == 0 ? "" : "\(year)"].filter { !$0.isEmpty }.joined(separator: " ")
        return [who, place].filter { !$0.isEmpty }.joined(separator: ", ") + (result == "*" || result.isEmpty ? "" : " " + result.replacingOccurrences(of: "1/2-1/2", with: "½–½"))
    }
}

/// The positions of a repertoire where it is your move, and when each is due again.
public struct Repertoire: Sendable {
    public struct Card: Identifiable, Sendable { public let id: String, position: Position, node: Int, answers: [Move] }
    /// In the order of the lines; the same position reached another way is one card with the answers of both.
    public let cards: [Card]
    public init(_ g: Game, black: Bool) {
        var l: [Card] = [], at: [String: Int] = [:], todo = [(0, g.start)]
        while let (n, p) = todo.popLast() {
            let kids = g.nodes[n].children
            if p.black == black, !kids.isEmpty {
                let id = Self.id(p), m = kids.map { g.nodes[$0].move }
                if let i = at[id] { l[i] = Card(id: id, position: p, node: l[i].node, answers: l[i].answers + m.filter { !l[i].answers.contains($0) }) }
                else { at[id] = l.count; l.append(Card(id: id, position: p, node: n, answers: m)) }
            }
            for c in kids.reversed() { todo.append((c, p.after(g.nodes[c].move))) }
        }
        cards = l
    }
    public static func id(_ p: Position) -> String { p.fen.split(separator: " ").prefix(4).joined(separator: " ") }

    public struct Memory: Codable, Sendable { public var box = 0, due = Date.distantPast, right = 0, wrong = 0 }
    static let days = [0.0, 1, 3, 7, 16, 35, 90]
    /// A right answer moves a position on to a longer wait; a wrong one brings it back at once.
    public static func answer(_ m: Memory?, right: Bool, now: Date = .now) -> Memory {
        var m = m ?? Memory()
        if right { m.right += 1; m.box = min(days.count - 1, m.box + 1) } else { m.wrong += 1; m.box = 0 }
        m.due = now.addingTimeInterval(days[m.box] * 86400)
        return m
    }
    public func due(_ m: [String: Memory], now: Date = .now) -> [Card] { cards.filter { (m[$0.id]?.due ?? .distantPast) <= now } }

    /// A common reply the repertoire has no answer to.
    public struct Gap: Identifiable, Sendable { public let id: String, node: Int, move: Move, games: Int, share: Double }
    /// Replies played in at least a tenth of the games that reach a position of the repertoire, the most frequent first.
    public static func gaps(_ g: Game, black: Bool, in index: Positions, cancelled: () -> Bool = { false }) -> [Gap] {
        var covered: Set<String> = [], ask: [(node: Int, position: Position)] = [], todo = [(0, g.start, 0)], seen: Set<String> = []
        while let (n, p, ply) = todo.popLast() {
            let kids = g.nodes[n].children, i = id(p)
            if p.black == black { if !kids.isEmpty { covered.insert(i) } }
            else if n > 0 || black, !kids.isEmpty || ply < 6, seen.insert(i).inserted { ask.append((n, p)) }
            for c in kids { todo.append((c, p.after(g.nodes[c].move), ply + 1)) }
        }
        var l: [Gap] = []
        for (n, p) in ask {
            if cancelled() { break }
            var times: [Move: Int] = [:], all = 0
            for r in index.find(p) where !r.move.isNull { times[r.move, default: 0] += 1; all += 1 }
            guard all >= 20 else { continue }
            for (m, k) in times where k * 10 >= all && !covered.contains(id(p.after(m))) { l.append(Gap(id: id(p) + m.uci, node: n, move: m, games: k, share: Double(k) / Double(all))) }
        }
        return l.sorted { ($0.games, $0.id) > ($1.games, $1.id) }
    }
}
