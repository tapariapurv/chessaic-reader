import Foundation

/// The family name in lower case without accents: "Carlsen, Magnus", "Carlsen,M" and "Magnus Carlsen" give "carlsen".
public func surname(_ s: String) -> String { nameParts(s).last }
func nameParts(_ s: String) -> (last: String, first: [String]) {
    let t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    func words(_ x: Substring) -> [String] { x.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'" && $0 != "_" }.map(String.init) }
    if let c = t.firstIndex(of: ",") { return (words(t[..<c]).joined(separator: " "), words(t[t.index(after: c)...])) }
    let w = words(t[...])
    // "Carlsen M" has its initial last, "Magnus Carlsen" its family name.
    if w.count > 1, w.last!.count == 1 { return (w.dropLast().joined(separator: " "), [w.last!]) }
    return (w.last ?? "", Array(w.dropLast()))
}

// MARK: Statistics

public struct PlayerStats: Sendable {
    public let name: String, games: [Int], white: Tally, black: Tally            // points are the player's own
    public let openingsWhite: [Tally], openingsBlack: [Tally], opponents: [Tally], years: [Tally], strength: [Tally], speeds: [Tally]
    public let performance: Int?, peak: Int, streak: Int, unbeaten: Int, meanMoves: Int
    /// Best first: scores of few games are drawn towards the player's average, so one lucky game does not lead the list.
    public func ranked(_ l: [Tally], least: Int = 2) -> [Tally] {
        let n = Double(white.games + black.games), mean = n == 0 ? 0.5 : (white.points + black.points) / n
        func s(_ t: Tally) -> Double { (t.points + 3 * mean) / (Double(t.games) + 3) }
        return l.filter { $0.games >= least }.sorted { (s($0), $1.id) > (s($1), $0.id) }
    }
}

public func playerStats(_ hs: [Header], _ name: String) -> PlayerStats? {
    let mine = hs.filter { !$0.isText && !$0.isDeleted && ($0.white == name || $0.black == name) }
    guard !mine.isEmpty else { return nil }
    var w = Tally(id: "White"), b = Tally(id: "Black"), ow: [String: Tally] = [:], ob: [String: Tally] = [:], opp: [String: Tally] = [:], yr: [String: Tally] = [:], st: [String: Tally] = [:], sp: [String: Tally] = [:]
    var peak = 0, elo = 0.0, rated = 0, ratedPoints = 0.0, moves = 0, run = 0, best = 0, free = 0, longest = 0
    for h in mine.sorted(by: { ($0.date, $0.id) < ($1.date, $1.id) }) {
        let isWhite = h.white == name, p = Report.points(h.result).map { isWhite ? $0 : 1 - $0 }, his = isWhite ? h.blackElo : h.whiteElo, own = isWhite ? h.whiteElo : h.blackElo
        func put(_ d: inout [String: Tally], _ k: String) { if k.isEmpty { return }; var t = d[k] ?? Tally(id: k); score(&t); d[k] = t }
        func score(_ t: inout Tally) { t.games += 1; if let p { t.points += p; if p == 1 { t.white += 1 } else if p == 0 { t.black += 1 } else { t.draws += 1 } } }
        if isWhite { score(&w); put(&ow, opening(h)) } else { score(&b); put(&ob, opening(h)) }
        put(&opp, isWhite ? h.black : h.white); if h.year > 0 { put(&yr, "\(h.year)") }; put(&sp, Speed.of(h).name)
        if his > 0 { let d = his / 200 * 200; put(&st, "\(d)–\(d + 199)") }
        if his > 0, let p { elo += Double(his); rated += 1; ratedPoints += p }
        peak = max(peak, own); moves += h.moves
        run = p == 1 ? run + 1 : 0; best = max(best, run); if let p { free = p > 0 ? free + 1 : 0; longest = max(longest, free) }
    }
    // Performance: the mean rating of the opponents plus the difference that the score stands for.
    let s = rated == 0 ? 0 : min(0.99, max(0.01, ratedPoints / Double(rated)))
    let perf = rated < 3 ? nil : Int(elo / Double(rated) + min(800, max(-800, -400 * log10(1 / s - 1))))
    func list(_ d: [String: Tally]) -> [Tally] { d.values.sorted { ($0.games, $1.id) > ($1.games, $0.id) } }
    return PlayerStats(name: name, games: mine.map(\.id), white: w, black: b, openingsWhite: list(ow), openingsBlack: list(ob), opponents: list(opp), years: yr.values.sorted { $0.id < $1.id },
        strength: st.values.sorted { $0.id < $1.id }, speeds: list(sp), performance: perf, peak: peak, streak: best, unbeaten: longest, meanMoves: moves / mine.count)
}
/// The opening family a header names, from its ECO code.
public func opening(_ h: Header) -> String {
    let n = h.extra.first { $0.0 == "Opening" }?.1 ?? openingName(h.eco)
    return n.isEmpty ? "" : String(n.prefix { $0 != ":" })
}

// MARK: Style

/// How one side played one game, or the mean of many.
public struct Style: Sendable {
    public static let names = ["Length of games", "Draws", "Early queen trades", "Castling on opposite sides", "Sacrifices", "Pawn storms", "Checks", "Endgames reached", "Early exchanges", "Wins in under 25 moves"]
    static let more = ["plays long games", "draws often", "trades queens early", "castles on the other side", "sacrifices often", "storms with pawns", "gives many checks", "heads for the endgame", "exchanges early", "wins quickly"]
    static let less = ["plays short games", "rarely draws", "keeps the queens on", "castles on the same side", "rarely sacrifices", "keeps the pawns back", "gives few checks", "decides games before the endgame", "keeps the tension", "takes time to win"]
    public var values = [Double](repeating: 0, count: 10), games = 0
    static func + (a: Style, b: Style) -> Style { var s = a; for i in s.values.indices { s.values[i] += b.values[i] }; s.games += b.games; return s }
    public func mean(_ i: Int) -> Double { games == 0 ? 0 : values[i] / Double(games) }
}
extension Game {
    /// The style of White and of Black in this game.
    public func styles() -> (Style, Style) {
        var a = Style(), b = Style(), ply = 0, queens: Int?, storm = [0, 0], checks = [0, 0], early = 0, castled = [0, 0]
        let k = keys(), line = mainline
        var sacrificer = [false, false]
        for t in [Theme.pieceSacrifice, .exchangeSacrifice, .queenSacrifice] { if let n = k.themes[t] { sacrificer[(path(to: n).count + (start.black ? 1 : 0)) % 2 == 1 ? 0 : 1] = true } }
        walk { _, p, m, q in
            ply += 1
            let me = p.black ? 1 : 0, x = p.board[Int(m.from)], hit = m.castle ? 0 : p.board[Int(m.to)]
            if m.castle { castled[me] = m.to / 8 == 6 ? 2 : 1 }
            if hit != 0 && ply <= 30 { early += 1 }
            if hit & 7 == 2, queens == nil, q.counts(false)[2] + q.counts(true)[2] == 0 { queens = ply }
            if x & 7 == 6, ply <= 50, castled[1 - me] != 0, p.black ? m.to % 8 <= 4 : m.to % 8 >= 3, castled[1 - me] == 2 ? m.to / 8 >= 5 : m.to / 8 <= 2 { storm[me] += 1 }
            if q.inCheck { checks[me] += 1 }
            return true
        }
        let moves = Double(line.count) / 2, r = header.result
        for me in 0..<2 {
            let won = r == (me == 0 ? "1-0" : "0-1")
            let v = [moves, r == "1/2-1/2" ? 1 : 0, (queens ?? 999) <= 40 ? 1 : 0, k.themes[.oppositeCastling] != nil ? 1 : 0, sacrificer[me] ? 1 : 0, storm[me] >= 2 ? 1 : 0,
                     Double(checks[me]) * 40 / max(20, moves), k.endgames.isEmpty ? 0 : 1, Double(early), won && moves < 25 ? 1 : 0]
            var s = Style(); s.values = v; s.games = 1
            if me == 0 { a = s } else { b = s }
        }
        return (a, b)
    }
}

public struct StyleReport: Sendable {
    public struct Trait: Identifiable, Sendable { public var id: String { name }; public let name: String, value: Double, usual: Double, rank: Double; public let words: String }
    /// `rank` is where the player stands among the others, 0...1.
    public let traits: [Trait], games: Int, among: Int
    /// The three traits that stand out most, as a sentence.
    public var summary: String {
        let l = traits.filter { abs($0.rank - 0.5) >= 0.2 }.sorted { abs($0.rank - 0.5) > abs($1.rank - 0.5) }.prefix(3).map(\.words)
        return l.isEmpty ? "No habit stands out from the other players here." : l.joined(separator: ", ").prefix(1).uppercased() + l.joined(separator: ", ").dropFirst() + "."
    }
}

/// The style of every player of a database: one pass over all games, so keep the answer.
public func allStyles(_ db: Database, cancelled: @escaping () -> Bool = { false }) -> [String: Style] {
    let l: [(String, String, Style, Style)] = parallel(db.count, cancelled: cancelled) { i in
        let h = db.header(i)
        guard !h.isText, !h.isDeleted, let g = try? db.game(i), g.nodes.count > 10 else { return nil }
        let s = g.styles(); return (h.white, h.black, s.0, s.1)
    }
    var d: [String: Style] = [:]
    for (w, b, x, y) in l { if !w.isEmpty { d[w] = (d[w] ?? Style()) + x }; if !b.isEmpty { d[b] = (d[b] ?? Style()) + y } }
    return d
}
public func styleReport(_ all: [String: Style], _ name: String) -> StyleReport? {
    guard let me = all[name], me.games > 0 else { return nil }
    let others = all.filter { $0.key != name && $0.value.games >= 5 }.map(\.value), total = all.filter { $0.key != name }.reduce(Style()) { $0 + $1.value }
    let traits = Style.names.indices.map { i -> StyleReport.Trait in
        let v = me.mean(i), u = total.games > 0 ? total.mean(i) : v
        var rank = 0.5
        if others.count >= 10 { rank = (Double(others.count { $0.mean(i) < v }) + Double(others.count { $0.mean(i) == v }) / 2) / Double(others.count) }
        else if u + v > 0 { rank = v / (u + v) }
        rank = 0.5 + (rank - 0.5) * Double(me.games) / Double(me.games + 4)   // few games say little
        return .init(name: Style.names[i], value: v, usual: u, rank: rank, words: abs(rank - 0.5) < 0.12 ? "about average" : rank > 0.5 ? Style.more[i] : Style.less[i])
    }
    return StyleReport(traits: traits, games: me.games, among: others.count)
}

// MARK: Errors

public struct ErrorReport: Sendable {
    public struct Row: Identifiable, Sendable { public let id: String; public var moves = 0, slips = 0, blunders = 0, accuracy = 0.0; public var mean: Double { moves == 0 ? 0 : accuracy / Double(moves) } }
    public struct Slip: Identifiable, Sendable { public var id: Int { game << 12 | node }; public let game: Int, node: Int, lost: Double, san: String, note: String, title: String }
    public var phases: [Row] = [], pieces: [Row] = [], states: [Row] = [], colors: [Row] = [], openings: [Row] = [], clock: [Row] = []
    public var slips: [Slip] = [], games = 0, winning = 0, won = 0, losing = 0, saved = 0
    public var accuracy: Double { let m = colors.reduce(0) { $0 + $1.moves }; return m == 0 ? 0 : colors.reduce(0) { $0 + $1.accuracy } / Double(m) }
    /// What to work on, in sentences.
    public var advice: [String] {
        // A handful of errors shows no pattern.
        var l: [String] = []
        func rate(_ r: Row) -> Double { Double(r.slips) / Double(max(1, r.moves)) }
        let total = colors.reduce(0) { $0 + $1.slips }, moves = max(1, colors.reduce(0) { $0 + $1.moves }), usual = Double(total) / Double(moves)
        func worst(_ rows: [Row], _ least: Int) -> Row? { rows.filter { $0.moves >= least && $0.slips >= 3 && total >= 8 }.max { rate($0) < rate($1) } }
        if let p = worst(phases, 30), rate(p) > usual * 1.15 { l.append("Most errors come in the \(p.id.lowercased()): one in every \(Int((1 / rate(p)).rounded())) moves, against one in \(Int((1 / max(usual, 0.001)).rounded())) overall.") }
        if let p = worst(pieces, 25), rate(p) > usual * 1.25 { l.append("\(p.id) moves go wrong more often than the others.") }
        if let p = worst(states, 25), rate(p) > usual * 1.25 { l.append("Concentration drops in \(p.id.lowercased()) positions.") }
        if winning >= 3 { l.append("Won \(won) of \(winning) games with a winning position\(won * 4 < winning * 3 ? ", so finishing games is worth training" : "").") }
        if losing >= 3 { l.append("Saved \(saved) of \(losing) games from a lost position.") }
        if let o = worst(openings, 30), rate(o) > usual * 1.3 { l.append("The hardest opening is the \(o.id).") }
        if l.isEmpty { l.append(total < 8 ? "Too few errors in these games to show a pattern. Analyse more games for advice." : "The errors are spread evenly, with no clear weak spot.") }
        return l
    }

    public init() {}
    /// Adds the moves of one side of a reviewed game.
    public mutating func add(_ g: Game, _ v: [MoveVerdict], black: Bool, index: Int) {
        let line = g.mainline
        guard let r = Review(start: g.start, moves: line.map { g.nodes[$0].move }, verdicts: v) else { return }
        func put(_ l: inout [Row], _ id: String, _ e: Review.Entry) {
            let i = l.firstIndex { $0.id == id } ?? { l.append(Row(id: id)); return l.count - 1 }()
            l[i].moves += 1; l[i].accuracy += e.accuracy
            if e.kind.rawValue >= Review.Class.mistake.rawValue { l[i].slips += 1 }; if e.kind == .blunder { l[i].blunders += 1 }
        }
        let name = Openings.classify(g).map { String($0.name.prefix { $0 != ":" }) } ?? opening(g.header), mine = v.map { black ? 1 - $0.chance : $0.chance }
        var p = g.start
        for (i, e) in r.entries.enumerated() {
            if e.black == black {
                let c = [p.counts(false), p.counts(true)], heavy = c.reduce(0) { $0 + $1[2] * 9 + $1[5] * 5 + ($1[3] + $1[4]) * 3 }
                put(&phases, heavy <= 26 ? "Endgame" : i < 24 ? "Opening" : "Middlegame", e)
                put(&pieces, ["", "King", "Queen", "Knight", "Bishop", "Rook", "Pawn"][kind(p.board[Int(e.move.from)])], e)
                put(&states, mine[i] > 0.7 ? "Better" : mine[i] < 0.3 ? "Worse" : "Level", e)
                put(&colors, black ? "Black" : "White", e)
                put(&clock, i < 20 ? "Moves 1–10" : i < 40 ? "Moves 11–20" : i < 60 ? "Moves 21–30" : i < 80 ? "Moves 31–40" : "After move 40", e)
                if !name.isEmpty { put(&openings, name, e) }
                if e.kind.rawValue >= Review.Class.mistake.rawValue { slips.append(.init(game: index, node: line[i], lost: mine[i] - mine[i + 1], san: "\(p.fullmove)\(p.black ? "…" : ".") \(p.san(e.move))", note: e.note, title: g.header.title)) }
            }
            p.apply(e.move)
        }
        games += 1
        let s = Report.points(g.header.result).map { black ? 1 - $0 : $0 }
        if mine.contains(where: { $0 >= 0.8 }) { winning += 1; if s == 1 { won += 1 } }
        if mine.contains(where: { $0 <= 0.2 }) { losing += 1; if let s, s > 0 { saved += 1 } }
        let order = ["Opening", "Middlegame", "Endgame", "Better", "Level", "Worse", "Moves 1–10", "Moves 11–20", "Moves 21–30", "Moves 31–40", "After move 40"]
        phases.sort { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }; states.sort { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }; clock.sort { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }
        openings.sort { $0.moves > $1.moves }; pieces.sort { $0.moves > $1.moves }
        slips.sort { $0.lost > $1.lost }
    }
}

// MARK: Identify

public struct Suspect: Identifiable, Sendable {
    public var id: String { name }
    /// `score` is evidence in favour, in powers of e; `shared` are positions where both chose the same move and few others did.
    public let name: String, score: Double, games: Int, shared: [(position: Position, move: Move, times: Int, usual: Double)]
}

/// Who plays like the unknown one: compares the choices in the first moves with everybody in a database who had the same positions.
/// A guess from habits, not a proof.
public func identify(_ unknown: [(game: Game, black: Bool)], in db: Database, except: Set<String> = [], cancelled: @escaping () -> Bool = { false }) -> [Suspect] {
    typealias Spot = Openings.Spot
    var his: [Spot: [Move: Int]] = [:], at: [Spot: Position] = [:]
    for (g, blk) in unknown { var n = 0; g.walk { _, p, m, _ in n += 1; if p.black == blk { let s = Spot(p); his[s, default: [:]][m, default: 0] += 1; at[s] = p }; return n < 24 } }
    let table = his
    let seen: [(String, String, [(Spot, Move, Bool)])] = parallel(db.count, cancelled: cancelled) { i in
        let h = db.header(i)
        guard !h.isText, !h.isDeleted, let g = try? db.game(i) else { return nil }
        var l: [(Spot, Move, Bool)] = [], n = 0
        g.walk { _, p, m, _ in n += 1; let s = Spot(p); if table[s] != nil { l.append((s, m, p.black)) }; return n < 24 }
        return l.isEmpty ? nil : (h.white, h.black, l)
    }
    if cancelled() { return [] }
    var all: [Spot: [Move: Int]] = [:], who: [String: [Spot: [Move: Int]]] = [:], count: [String: Int] = [:]
    for (w, b, l) in seen {
        for n in [w, b] where !n.isEmpty { count[n, default: 0] += 1 }
        for (s, m, blk) in l { all[s, default: [:]][m, default: 0] += 1; let n = blk ? b : w; if !n.isEmpty { who[n, default: [:]][s, default: [:]][m, default: 0] += 1 } }
    }
    var out: [Suspect] = []
    for (name, d) in who where !except.contains(name) && count[name]! >= 3 {
        var score = 0.0, shared: [(Position, Move, Int, Double)] = []
        for (s, moves) in table {
            guard let mine = d[s], let a = all[s] else { continue }
            let n = Double(mine.values.reduce(0, +)), t = Double(a.values.reduce(0, +)), kinds = Double(a.count + 1)
            for (m, times) in moves {
                let usual = (Double(a[m] ?? 0) + 0.5) / (t + 0.5 * kinds)
                let p = (Double(mine[m] ?? 0) + 2 * usual) / (n + 2)
                score += Double(times).squareRoot() * log(p / usual)   // repeats of one habit count less each time
                if mine[m] ?? 0 > 0, usual < 0.35 { shared.append((at[s]!, m, mine[m]!, usual)) }
            }
        }
        if score > 0 { out.append(Suspect(name: name, score: score, games: count[name]!, shared: shared.sorted { $0.3 < $1.3 }.prefix(6).map { (position: $0.0, move: $0.1, times: $0.2, usual: $0.3) })) }
    }
    return Array(out.sorted { ($0.score, $1.name) > ($1.score, $0.name) }.prefix(12))
}
