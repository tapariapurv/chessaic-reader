import CBCore
import Foundation

func check(_ c: Bool, _ m: String) { if !c { print("FAIL", m); exit(1) } }

check(perft(.start, 3) == 8902, "perft start")
let kiwi = Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")!
check(perft(kiwi, 3) == 97862, "perft kiwipete")
check(kiwi.fen == "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", "fen")
for m in kiwi.legalMoves() { check(kiwi.parseSAN(kiwi.san(m)) == m, "san \(kiwi.san(m))") }
print("chess rules ok")
let failed = try selfTest()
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
