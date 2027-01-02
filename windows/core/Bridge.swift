import CBCore
import CLZMA
import Foundation

// The bridge between the chess core and the Windows screens: JSON in, JSON out.

typealias J = [String: Any]
struct Cancelled: Error {}

@_expose(wasm, "cb_alloc") @_cdecl("cb_alloc")
func cbAlloc(_ n: Int32) -> UnsafeMutableRawPointer { malloc(Int(n))! }

/// Takes the request and frees it. The answer starts with its length; the caller frees it with `cb_free`.
@_expose(wasm, "cb_call") @_cdecl("cb_call")
func cbCall(_ p: UnsafeMutableRawPointer, _ n: Int32) -> UnsafeMutableRawPointer {
    let d = Data(bytes: p, count: Int(n)); free(p)
    var out: J
    do {
        guard let j = try JSONSerialization.jsonObject(with: d) as? J, let f = ops[j.s("op")] else { throw CBError("Unknown request") }
        out = ["ok": try f(j)]
        if stopped { out = ["cancelled": true] }
    } catch is Cancelled { out = ["cancelled": true] } catch is CBVArchive.WrongPassword { out = ["error": "password"] } catch { out = ["error": error.localizedDescription] }
    stopped = false
    let a = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{\"error\":\"answer\"}".utf8)
    let r = malloc(a.count + 4)!
    r.storeBytes(of: UInt32(a.count), as: UInt32.self)
    a.copyBytes(to: UnsafeMutableRawBufferPointer(start: r + 4, count: a.count))
    return r
}
@_expose(wasm, "cb_free") @_cdecl("cb_free")
func cbFree(_ p: UnsafeMutableRawPointer) { free(p) }

nonisolated(unsafe) var stopped = false
@discardableResult func progress(_ d: Double, _ what: String = "") -> Bool {
    if !stopped { stopped = what.utf8CString.withUnsafeBufferPointer { ria_progress(d, $0.baseAddress!, Int32($0.count - 1)) } == 0 }
    return !stopped
}
func cancelled() -> Bool { !progress(-1) }

extension Dictionary where Key == String, Value == Any {
    func s(_ k: String) -> String { self[k] as? String ?? "" }
    func i(_ k: String) -> Int { (self[k] as? NSNumber)?.intValue ?? Int(self[k] as? String ?? "") ?? 0 }
    func b(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? false }
    func d(_ k: String) -> Double { (self[k] as? NSNumber)?.doubleValue ?? 0 }
    func ints(_ k: String) -> [Int] { (self[k] as? [NSNumber] ?? []).map(\.intValue) }
}

// MARK: Databases, known by their path

final class Open {
    let db: Database, headers: [Header]
    var views: [String: [Int]] = [:], keys: [String: [String: [Int]]] = [:], index: Positions?, styles: [String: Style]?
    init(_ d: Database) { db = d; headers = (0..<d.count).map(d.header) }
}
nonisolated(unsafe) var onlineWriter: GamesWriter?
nonisolated(unsafe) var dbs: [String: Open] = [:]
func open(_ j: J, _ k: String = "db") throws -> Open {
    let p = j.s(k)
    if let o = dbs[p] { return o }
    let o = Open(try openDatabase(URL(fileURLWithPath: p))); dbs[p] = o
    return o
}
let liveBook = LiveBook(file: ProcessInfo.processInfo.environment["CHESSAIC_CACHE"].map { URL(fileURLWithPath: $0).appendingPathComponent("Live Book.txt") })
func positions(_ o: Open) -> Positions? {
    if o.index == nil { o.index = Positions.of(o.db, path: dbs.first { $0.value === o }?.key ?? "", folder: ProcessInfo.processInfo.environment["CHESSAIC_CACHE"].map { URL(fileURLWithPath: $0) }, cancelled: cancelled, progress: { progress($0, "games") }) }
    return stopped ? nil : o.index
}
func pgnDB(_ j: J, _ k: String = "db") throws -> PGNDatabase {
    guard let p = try open(j, k).db as? PGNDatabase else { throw CBError("This database can only be read. Make a copy first.") }
    return p
}
func pos(_ j: J) throws -> Position {
    guard let p = Position(fen: j.s("fen")) else { throw CBError("This is not a valid position.") }
    return p
}
func json(_ h: Header) -> J {
    ["id": h.id, "text": h.isText, "white": h.white, "black": h.black, "event": h.event, "site": h.site, "annotator": h.annotator, "source": h.source, "whiteTeam": h.whiteTeam, "blackTeam": h.blackTeam,
     "date": h.dateText, "year": h.year, "result": h.result, "eco": h.eco, "round": h.roundText, "whiteElo": h.whiteElo, "blackElo": h.blackElo, "moves": h.moves, "medals": medalList(h.medals), "flags": h.flags, "title": h.title]
}
func header(_ j: J, over old: Header) -> Header {
    var h = old
    func t(_ k: String, _ p: WritableKeyPath<Header, String>) { if let v = j[k] as? String { h[keyPath: p] = v } }
    t("white", \.white); t("black", \.black); t("event", \.event); t("site", \.site); t("annotator", \.annotator); t("source", \.source); t("whiteTeam", \.whiteTeam); t("blackTeam", \.blackTeam); t("result", \.result); t("eco", \.eco)
    if j["whiteElo"] != nil { h.whiteElo = j.i("whiteElo") }; if j["blackElo"] != nil { h.blackElo = j.i("blackElo") }
    if let d = j["date"] as? String { h.date = Header.pack(date: d) }
    if let r = j["round"] as? String { let p = r.split(separator: ".").map { Int($0) ?? 0 }; h.round = p.first ?? 0; h.subround = p.count > 1 ? p[1] : 0 }
    return h
}
func json(_ t: Tally) -> J { ["id": t.id, "games": t.games, "white": t.white, "draws": t.draws, "black": t.black, "points": t.points, "score": t.score, "detail": t.detail] }
func json(_ b: BookMove, _ p: Position) -> J {
    ["u": b.move.uci, "s": p.san(b.move), "games": b.games, "white": b.wins, "draws": b.draws, "black": b.losses, "score": b.score, "elo": b.elo, "sym": b.symbol, "main": b.main, "avoid": b.avoid, "cp": b.cp as Any? ?? NSNull(), "mate": b.mate as Any? ?? NSNull()]
}
func san(_ l: [Move], from p: Position) -> String {
    var p = p, out = ""
    for (i, m) in l.enumerated() { out += (p.black ? (i == 0 ? "\(p.fullmove)... " : "") : "\(p.fullmove). ") + p.san(m) + " "; p.apply(m) }
    return String(out.dropLast())
}
func query(_ j: J) throws -> Query {
    var q = Query()
    q.text = j.s("text"); q.white = j.s("white"); q.black = j.s("black"); q.eitherColor = j["eitherColor"] == nil || j.b("eitherColor"); q.event = j.s("event"); q.annotator = j.s("annotator"); q.source = j.s("source"); q.team = j.s("team")
    q.only = j.i("only"); q.yearFrom = j.i("yearFrom"); q.yearTo = j.i("yearTo"); q.eloMin = j.i("eloMin"); q.ecoFrom = j.s("ecoFrom"); q.ecoTo = j.s("ecoTo"); q.result = j.s("result"); q.movesMax = j.i("movesMax"); q.medals = j.i("medals"); q.comment = j.s("comment")
    if !j.s("fen").isEmpty { q.position = try pos(j) }
    if !j.s("material").isEmpty { guard let m = Material(j.s("material")) else { throw CBError("The material is not clear. Write it like this: RPPP – RPP, or Q – RR.") }; q.material = m }
    if !j.s("manoeuvre").isEmpty { guard let m = Manoeuvre(j.s("manoeuvre")) else { throw CBError("The manoeuvre is not clear. Write it like this: Nb1-d2-f1-g3.") }; q.manoeuvre = m }
    q.themes = Set(j.ints("themes").compactMap(Theme.init)); q.endgame = j.s("endgame")
    return q
}
func groupKeys(_ h: Header, _ tab: String) -> [String] {
    switch tab {
    case "players": [h.white, h.black]
    case "tournaments": [h.event]
    case "annotators": [h.annotator]
    case "sources": [h.source]
    case "teams": Array(Set([h.whiteTeam, h.blackTeam]))
    default: [String(h.eco.prefix(3))]
    }
}
func patterns(_ o: Open, _ tab: String) throws -> [String: [Int]] {
    if let k = o.keys[tab] { return k }
    var t: [String: [Int]] = [:], e: [String: [Int]] = [:]
    for i in 0..<o.db.count {
        if i % 200 == 0, !progress(Double(i) / Double(o.db.count), "games") { throw Cancelled() }
        if o.headers[i].isText { continue }
        guard let k = (try? o.db.game(i))?.keys() else { continue }
        for x in k.themes.keys { t[x.name, default: []].append(i) }
        for x in Set(k.endgames.map(\.name)) { e[x, default: []].append(i) }
    }
    o.keys = ["themes": t, "endgames": e]
    return o.keys[tab] ?? [:]
}
var fideFile: (path: String, list: FideList)?
func fideList(_ j: J) throws -> FideList {
    if let f = fideFile, f.path == j.s("path") { return f.list }
    let l = try FideList(URL(fileURLWithPath: j.s("path"))); fideFile = (j.s("path"), l); return l
}
func json(_ p: FidePlayer) -> J { ["id": p.id, "name": p.name, "country": p.country, "title": p.title, "standard": p.standard, "rapid": p.rapid, "blitz": p.blitz, "born": p.born] }
func filter(_ j: J) -> ReferenceFilter {
    var f = ReferenceFilter()
    f.player = j.s("player"); f.color = j.i("color"); f.yearFrom = j.i("yearFrom"); f.yearTo = j.i("yearTo"); f.eloMin = j.i("eloMin"); f.speeds = Set(j.ints("speeds").compactMap(Speed.init))
    return f
}

// MARK: Games on boards

final class Doc {
    var g: Game, undo: [Game] = [], redo: [Game] = [], edited = false, db: String?, index: Int?
    var review: Review?, tasks: [Brief.Task] = []   // the last review, and the moves of it that deserve a comment
    init(_ g: Game) { self.g = g }
    func change(_ f: (inout Game) -> Void) { undo.append(g); redo = []; if undo.count > 200 { undo.removeFirst() }; f(&g); edited = true }
}
nonisolated(unsafe) var docs: [Int: Doc] = [:], lastDoc = 0
nonisolated(unsafe) var recording = SyncLog()
func doc(_ j: J) throws -> Doc { guard let d = docs[j.i("gid")] else { throw CBError("This game is closed.") }; return d }
func hold(_ g: Game, _ db: String? = nil, _ i: Int? = nil) -> Doc { lastDoc += 1; let d = Doc(g); d.db = db; d.index = i; docs[lastDoc] = d; return d }

func json(_ a: Annotation) -> J {
    switch a {
    case .text(let s, let l, let b): ["t": "text", "s": s, "lang": l, "before": b]
    case .symbols(let l): ["t": "sym", "v": l]
    case .squares(let l): ["t": "sq", "v": l.map { [$0.color, $0.square] }]
    case .arrows(let l): ["t": "ar", "v": l.map { [$0.color, $0.from, $0.to] }]
    case .training(let q): ["t": "quiz", "q": q.question, "hints": q.hints, "seconds": q.seconds, "points": q.points, "answers": q.solutions.map { ["u": $0.move?.uci ?? "", "s": $0.text, "points": $0.points, "feedback": $0.feedback] as J }]
    case .media(let k, let p): ["t": "media", "kind": k, "path": p]
    case .link(let u, let t): ["t": "link", "url": u, "title": t]
    case .videoTime(let ms): ["t": "ms", "v": ms]
    case .medals(let m): ["t": "medals", "v": medalList(m)]
    case .eval(let v, let k, let d): ["t": "eval", "v": v, "mate": k == 1, "depth": d]
    case .spent(let h, let m, let s): ["t": "spent", "v": h * 3600 + m * 60 + s]
    case .clock(let w, let c): ["t": "clock", "white": w, "v": c]
    case .critical(let k): ["t": "critical", "v": k]
    case .color(let c): ["t": "color", "v": c]
    case .other: ["t": "other"]
    }
}
/// The whole game with the position after every move, so that walking through it needs no further question.
func json(_ g: Game) -> J {
    var fens = [Position?](repeating: nil, count: g.nodes.count), l = [J](repeating: [:], count: g.nodes.count)
    fens[0] = g.start
    var todo = [0]
    while let n = todo.popLast() {
        let p = fens[n]!, x = g.nodes[n]
        l[n]["p"] = x.parent; l[n]["c"] = x.children; l[n]["f"] = p.fen
        if p.inCheck { l[n]["k"] = true }
        if !x.notes.isEmpty { l[n]["n"] = x.notes.map(json) as [J] }
        for c in x.children { let m = g.nodes[c].move; fens[c] = p.after(m); l[c]["u"] = m.uci; l[c]["s"] = p.san(m); todo.append(c) }
    }
    return ["header": json(g.header), "nodes": l, "main": g.mainline]
}
func state(_ d: Doc, at n: Int = 0) -> J {
    var j = json(d.g)
    j["gid"] = docs.first { $0.value === d }!.key; j["node"] = d.g.nodes.indices.contains(n) ? n : 0
    j["edited"] = d.edited; j["undo"] = !d.undo.isEmpty; j["redo"] = !d.redo.isEmpty; j["db"] = d.db ?? ""; j["index"] = d.index ?? -1
    let o = Openings.classify(d.g); j["opening"] = o.map { "\($0.eco) \($0.name)" } ?? ""
    return j
}
func find(_ line: [Move], in g: Game) -> Int {
    var n = 0
    for m in line { guard let c = g.nodes[n].children.first(where: { g.nodes[$0].move == m }) else { break }; n = c }
    return n
}
func bare(_ g: Game, notes: Bool) -> Game {
    var h = Game(), at = 0
    h.header = g.header; h.start = g.start; if notes { h.nodes[0].notes = g.nodes[0].notes }
    for n in g.mainline { at = h.play(g.nodes[n].move, at: at); if notes { h.nodes[at].notes = g.nodes[n].notes } }
    return h
}
func edit(_ j: J) throws -> J {
    let d = try doc(j), n = d.g.nodes.indices.contains(j.i("node")) ? j.i("node") : 0
    let line = d.g.path(to: n).map { d.g.nodes[$0].move }
    var at = n
    switch j.s("do") {
    case "play":
        var p = d.g.position(at: n)
        for u in j["moves"] as? [String] ?? [j.s("u")] {
            guard let m = u == "0000" ? .null : p.parseUCI(u) else { throw CBError("That move is not possible.") }
            if let c = d.g.nodes[at].children.first(where: { d.g.nodes[$0].move == m }) { at = c } else { let from = at; var to = 0; d.change { to = $0.play(m, at: from) }; at = to }
            p.apply(m)
        }
    case "undo": if let g = d.undo.popLast() { d.redo.append(d.g); d.g = g; at = find(line, in: g) }
    case "redo": if let g = d.redo.popLast() { d.undo.append(d.g); d.g = g; at = find(line, in: g) }
    case "delete": if n > 0 { d.change { $0.delete(n) }; at = find(line, in: d.g) }
    case "deleteVariation":
        var v = n
        while v > 0, d.g.nodes[d.g.nodes[v].parent].children.first == v { v = d.g.nodes[v].parent }
        if v > 0 { d.change { $0.delete(v) }; at = find(line, in: d.g) }
    case "deleteRest": let l = d.g.nodes[n].children; if !l.isEmpty { d.change { g in l.sorted(by: >).forEach { g.delete($0) } }; at = find(line, in: d.g) }
    case "deletePrevious":
        if n > 0 { d.change { g in
            var h = Game(); h.header = g.header; h.start = g.position(at: n); h.nodes[0].notes = g.nodes[n].notes
            var todo = [(n, 0)]
            while let (a, b) = todo.popLast() { for c in g.nodes[a].children { let k = h.play(g.nodes[c].move, at: b); h.nodes[k].notes = g.nodes[c].notes; todo.append((c, k)) } }
            g = h
        }; at = 0 }
    case "promote": if n > 0 { d.change { $0.promote(n) }; at = find(line, in: d.g) }
    case "clearNotes": d.change { g in for i in g.nodes.indices { g.nodes[i].notes = [] } }
    case "clearVariations": d.change { $0 = bare($0, notes: true) }; at = find(line, in: d.g)
    case "clearAll": d.change { $0 = bare($0, notes: false) }; at = find(line, in: d.g)
    case "symbol":
        let s = j.i("v")
        d.change { g in
            var l = g.nodes[n].notes.flatMap { a -> [Int] in if case .symbols(let s) = a { return s }; return [] }
            let had = l.contains(s)
            l.removeAll { ($0 < 10) == (s < 10) }
            if !had { l.append(s); l.sort() }
            g.nodes[n].notes.removeAll { if case .symbols = $0 { return true }; return false }
            if !l.isEmpty { g.nodes[n].notes.insert(.symbols(l), at: 0) }
        }
    case "comment":
        // `shown` are the comments the reader sees; those in other languages stay.
        let shown = j["shown"] as? [String] ?? [], b = j.b("before"), s = j.s("s")
        d.change { g in
            g.nodes[n].notes.removeAll { if case .text(let t, _, b) = $0 { return shown.contains(t) }; return false }
            if !s.isEmpty { g.nodes[n].notes.append(.text(s, lang: 7, before: b)) }
        }
    case "mark":
        let from = j.i("from"), to = j.i("to"), color = j.i("color")
        d.change { g in
            var sq: [(color: Int, square: Int)] = [], ar: [(color: Int, from: Int, to: Int)] = []
            for a in g.nodes[n].notes { if case .squares(let l) = a { sq += l }; if case .arrows(let l) = a { ar += l } }
            if from == to { if sq.contains(where: { $0 == (color, from) }) { sq.removeAll { $0.square == from } } else { sq.removeAll { $0.square == from }; sq.append((color, from)) } }
            else if ar.contains(where: { $0 == (color, from, to) }) { ar.removeAll { $0 == (color, from, to) } } else { ar.removeAll { $0.from == from && $0.to == to }; ar.append((color, from, to)) }
            g.nodes[n].notes.removeAll { switch $0 { case .squares, .arrows: return true; default: return false } }
            if !sq.isEmpty { g.nodes[n].notes.append(.squares(sq)) }
            if !ar.isEmpty { g.nodes[n].notes.append(.arrows(ar)) }
        }
    case "header": let h = j["header"] as? J ?? [:]; d.change { $0.header = header(h, over: $0.header) }
    case "annotate": let v = verdicts(j); d.change { $0.annotate(v) }; at = find(line, in: d.g)
    case "review":
        let v = verdicts(j), book = (try? OpeningBook(URL(fileURLWithPath: j.s("path"))))?.length(d.g.mainline.map { d.g.nodes[$0].move }, from: d.g.start) ?? 0; var r: Review?
        d.change { r = $0.review(v, book: book) }; at = find(line, in: d.g)
        var s = state(d, at: at); if let r { s["review"] = json(r, d.g); d.review = r; d.tasks = Brief.tasks(d.g, r, v) }
        return s
    default: break
    }
    return state(d, at: at)
}
func verdicts(_ j: J) -> [MoveVerdict] {
    (j["verdicts"] as? [J] ?? []).map { v in
        MoveVerdict(cp: v.i("cp"), mate: v["mate"] is NSNumber ? v.i("mate") : nil, chance: v["chance"] is NSNumber ? v.d("chance") : winChance(v.i("cp")), depth: v.i("depth"), best: (v["best"] as? [[Int]] ?? []).map { Move($0[0], $0[1], promo: $0[2], castle: $0[3] == 1) }, second: v["second"] is NSNumber ? v.d("second") : nil)
    }
}
func json(_ r: Review, _ g: Game) -> J {
    var p = r.start
    func pair<T>(_ f: (Bool) -> T?) -> [Any] { [false, true].map { f($0) as Any? ?? NSNull() } }
    return ["sum": Coach.sum(r, g), "accuracy": pair { $0 ? r.black : r.white }, "rating": pair { r.rating(black: $0) },
            "phases": Review.Phase.allCases.map { f in ["name": f.rawValue.capitalized, "v": pair { r.accuracy(f, black: $0) }] as J },
            "kinds": Review.Class.allCases.map { k in ["name": k.label, "mark": k.mark, "n": pair { r.count(k, black: $0) }] as J },
            "entries": r.entries.enumerated().map { i, e -> J in
                let san = p.san(e.move); p.apply(e.move)
                return ["u": e.move.uci, "black": e.black, "kind": e.kind.rawValue, "key": e.kind.key, "title": Coach.title(e.kind, san), "say": Coach.say(e, i, san)]
            }]
}
func json(_ r: ErrorReport) -> J {
    func rows(_ l: [ErrorReport.Row]) -> [J] { l.map { ["id": $0.id, "moves": $0.moves, "slips": $0.slips, "blunders": $0.blunders, "mean": $0.mean] } }
    return ["phases": rows(r.phases), "pieces": rows(r.pieces), "states": rows(r.states), "colors": rows(r.colors), "openings": rows(r.openings), "clock": rows(r.clock), "games": r.games, "winning": r.winning, "won": r.won, "losing": r.losing, "saved": r.saved,
            "accuracy": r.accuracy, "advice": r.advice, "slips": r.slips.sorted { $0.lost > $1.lost }.prefix(60).map { ["game": $0.game, "node": $0.node, "lost": $0.lost, "san": $0.san, "note": $0.note, "title": $0.title] as J }]
}
nonisolated(unsafe) var errorReport = ErrorReport()

// MARK: Repertoire

func chapters(_ db: Database) -> [(index: Int, game: Game)] { (0..<db.count).compactMap { i in (try? db.game(i)).map { (i, $0) } } }
func addToRepertoire(_ db: PGNDatabase, _ games: [Game], black: Bool, plies: Int) throws {
    var ch: [String: (index: Int?, game: Game)] = [:]
    for (i, g) in chapters(db) where ch[g.header.white] == nil { ch[g.header.white] = (i, g) }
    var changed: Set<String> = []
    for g in games where g.nodes.count > 1 {
        var name = String((Openings.classify(g)?.name ?? "Other Lines").prefix { $0 != ":" && $0 != "," }), n = 1
        let first = name, note = plies < .max && !g.header.white.isEmpty ? g.header.title : nil
        while true {
            var c = ch[name] ?? (nil, Game())
            if c.index == nil && c.game.nodes.count == 1 { c.game.start = g.start; c.game.header.white = name; c.game.header.event = "\(black ? "Black" : "White") Repertoire" }
            if c.game.merge(g, comment: note, plies: plies) { ch[name] = c; changed.insert(name); break }
            n += 1; name = "\(first) \(n)"
        }
    }
    for n in changed { if let i = ch[n]!.index { try db.save(ch[n]!.game, at: i) } }
    try db.add(changed.sorted().compactMap { ch[$0]!.index == nil ? ch[$0]!.game : nil })
}

nonisolated(unsafe) var playouts: [Int: Playout] = [:]
func move(_ m: Move) -> [Int] { [Int(m.from), Int(m.to), Int(m.promo), m.castle ? 1 : 0] }

// MARK: Requests

nonisolated(unsafe) let ops: [String: (J) throws -> Any] = [
    "openings": { j in Openings.load(try String(contentsOfFile: j.s("path"), encoding: .utf8)); return Openings.isLoaded },
    "check": { _ in try selfTest() + selfTestTools() },

    // Databases
    "open": { j in let o = try open(j); return ["name": o.db.name, "count": o.db.count, "writable": o.db is PGNDatabase, "texts": o.headers.count { $0.isText }] as J },
    "close": { j in dbs[j.s("db")] = nil; return true },
    "view": { j in
        let o = try open(j), q = try query(j["query"] as? J ?? [:]), sort = j.s("sort"), tab = j.s("tab"), pick = j.s("pick"), only = Set(j.ints("ids")), hs = o.headers
        var l: [Int]
        if j["ids"] != nil { l = j.ints("ids").filter { hs.indices.contains($0) }; if !q.isEmpty { l = l.filter { q.matches(hs[$0]) } } }
        else if q.needsGame { l = search(o.db, q, cancelled: cancelled) }
        else { l = q.isEmpty ? Array(hs.indices) : hs.indices.filter { q.matches(hs[$0]) } }
        if !pick.isEmpty { if tab == "themes" || tab == "endgames" { let s = Set(try patterns(o, tab)[pick] ?? []); l = l.filter(s.contains) } else { l = l.filter { groupKeys(hs[$0], tab).contains(pick) } } }
        l = l.filter { !hs[$0].isDeleted }
        func by<T: Comparable>(_ f: (Header) -> T) { let k = l.map { f(hs[$0]) }; l = zip(k, l).sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }.map(\.1) }
        switch sort {
        case "white": by { $0.white }; case "black": by { $0.black }; case "whiteElo": by { $0.whiteElo }; case "blackElo": by { $0.blackElo }; case "result": by { $0.result }
        case "moves": by { $0.moves }; case "eco": by { $0.eco }; case "event": by { $0.event }; case "date": by { $0.date }; case "annotator": by { $0.annotator }
        default: break
        }
        if j.b("desc") { l.reverse() }
        o.views[j.s("key")] = l
        return l.count
    },
    "rows": { j in
        let o = try open(j), l = o.views[j.s("key")] ?? [], a = min(j.i("from"), l.count)
        return l[a..<min(l.count, a + j.i("n"))].map { i -> J in var h = json(o.headers[i]); h["i"] = i; return h }
    },
    "ids": { j in try open(j).views[j.s("key")] ?? [] },
    "headers": { j in let o = try open(j); return j.ints("ids").filter { o.headers.indices.contains($0) }.map { i -> J in var h = json(o.headers[i]); h["i"] = i; return h } },
    "text": { j in let t = try open(j).db.text(j.i("i")); return ["title": t.title, "body": t.body, "html": t.isHTML ? t.body : richText(t.body), "own": t.isHTML, "source": t.body] as J },
    "groups": { j in
        let o = try open(j), tab = j.s("tab"), hs = o.headers.filter { !$0.isDeleted }
        switch tab {
        case "themes", "endgames": return try patterns(o, tab).compactMap { k, l in Report.group(l.map { o.headers[$0] }) { _ in k }.first }.sorted { $0.games > $1.games }.map(json) as [J]
        case "players": return Report.players(hs).map(json) as [J]
        case "teams": return Report.group(hs.flatMap { h in Set([h.whiteTeam, h.blackTeam]).map { t in var x = h; x.source = t; return x } }) { $0.source }.map(json) as [J]
        case "openings": return Report.group(hs) { String($0.eco.prefix(3)) }.map { var t = $0; t.detail = openingName(t.id); return t }.map(json) as [J]
        case "tournaments":
            var when: [String: String] = [:]; for h in hs where when[h.event] == nil { when[h.event] = h.dateText }
            return Report.group(hs) { $0.event }.map { var t = $0; t.detail = when[t.id] ?? ""; return t }.map(json) as [J]
        default: return Report.group(hs) { groupKeys($0, tab)[0] }.map(json) as [J]
        }
    },
    "table": { j in let e = j.s("event"); return Report.crosstable(try open(j).headers.filter { $0.event == e }).map { ["id": $0.id, "points": $0.points, "tiebreak": $0.tiebreak, "played": $0.played, "cells": $0.cells] as J } },
    "tournaments": { j in var seen: Set<String> = []; return try open(j).headers.compactMap { !$0.event.isEmpty && seen.insert($0.event).inserted ? $0.event : nil } },
    "names": { j in let t = j.s("text").lowercased(); return Array(Report.players(try open(j).headers).lazy.filter { $0.id.lowercased().contains(t) }.prefix(12).map(\.id)) },
    "deleteGames": { j in try pgnDB(j).delete(Set(j.ints("ids"))); dbs[j.s("db")] = nil; return true },
    "rename": { j in try pgnDB(j).rename(j["names"] as? [String: String] ?? [:]); dbs[j.s("db")] = nil; return true },
    "backup": { j in try pgnDB(j).backup().path },
    "export": { j in   // to: a PGN file, new or existing
        let o = try open(j), l = j["ids"] == nil ? Array(0..<o.db.count) : j.ints("ids"), skip = Set(j.ints("without")), names = j["names"] as? [String: String] ?? [:], to = URL(fileURLWithPath: j.s("to"))
        if !FileManager.default.fileExists(atPath: to.path) { try Data().write(to: to) }
        let p = try PGNDatabase(to)
        var part: [Game] = [], n = 0
        for i in l where !skip.contains(i) {
            if o.headers[i].isText || o.headers[i].isDeleted { continue }
            guard var g = try? o.db.game(i) else { continue }
            g.header.white = names[g.header.white] ?? g.header.white; g.header.black = names[g.header.black] ?? g.header.black
            part.append(g); n += 1
            if part.count == 2000 { try p.add(part); part = []; if !progress(Double(n) / Double(l.count), "games") { throw Cancelled() } }
        }
        try p.add(part); dbs[j.s("to")] = nil
        return n
    },
    "pgnOf": { j in let o = try open(j); return j.ints("ids").compactMap { (try? o.db.game($0)).map(PGN.write) }.joined(separator: "\n") },
    // The Online Database: `file` holds games to add; without one the issue is complete
    "onlineAdd": { j in
        if onlineWriter?.url.path != j.s("to") { onlineWriter = nil; onlineWriter = try GamesWriter(URL(fileURLWithPath: j.s("to"))) }
        if j.s("file").isEmpty { try onlineWriter!.finish(issue: j.i("issue")); return 0 }
        return try onlineWriter!.add(URL(fileURLWithPath: j.s("file")), issue: j.i("issue"))
    },
    "onlineEnd": { _ in onlineWriter = nil; return true },
    "online": { j in let f = try GamesFile(URL(fileURLWithPath: j.s("path"))); var h = Header(); h.date = f.newest; return ["count": f.count, "issues": f.issues, "newest": h.dateText] },
    "fideMake": { j in try FideList.make(from: URL(fileURLWithPath: j.s("from")), to: URL(fileURLWithPath: j.s("path"))) },
    "fideSearch": { j in try fideList(j).search(j.s("text")).map(json) as [J] },
    "fideWho": { j in
        let l = try fideList(j); if j.i("id") > 0 { return l[j.i("id")].map(json) ?? "" as Any }
        let o = try open(j); return l.who(j.s("name"), in: o.db, o.headers).map(json) ?? "" as Any
    },
    "fideName": { j in let o = try open(j); return try fideList(j)[j.i("id")].flatMap { nameInDatabase($0, o.db, o.headers) } ?? "" },
    "textSave": { j in   // file: a text or web page to read; else title, body and html
        let t = j["file"] != nil ? try GuidingText(file: URL(fileURLWithPath: j.s("file"))) : GuidingText(title: j.s("title"), body: j.s("body"), isHTML: j.b("html"))
        try pgnDB(j).save(t, at: j["i"] == nil ? nil : j.i("i")); dbs[j.s("db")] = nil; return true
    },
    "linked": { j in linkedGame(try open(j).db, j["link"] as? [String] ?? []) ?? -1 },
    "build": { j in
        var r = Recipe(); r.title = j.s("title"); r.about = j.s("about"); r.sources = (j["sources"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
        r.query = try query(j["query"] as? J ?? [:]); r.best = j.i("best"); r.order = j.s("order"); r.unique = j.b("unique"); r.contents = j.b("contents")
        let n = try build(r, to: URL(fileURLWithPath: j.s("to"))) { progress($0, "games") }; dbs[j.s("to")] = nil; return n
    },
    "disc": { j in try writeDisc(try open(j).db, name: j.s("name"), to: URL(fileURLWithPath: j.s("to"))) { progress($0, "games") }; return true },
    "addPGN": { j in let l = PGN.parse(j.s("pgn")); if l.isEmpty { throw CBError("No game was found in this text.") }; try pgnDB(j).add(l); dbs[j.s("db")] = nil; return l.count },

    // Games
    "game": { j in let o = try open(j); return state(hold(try o.db.game(j.i("i")), j.s("db"), j.i("i")), at: j.i("node")) },
    "new": { j in var g = Game(); if !j.s("fen").isEmpty { g.start = try pos(j) }; return state(hold(g)) },
    "pgn": { j in guard let g = PGN.parse(j.s("pgn")).first else { throw CBError("No game was found in this text.") }; return state(hold(g)) },
    "drop": { j in docs[j.i("gid")] = nil; return true },
    "edit": edit,
    "write": { j in PGN.write(try doc(j).g) },
    "saved": { j in try doc(j).edited = false; return true },
    "save": { j in   // into its own PGN file, else as a new game of `to`
        let d = try doc(j)
        if !j.b("new"), let f = d.db, let i = d.index, let p = try open(["db": f]).db as? PGNDatabase { try p.save(d.g, at: i); dbs[f] = nil }
        else { let f = j.s("to"), p = try pgnDB(j, "to"); try p.add([d.g]); dbs[f] = nil; d.db = f; d.index = p.count - 1 }
        d.edited = false
        return ["db": d.db!, "index": d.index!] as J
    },
    "merge": { j in let o = try open(j); guard let g = Game.merged(j.ints("ids").compactMap { try? o.db.game($0) }) else { throw CBError("These games cannot be merged: they do not start from the same position.") }; let d = hold(g); d.edited = true; return state(d) },
    "addGame": { j in let d = try doc(j), o = try open(j); d.change { g in for i in j.ints("ids") { if let x = try? o.db.game(i) { g.merge(x, comment: x.header.title, plies: j.i("plies") > 0 ? j.i("plies") : .max) } } }; return state(d, at: j.i("node")) },

    // Positions
    "legal": { j in let p = try pos(j); return p.legalMoves().map { ["u": $0.uci, "m": move($0), "s": p.san($0)] as J } },
    "line": { j in   // the engine's moves in words
        let p = try pos(j); var q = p, l: [Move] = []
        for u in j["moves"] as? [String] ?? [] { guard let m = q.parseUCI(u) else { break }; l.append(m); q.apply(m) }
        return ["s": san(l, from: p), "m": l.map(move), "fen": q.fen] as J
    },
    // What a language model is told: the facts about a position, and the moves of a review to comment on
    "named": { j in let d = try doc(j), p = d.g.position(at: j.i("node")); return Brief.named(j.s("q"), p).map { ["u": $0.uci, "fen": p.after($0).fen] } },
    "facts": { j in
        let d = try doc(j), n = j.i("node"), p = d.g.position(at: n)
        func line(_ l: J, _ p: Position) -> Brief.Line { var q = p, m: [Move] = []; for u in l["pv"] as? [String] ?? [] { guard let x = q.parseUCI(u) else { break }; m.append(x); q.apply(x) }; return .init(cp: l.i("cp"), mate: l["mate"] is NSNumber ? l.i("mate") : nil, depth: l.i("depth"), moves: m) }
        let tried = (j["tried"] as? [J] ?? []).compactMap { t in p.parseUCI(t.s("u")).map { ($0, line(t, p.after($0))) } }
        return ["system": Brief.system, "text": Brief.facts(d.g, n, lines: (j["lines"] as? [J] ?? []).map { line($0, p) }, tried: tried, review: d.review), "at": n == 0 ? "Starting position" : Brief.text([d.g.nodes[n].move], from: d.g.position(at: d.g.nodes[n].parent))] as J
    },
    "tasks": { j in let t = try doc(j).tasks; return ["system": Brief.commentator, "again": Brief.again, "parts": stride(from: 0, to: t.count, by: 10).map { Brief.prompt(Array(t[$0..<min($0 + 10, t.count)])) }] as J },
    "comments": { j in let t = try doc(j).tasks; return Dictionary(uniqueKeysWithValues: Brief.comments(j.s("answer"), t).map { (String($0), $1) }) },
    "fen": { j in try pos(j).fen },
    "opening": { j in Openings.name(try pos(j)).map { "\($0.eco) \($0.name)" } ?? "" },
    "ideas": { j in let i = Ideas(try pos(j)); return ["white": i.white, "black": i.black, "general": i.general] },
    "tables": { j in Tablebase.open(j.s("path").isEmpty ? nil : j.s("path")) },
    "tablebase": { j in let p = try pos(j); return Tablebase.moves(p).map { l in ["result": Tablebase.result(p) as Any, "moves": l.map { ["u": $0.move.uci, "s": p.san($0.move), "result": $0.result, "distance": $0.distance] as J }] as J } ?? [:] as J },
    "book": { j in let p = try pos(j), u = URL(fileURLWithPath: j.s("path")); if u.pathExtension == "bin" { return try OpeningBook(u).moves(p).map { json($0, p) } }; return try CTGBook(URL(fileURLWithPath: j.s("path"))).moves(p).map { json($0, p) } },
    "live": { j in
        let p = try pos(j), d = { (k: String) in j[k] is String ? Data(j.s(k).utf8) : nil }
        let r = liveBook.sheet(p, explorer: d("explorer"), cloud: d("cloud"), all: j["all"] as? String, pv: j["pv"] as? String, visit: !j.b("again"))
        var a: J = ["moves": r.moves.map { json($0, p) }, "visits": r.visits]
        if let e = r.eval { a["eval"] = ["cp": e.cp, "mate": e.mate as Any? ?? NSNull(), "depth": e.depth, "source": e.source, "line": san(e.line.reduce(into: ([Move](), p)) { s, u in if s.0.count < 12, let m = s.1.parseUCI(u) { s.0.append(m); s.1 = s.1.after(m) } }.0, from: p)] as J }
        return a
    },
    "liveKeep": { j in
        liveBook.keep(try pos(j), .init(cp: j.i("cp"), mate: j["mate"] as? Int, depth: j.i("depth"), source: j.s("source"), line: j["pv"] as? [String] ?? []))
    },
    "explorer": { j in let p = try pos(j); return try explorerMoves(Data(j.s("json").utf8), p).map { json($0, p) } },
    "reference": { j in
        let o = try open(j), p = try pos(j), r = reference(o.db, p, filter(j), in: j.b("fast") ? positions(o) : o.index, cancelled: cancelled)
        o.views[j.s("key")] = r.games
        return ["moves": r.moves.map { json($0, p) }, "games": r.games.count, "all": Array(r.games.prefix(2000))] as J
    },
    "similar": { j in try similar(try open(j).db, try pos(j), least: j["least"] == nil ? 0.7 : j.d("least"), limit: 200, cancelled: cancelled, progress: { progress($0, "games") }).map { ["game": $0.game, "node": $0.node, "score": $0.score, "flipped": $0.flipped, "fen": $0.position.fen] as J } },
    "novelty": { j in
        guard let g = PGN.parse(j.s("pgn")).first else { return [:] as J }
        let o = try open(j); guard let n = novelty(g, in: o.db, index: positions(o), cancelled: cancelled) else { throw Cancelled() }
        return ["known": n.known, "node": n.node ?? -1, "before": Array(n.before.prefix(100))] as J
    },
    "openingReport": { j in
        let o = try open(j), p = try pos(j)
        guard let r = openingReport(o.db, p, filter(j), in: positions(o), cancelled: cancelled) else { throw stopped ? Cancelled() : CBError("No game of this database reaches the position.") as Error }
        func plans(_ l: [OpeningReport.Plan]) -> [J] { l.map { ["text": $0.text, "games": $0.games, "score": $0.score, "game": $0.example.game, "node": $0.example.node] } }
        return ["name": r.name, "all": json(r.all), "moves": r.moves.map { json($0, p) }, "games": r.games.count, "of": r.sampledFrom ?? 0, "ids": Array(r.games.prefix(2000)), "lines": r.lines.map { ["text": san($0.moves, from: p), "tally": json($0.tally), "moves": $0.moves.map(\.uci)] as J },
                "white": plans(r.white), "black": plans(r.black), "models": r.models.map { ["game": $0.id, "node": $0.node, "header": json($0.header)] as J }, "years": r.years.map(json) as [J], "ratings": r.ratings.map(json) as [J], "players": r.players.map(json) as [J],
                "themes": r.themes.map(json) as [J], "endgames": r.endgames.map(json) as [J], "length": r.length, "shortDraws": r.shortDraws, "first": r.first.map(json) as Any? ?? NSNull()] as J
    },

    // Players
    "player": { j in
        let o = try open(j); guard let s = playerStats(o.headers, j.s("name")) else { throw CBError("There are no games of this player here.") }
        return ["name": s.name, "games": s.games.count, "ids": s.games, "white": json(s.white), "black": json(s.black), "openingsWhite": s.openingsWhite.map(json) as [J], "openingsBlack": s.openingsBlack.map(json) as [J], "opponents": s.opponents.map(json) as [J],
                "years": s.years.map(json) as [J], "strength": s.strength.map(json) as [J], "speeds": s.speeds.map(json) as [J], "performance": s.performance ?? 0, "peak": s.peak, "streak": s.streak, "unbeaten": s.unbeaten, "meanMoves": s.meanMoves] as J
    },
    "style": { j in
        let o = try open(j); if o.styles == nil { let s = allStyles(o.db, cancelled: cancelled); if stopped { throw Cancelled() }; o.styles = s }
        guard let r = styleReport(o.styles!, j.s("name")) else { return [:] as J }
        return ["summary": r.summary, "games": r.games, "among": r.among, "traits": r.traits.map { ["name": $0.name, "value": $0.value, "usual": $0.usual, "rank": $0.rank, "words": $0.words] as J }] as J
    },
    "errorsStart": { _ in errorReport = ErrorReport(); return true },
    "errorsLine": { j in let g = try open(j).db.game(j.i("i")); var p = g.start; return ["fens": [p.fen] + g.mainline.map { p.apply(g.nodes[$0].move); return p.fen }, "black": g.header.black == j.s("name")] as J },
    "errorsAdd": { j in errorReport.add(try open(j).db.game(j.i("i")), verdicts(j), black: j.b("black"), index: j.i("i")); return json(errorReport) },
    "identify": { j in   // unknown: PGN text of the player's games, `name` as it stands there
        let n = j.s("name"), l = PGN.parse(j.s("pgn")).map { (game: $0, black: $0.header.black == n) }
        return identify(l, in: try open(j).db, except: [n], cancelled: cancelled).map { ["name": $0.name, "score": $0.score, "games": $0.games, "shared": $0.shared.prefix(8).map { ["fen": $0.position.fen, "s": $0.position.san($0.move), "times": $0.times, "usual": $0.usual] as J }] as J }
    },
    "duplicates": { j in duplicates(try open(j).db, cancelled: cancelled) },
    "nameFixes": { j in nameFixes(try open(j).headers).map { ["from": $0.from, "to": $0.to, "games": $0.games, "sure": $0.sure, "why": $0.why] as J } },
    "themes": { _ in Theme.allCases.map(\.name) },

    // Repertoire
    "repertoireAdd": { j in
        let games = j["gid"] != nil ? [try doc(j).g] : j["ids"] != nil ? try { let o = try open(j, "from"); return j.ints("ids").compactMap { try? o.db.game($0) } }() : PGN.parse(j.s("pgn"))
        try addToRepertoire(try pgnDB(j), games, black: j.b("black"), plies: j.i("plies") > 0 ? j.i("plies") : .max); dbs[j.s("db")] = nil
        return true
    },
    "repertoire": { j in   // the chapters with their cards; what is due is the reader's to work out
        chapters(try open(j).db).map { i, g -> J in
            ["i": i, "name": g.header.white, "cards": Repertoire(g, black: j.b("black")).cards.map { c -> J in
                ["id": c.id, "fen": c.position.fen, "node": c.node, "line": san(g.path(to: c.node).map { g.nodes[$0].move }, from: g.start), "last": c.node > 0 ? g.nodes[c.node].move.uci : "",
                 "answers": c.answers.map { ["u": $0.uci, "s": c.position.san($0)] },
                 "note": c.answers.first.flatMap { a in g.nodes[c.node].children.first { g.nodes[$0].move == a } }.map { g.nodes[$0].notes.compactMap { if case .text(let t, _, _) = $0 { return t }; return nil }.joined(separator: " ") } ?? ""]
            }]
        }
    },
    "gaps": { j in
        let o = try open(j); guard let x = positions(o) else { throw Cancelled() }
        return chapters(try open(j, "repertoire").db).flatMap { i, g in Repertoire.gaps(g, black: j.b("black"), in: x, cancelled: cancelled).map { ["chapter": i, "node": $0.node, "line": san(g.path(to: $0.node).map { g.nodes[$0].move } + [$0.move], from: g.start), "games": $0.games, "share": $0.share] as J } }
            .sorted { $0.d("share") > $1.d("share") }
    },

    // Monte Carlo: the engine's lines come in, the next position goes out
    "playout": { j in
        let k = j.i("k")
        if !j.s("fen").isEmpty { playouts[k] = Playout(try pos(j)) }
        guard var p = playouts[k] else { throw CBError("No game is running.") }
        if let l = j["lines"] as? [[String: Any]] { p.play(l.compactMap { x in p.position.parseUCI(x.s("u")).map { ($0, x.i("cp")) } }, roll: j.d("roll")); playouts[k] = p }
        if let r = p.result { playouts[k] = nil; return ["result": r, "moves": p.moves.prefix(24).map(\.uci), "first": p.moves.first.map { p.start.san($0) } ?? "", "line": san(Array(p.moves.prefix(12)), from: p.start)] as J }
        return ["fen": p.position.fen, "ply": p.moves.count] as J
    },

    // Purchased data
    "install": { j in
        let u = URL(fileURLWithPath: j.s("path")), to = URL(fileURLWithPath: j.s("to"))
        switch u.pathExtension.lowercased() {
        case "exe":
            guard let n = NSISInstaller(u) else { throw CBError("foreign") }
            return try n.extract(to: to) { progress($0, $1) }.map(\.path)
        case "cbv", "cbz": return try CBVArchive.extract(u, to: to, password: j["password"] as? String) { progress($0) }.map(\.path)
        default: throw CBError("This file is not one that can be installed.")
        }
    },
    // one round of keeping `file` the same on several computers: dir/in holds the other computers' files, dir/out gets ours
    "shareGames": { j in
        let file = URL(fileURLWithPath: j.s("file")), dir = URL(fileURLWithPath: j.s("dir")), fm = FileManager.default, kind = j.s("kind")
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path + "/in")) ?? []).filter { SharedGames.kind(of: $0) == kind }.sorted()
        if names.isEmpty && !fm.fileExists(atPath: file.path) { return false }
        let r = try SharedGames.merge(file, state: dir.appendingPathComponent(kind + ".json"), others: names.compactMap { try? Data(contentsOf: dir.appendingPathComponent("in/" + $0)) },
                                      remove: !docs.values.contains { $0.db == j.s("file") && $0.index != nil })
        try r.share.write(to: dir.appendingPathComponent("out/" + j.s("name")))
        return ["added": r.added, "removed": r.removed] as J
    },
    "record": { j in   // start: a new recording; else what the board shows at a moment
        if j["start"] != nil { recording = SyncLog(); return true }
        let d = try doc(j); recording.add(ms: j.i("ms"), game: j["whole"] as? Bool == true ? d.g : nil, node: j.i("node")); return true
    },
    "recordEnd": { j in try recording.write(beside: URL(fileURLWithPath: j.s("path"))); return true },
    "gameLinks": { j in gameLinks(try open(j).db).map { [$0.title, $0.link] } },
    "sync": { j in
        try Sync.events(for: URL(fileURLWithPath: j.s("path"))).map { e -> J in
            switch e.action {
            case .load(let g, let n): return ["ms": e.ms, "do": "load", "pgn": PGN.write(g), "game": json(g), "node": n]
            case .goto(let n): return ["ms": e.ms, "do": "goto", "node": n]
            case .play(let m): return ["ms": e.ms, "do": "play", "u": m.uci]
            case .notes(let l): return ["ms": e.ms, "do": "notes", "n": l.map(json) as [J]]
            }
        }
    },
]
