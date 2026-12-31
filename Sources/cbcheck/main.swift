import CBCore
import Foundation

// RIA_LEND=<engine> lends it on port 8798 with the password "secret"; RIA_LINK=<code> asks the engine there for a move.
let env = ProcessInfo.processInfo.environment
if let p = env["RIA_LEND"] { let h = EngineHost(); try h.start(p, token: "secret", port: 8798) { print($0); exit(1) }; dispatchMain() }
if let c = env["RIA_LINK"] {
    var r = RemoteEngine(); r.url = c; r.cores = 1
    let l = try EngineLink(r, onData: { d in if let b = String(decoding: d, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix("bestmove") }) { print(b); exit(0) } }, onEnd: { print($0); exit(2) })
    for s in ["uci", "position startpos", "go depth 8"] { l.send(s) }
    dispatchMain()
}

// cbcheck repertoires <book.bin> <openings.tsv> <out.pgn> makes the ready-made repertoires from the book: the side that learns has one answer, the other all that masters often play.
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "repertoires" {
    let book = try OpeningBook(URL(fileURLWithPath: CommandLine.arguments[2])); Openings.load(try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8))
    // Name, side, about, then lines: the first is where the opening starts, the others say what the learner plays where the book's favourite does not fit.
    let all: [(String, Bool, String, [String])] = [
        ("Italian Game", false, "Quick development and pressure on f7", ["e4 e5 Nf3 Nc6 Bc4", "e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d3", "e4 e5 Nf3 Nc6 Bc4 Nf6 d3"]),
        ("Ruy Lopez", false, "The classical fight for the centre", ["e4 e5 Nf3 Nc6 Bb5"]),
        ("Scotch Game", false, "Open the centre on move three", ["e4 e5 Nf3 Nc6 d4 exd4 Nxd4"]),
        ("Vienna Game", false, "Flexible, with f4 in the air", ["e4 e5 Nc3", "e4 e5 Nc3 Nf6 f4"]),
        ("Open Sicilian", false, "Main lines with d4 against 1…c5", ["e4 c5", "e4 c5 Nf3 d6 d4", "e4 c5 Nf3 Nc6 d4", "e4 c5 Nf3 e6 d4"]),
        ("Alapin Sicilian", false, "2.c3, a simple answer to 1…c5", ["e4 c5 c3"]),
        ("French Defence: Advance", false, "Space with e5 against 1…e6", ["e4 e6 d4 d5 e5"]),
        ("Caro-Kann: Advance", false, "Space with e5 against 1…c6", ["e4 c6 d4 d5 e5"]),
        ("Queen’s Gambit", false, "Pressure on d5 from the start", ["d4 d5 c4"]),
        ("London System", false, "One solid setup against nearly everything", ["d4", "d4 d5 Bf4", "d4 Nf6 Bf4", "d4 e6 Bf4", "d4 g6 Bf4", "d4 d6 Bf4", "d4 d5 Bf4 Nf6 e3", "d4 Nf6 Bf4 d5 e3", "d4 Nf6 Bf4 e6 e3", "d4 Nf6 Bf4 g6 e3"]),
        ("Catalan Opening", false, "Queen’s Gambit with a bishop on g2", ["d4 Nf6 c4 e6 g3"]),
        ("English Opening", false, "1.c4, control from the side", ["c4"]),
        ("Sicilian: Najdorf", true, "The sharpest answer to 1.e4", ["e4 c5", "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6"]),
        ("French Defence", true, "Solid, with a counter-attack on d4", ["e4 e6"]),
        ("Caro-Kann Defence", true, "Solid, with a free light-squared bishop", ["e4 c6"]),
        ("Open Games: 1…e5", true, "Answers to the Italian, Ruy Lopez and more", ["e4 e5"]),
        ("Scandinavian Defence", true, "Challenge the centre at once", ["e4 d5"]),
        ("Pirc Defence", true, "Let White build, then strike back", ["e4 d6", "e4 d6 d4 Nf6", "e4 d6 d4 Nf6 Nc3 g6"]),
        ("Queen’s Gambit Declined", true, "The classical answer to 1.d4", ["d4 d5", "d4 d5 c4 e6"]),
        ("Slav Defence", true, "Hold d5 and keep the bishop free", ["d4 d5", "d4 d5 c4 c6"]),
        ("King’s Indian Defence", true, "Give up the centre, attack the king", ["d4 Nf6", "d4 Nf6 c4 g6", "d4 Nf6 c4 g6 Nc3 Bg7", "d4 Nf6 c4 g6 Nc3 Bg7 e4 d6", "d4 Nf6 c4 g6 Nf3 Bg7 Nc3 O-O", "d4 Nf6 c4 g6 Nf3 Bg7 g3 O-O", "d4 Nf6 Nf3 g6"]),
        ("Nimzo-Indian Defence", true, "Pin the knight and fight for e4", ["d4 Nf6", "d4 Nf6 c4 e6", "d4 Nf6 c4 e6 Nc3 Bb4"]),
        ("Grünfeld Defence", true, "Let White have the centre, then attack it", ["d4 Nf6", "d4 Nf6 c4 g6", "d4 Nf6 c4 g6 Nc3 d5"]),
        ("Dutch Defence", true, "1…f5, for attacking players", ["d4 f5"]),
    ]
    func parse(_ s: String) -> [Move] { PGN.parse("[White \"a\"]\n\n" + s + " *").first.map { g in g.mainline.compactMap { g.nodes[$0].move } } ?? [] }
    func key(_ p: Position) -> String { p.fen.split(separator: " ").prefix(4).joined(separator: " ") }
    var out = ""
    for (name, black, about, lines) in all {
        var mine: [String: Move] = [:]
        for l in lines { let m = parse(l); check(m.count == l.split(separator: " ").count, "\(name): \(l)"); var p = Position.start; for x in m { if p.black == black { mine[key(p)] = x }; p.apply(x) } }
        let root = parse(lines[0]); var g = Game(), n = 0, p = Position.start
        for m in root { n = g.play(m, at: n); p.apply(m) }
        var chapters: [(String, Game)] = []
        func grow(_ g: inout Game, _ n: Int, _ p: Position, _ ply: Int, _ weight: Double) {
            let l = book.moves(p), sum = l.reduce(0) { $0 + $1.total }
            if p.black == black { if let m = mine[key(p)] ?? (sum >= 40 ? l.first?.move : nil) { let c = g.play(m, at: n); grow(&g, c, p.after(m), ply + 1, weight) }; return }
            guard sum >= 40, ply < 22, weight > 0.02 else { return }
            for m in l.prefix(4) where Double(m.total) / Double(sum) >= 0.1 { let c = g.play(m.move, at: n); grow(&g, c, p.after(m.move), ply + 1, weight * Double(m.total) / Double(sum)) }
        }
        // Down to the first choice of the other side; each of its moves is a chapter.
        while p.black == black, let m = mine[key(p)] ?? book.moves(p).first?.move { n = g.play(m, at: n); p.apply(m) }
        let l = book.moves(p), sum = l.reduce(0) { $0 + $1.total }
        for m in l.prefix(6) where Double(m.total) / Double(sum) >= 0.03 {
            var c = g; let k = c.play(m.move, at: n); grow(&c, k, p.after(m.move), root.count + 2, 1)
            var short = g; let e = short.play(m.move, at: n); if let r = mine[key(p.after(m.move))] { _ = short.play(r, at: e) }
            var title = Openings.classify(short)?.name ?? name; let san = "\(p.fullmove)\(p.black ? "…" : ".")\(p.san(m.move))"; title += ", " + san
            chapters.append((title, c))
        }
        var leaves = 0
        for (t, c) in chapters {
            var c = c; leaves += c.nodes.count { $0.children.isEmpty }
            c.header.white = t; c.header.event = name; c.header.annotator = about; c.header.source = black ? "Black" : "White"; c.header.result = "*"
            out += PGN.write(c) + "\n"
        }
        print(name, chapters.count, "chapters", leaves, "lines")
        check(leaves >= 8, "\(name) has lines")
    }
    try out.write(toFile: CommandLine.arguments[4], atomically: true, encoding: .utf8); print(out.utf8.count, "bytes"); exit(0)
}
// cbcheck book <out> <pgn>... makes the book that comes with the app.
if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "book" {
    let out = URL(fileURLWithPath: CommandLine.arguments[2]), d = OpeningBook.build(try CommandLine.arguments.dropFirst(3).map { try PGNDatabase(URL(fileURLWithPath: $0)) }, least: 5)
    try d.write(to: out)
    let b = try OpeningBook(out), l = b.moves(.start), e4 = b.moves(Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")!)
    check(l.count > 5 && l[0].games > 1000 && ["e2e4", "d2d4"].contains(l[0].move.uci) && e4.contains { $0.move.uci == "c7c5" }, "opening book")
    print(d.count, l.prefix(3).map { "\($0.move.uci) \($0.games) \(Int($0.score))% \($0.elo)" }); exit(0)
}

func check(_ c: Bool, _ m: String) { if !c { print("FAIL", m); exit(1) } }

check(perft(.start, 3) == 8902, "perft start")
let kiwi = Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")!
check(perft(kiwi, 3) == 97862, "perft kiwipete")
check(kiwi.fen == "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", "fen")
for m in kiwi.legalMoves() { check(kiwi.parseSAN(kiwi.san(m)) == m, "san \(kiwi.san(m))") }
print("chess rules ok")
let names = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/openings.tsv")
if let t = try? String(contentsOf: names, encoding: .utf8) { Openings.load(t); check(Openings.isLoaded, "opening names") }
let failed = try selfTest() + selfTestTools()
check(failed.isEmpty, "self test: \(failed)")

for path in CommandLine.arguments.dropFirst() where path.hasSuffix("cbh") {
    let db = try CBHDatabase(URL(fileURLWithPath: path))
    var games = 0, texts = 0, bad = 0, illegal = 0, nodes = 0, kinds: [String: Int] = [:]
    let t0 = Date()
    for i in 0..<db.count {
        let h = db.header(i)
        if h.isText { texts += 1; if (try? db.text(i))?.body.isEmpty != false { print("empty text", i) }; continue }
        do {
            let g = try db.game(i); games += 1; nodes += g.nodes.count
            // Walk the whole tree and check every move is legal.
            var todo = [(0, g.start)]
            while let (n, p) = todo.popLast() {
                for c in g.nodes[n].children {
                    let m = g.nodes[c].move
                    if !m.isNull && !p.legalMoves(from: Int(m.from)).contains(m) { illegal += 1; if illegal < 3 { print("  illegal", m.uci, p.fen, "children", g.nodes[c].children.count) } }
                    todo.append((c, p.after(m)))
                }
            }
            for n in g.nodes { for a in n.notes { kinds[String(String(describing: a).prefix { $0 != "(" }), default: 0] += 1 } }
        } catch { bad += 1; if bad < 4 { print(i, error.localizedDescription) } }
    }
    print(db.name, "games", games, "texts", texts, "bad", bad, "illegal", illegal, "nodes", nodes, String(format: "%.2fs", -t0.timeIntervalSinceNow))
    print(kinds.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
    for i in [0, 1, 2] where i < db.count { let h = db.header(i); print(" ", h.white, "|", h.black, "|", h.event, h.site, h.dateText, h.eco, h.result) }
}

// Round trip through PGN keeps every move and annotation kind that PGN can carry.
for path in CommandLine.arguments.dropFirst() where path.hasSuffix("cbh") {
    let db = try CBHDatabase(URL(fileURLWithPath: path))
    for i in 0..<db.count where !db.header(i).isText {
        let g = try db.game(i), s = PGN.write(g), r = PGN.parse(s)
        // Neighbouring comments may merge, so compare the text without braces and move numbers after comments.
        func plain(_ s: String) -> [Substring] { s.split { " \n{}()".contains($0) }.filter { !$0.hasSuffix("...") } }
        if let q = r.first, let k = zip(plain(PGN.write(q)), plain(s)).enumerated().first(where: { $0.1.0 != $0.1.1 })?.offset {
            print(plain(s)[max(0, k - 6)...].prefix(16).joined(separator: " "), "\n---\n", plain(PGN.write(q))[max(0, k - 6)...].prefix(16).joined(separator: " "))
        }
        check(r.count == 1 && r[0].nodes.count == g.nodes.count && plain(PGN.write(r[0])) == plain(s), "pgn round trip \(i)")
    }
    print("pgn round trip ok")
}
for path in CommandLine.arguments.dropFirst() where path.hasSuffix("pgn") {
    let t0 = Date(), db = try PGNDatabase(URL(fileURLWithPath: path))
    var n = 0; for i in 0..<db.count { n += try db.game(i).nodes.count }
    print(db.name, "games", db.count, "nodes", n, String(format: "%.2fs", -t0.timeIntervalSinceNow), db.header(0).white)
}
// Video sync
for path in CommandLine.arguments.dropFirst() where path.hasSuffix("wmv") || path.hasSuffix("mp4") {
    let ev = try Sync.events(for: URL(fileURLWithPath: path))
    var game: Game?, node = 0, illegal = 0, lost = 0, loads = 0, custom = 0
    for e in ev {
        switch e.action {
        case .load(let g, let n):
            game = g; node = n; loads += 1; if n >= g.nodes.count { lost += 1; node = 0 }
            if g.start != .start { custom += 1 }
            var todo = [(0, g.start)]
            while let (n, p) = todo.popLast() { for c in g.nodes[n].children {
                let m = g.nodes[c].move
                if !m.isNull && !p.legalMoves(from: Int(m.from)).contains(m) { illegal += 1; if illegal < 3 { print("  load", e.ms, m.uci, p.fen, "from", g.nodes[n].move.uci) } }
                todo.append((c, p.after(m))) } }
        case .goto(let n): if n < game?.nodes.count ?? 0 { node = n } else { lost += 1 }
        case .play(let m):
            guard var g = game else { lost += 1; continue }
            let p = g.position(at: node), c = Sync.complete(m, p)
            if !p.legalMoves(from: Int(c.from)).contains(c) { illegal += 1; if illegal < 4 { print("  play", e.ms, c.uci, p.fen, "node", node) } }
            node = g.play(c, at: node); game = g
        case .notes: break
        }
    }
    print(URL(fileURLWithPath: path).lastPathComponent, "events", ev.count, "loads", loads, "custom", custom, "illegal", illegal, "lost", lost, "last", (ev.last?.ms ?? 0) / 1000, "s")
}
// Installers: list, and extract when RIA_EXTRACT names a folder.
for path in CommandLine.arguments.dropFirst() where path.hasSuffix("exe") {
    guard let x = NSISInstaller(URL(fileURLWithPath: path)) else { print("not NSIS", path); continue }
    print("installer files", x.items.count); for i in x.items { print("  ", i.path) }
    if let d = ProcessInfo.processInfo.environment["RIA_EXTRACT"] {
        let t0 = Date(), out = try x.extract(to: URL(fileURLWithPath: d))
        print("extracted", out.count, String(format: "%.1fs", -t0.timeIntervalSinceNow))
    }
}
for path in CommandLine.arguments.dropFirst() where path.hasSuffix("cbh") || path.hasSuffix("pgn") {
    let db = try openDatabase(URL(fileURLWithPath: path)), t0 = Date()
    var p = Position.start; for s in ["e4", "c5", "Nf3", "d6"] { p.apply(p.parseSAN(s)!) }
    let r = reference(db, p)
    var q = Query(); q.position = p
    check(search(db, q).count == r.games.count, "position search")
    print("reference", r.games.count, "games", r.moves.prefix(3).map { "\(p.san($0.move)) \($0.games)" }, String(format: "%.2fs", -t0.timeIntervalSinceNow), "players", Report.players((0..<db.count).map(db.header)).count)
}
// The new tools, timed on a whole database.
for path in CommandLine.arguments.dropFirst() where ProcessInfo.processInfo.environment["RIA_TOOLS"] != nil {
    let db = try openDatabase(URL(fileURLWithPath: path)), hs = (0..<db.count).map(db.header)
    func timed<T>(_ n: String, _ f: () throws -> T, _ show: (T) -> String) rethrows { let t0 = Date(), r = try f(); print(n, String(format: "%.2fs", -t0.timeIntervalSinceNow), show(r)) }
    print(path.split(separator: "/").last!, db.count)
    var p = Position.start; for s in ["e4", "c5", "Nf3", "d6", "d4", "cxd4", "Nxd4", "Nf6", "Nc3", "a6"] { p.apply(p.parseSAN(s)!) }
    let who = Report.players(hs).max { $0.games < $1.games }!.id
    timed("keys", { parallel(db.count) { i -> GameKeys? in try? db.game(i).keys() } }) { l in
        let e = Dictionary(grouping: l.flatMap(\.endgames), by: \.name).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }.prefix(5).map { "\($0.0) \($0.1)" }
        return Theme.allCases.map { t in "\(t.name) \(l.count { $0.themes[t] != nil })" }.joined(separator: ", ") + " | " + e.joined(separator: ", ") }
    timed("headers", { parallel(db.count) { db.header($0).moves } }) { "\($0.reduce(0, +))" }
    var x: Positions?
    timed("index", { x = Positions(db) }) { "" }
    timed("cut short", { parallel(db.count) { i -> String? in guard let g = try? db.game(i) else { return "unreadable" }; let h = db.header(i); return (g.mainline.count + 1) / 2 + g.start.fullmove - 1 < h.moves - 1 ? "\(i) \(h.title)" : nil } }) { "\($0.count) \($0.prefix(4))" }
    timed("find start", { reference(db, .start, in: x) }) { "\($0.games.count)" }
    timed("find line", { reference(db, p, in: x) }) { "\($0.games.count) \(reference(db, p).games == $0.games)" }
    timed("quick report", { openingReport(db, p, in: x) }) { "\($0?.all.games ?? 0)" }
    if let g = try? db.game(db.count / 2) {
        timed("quick novelty", { novelty(g, in: db, index: x) }) { n in "same: \(n?.known == novelty(g, in: db)?.known)" }
    }
    timed("report", { openingReport(db, p) }) { r in
        guard let r else { return "none" }
        let lines = r.lines.prefix(3).map { l -> String in var q = p; return l.moves.map { m in let s = q.san(m); q.apply(m); return s }.joined(separator: " ") + " \(l.tally.games)" }
        return "\(r.name) \(r.all.games) W \(r.white.map { "\($0.text) \($0.games)" }) B \(r.black.map { "\($0.text) \($0.games)" }) lines \(lines)" }
    timed("similar", { similar(db, p) }) { "\($0.count) \($0.prefix(3).map { String(format: "%.2f", $0.score) })" }
    var q = Query(); q.material = Material("R v B+P*"); timed("material", { search(db, q) }) { "\($0.count)" }
    q = Query(); q.manoeuvre = Manoeuvre("Nb1-d2-f1-g3"); timed("manoeuvre", { search(db, q) }) { "\($0.count)" }
    timed("duplicates", { duplicates(db) }) { "\($0.count)" }
    timed("names", { nameFixes(hs) }) { l in "\(l.count) \(l.filter(\.sure).prefix(4).map { "\($0.from)>\($0.to)" }) \(l.filter { !$0.sure }.prefix(4).map { "\($0.from)>\($0.to)" })" }
    try timed("novelty", { novelty(try db.game(db.count - 1), in: db) }) { "\($0?.known.prefix(24).map(String.init).joined(separator: " ") ?? "") \($0?.before.count ?? 0)" }
    var st: [String: Style] = [:]; timed("styles", { allStyles(db) }) { st = $0; return "\($0.count)" }
    if let r = styleReport(st, who) { print(who.prefix(3), r.summary, r.traits.map { String(format: "%@ %.2f/%.2f", $0.name, $0.value, $0.rank) }.joined(separator: ", ")) }
    // Hide a third of one player's games and look for the player in the rest.
    let mine = hs.indices.filter { hs[$0].white == who || hs[$0].black == who }, sample = mine.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
    try timed("identify", { identify(try sample.map { (try db.game($0), hs[$0].black == who) }, in: db) }) { "\($0.prefix(3).map { "\($0.name.prefix(4)) \(Int($0.score))" })" }
}

// RIA_ERRORS=<engine>, RIA_WHO=<player>: an error report on the newest games, as the app makes it.
for path in CommandLine.arguments.dropFirst() { if let sf = ProcessInfo.processInfo.environment["RIA_ERRORS"], let who = ProcessInfo.processInfo.environment["RIA_WHO"] {
    let db = try openDatabase(URL(fileURLWithPath: path)), e = Process(), i = Pipe(), o = Pipe()
    e.executableURL = URL(fileURLWithPath: sf); e.standardInput = i; e.standardOutput = o; try e.run()
    func say(_ s: String) { i.fileHandleForWriting.write(Data((s + "\n").utf8)) }
    let mine = (0..<db.count).map(db.header).filter { $0.white == who || $0.black == who }.sorted { $0.date > $1.date }.prefix(16)
    var all = ErrorReport(), text = Data()
    for h in mine {
        let g = try db.game(h.id), moves = g.mainline.map { g.nodes[$0].move }; var p = g.start, v: [MoveVerdict] = []
        for k in 0...moves.count {
            if p.legalMoves().isEmpty { v.append(.init(over: p)) } else {
                say("position fen \(p.fen)\ngo movetime 50"); var cp = 0, mate: Int?, best: [Move] = [], done = false
                while !done { while let nl = text.firstIndex(of: 10) {
                    let w = String(decoding: text[text.startIndex..<nl], as: UTF8.self).split(separator: " ").map(String.init); text = Data(text[(nl + 1)...])
                    if w.first == "bestmove" { best = [p.parseUCI(w[1])!]; done = true; break }
                    if let s = w.firstIndex(of: "score"), let n = Int(w[s + 2]) { let n = p.black ? -n : n; if w[s + 1] == "mate" { mate = n } else { cp = n; mate = nil } }
                }; if !done { text += o.fileHandleForReading.availableData } }
                v.append(.init(cp: cp, mate: mate, chance: mate.map { $0 > 0 ? 1 : 0 } ?? winChance(cp), depth: 0, best: best))
            }
            if k < moves.count { p.apply(moves[k]) }
        }
        let was = all.slips.count; all.add(g, v, black: h.black == who, index: h.id)
        print(h.title, h.result, "errors", all.slips.count - was, "White’s chances", stride(from: 0, to: v.count, by: 8).map { Int(v[$0].chance * 100) })
    }
    print("accuracy", all.accuracy, "won", all.won, "of", all.winning, "saved", all.saved, "of", all.losing); all.advice.forEach { print($0) }
    say("quit")
} }
