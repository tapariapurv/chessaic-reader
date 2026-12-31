import Foundation

/// Checks of the pattern search, opening, player and database tools. Returns the names of the failures.
public func selfTestTools() throws -> [String] {
    var bad: [String] = []
    func ok(_ c: Bool, _ n: String) { if !c { bad.append(n) } }
    try fideTest()
    ok(PGN.length(Bytes(Array("1. e4 {99. x} e5 2. Nf3 (2. f4 exf4 3. Nf3) Nc6 3. Bb5 1/2-1/2".utf8)), from: 0) == 3, "move count without PlyCount")
    func g(_ moves: String, _ tags: String = "") -> Game { PGN.parse(Bytes(Array("\(tags)\n\n\(moves)\n".utf8)))[0] }
    func h(_ w: String, _ b: String, _ r: String = "*", _ y: Int = 2000, _ we: Int = 0, _ be: Int = 0) -> String { "[Event \"T\"]\n[White \"\(w)\"]\n[Black \"\(b)\"]\n[Date \"\(y).01.02\"]\n[Result \"\(r)\"]\n[WhiteElo \"\(we)\"]\n[BlackElo \"\(be)\"]" }

    // Engines on another computer
    let cl = { RemoteEngine.clean($0, cores: 4) }
    ok(cl("setoption name Debug Log File value /x") == nil && cl("setoption name SyzygyPath value /x") == nil && cl("go\nquit") == nil && cl("bench") == nil, "remote engine: refused lines")
    ok(cl("setoption name Threads value 64") == "setoption name Threads value 4" && cl("setoption name MultiPV value 3") == "setoption name MultiPV value 3" && cl("go infinite") == "go infinite", "remote engine: allowed lines")
    ok(["100.64.0.1", "192.168.1.5", "pc.local", "mac.tail1.ts.net", "localhost"].allSatisfy(RemoteEngine.near) && !["100.128.0.1", "8.8.8.8", "example.com", "172.32.0.1", ""].contains(where: RemoteEngine.near), "remote engine: private addresses")
    let ad = try RemoteEngine.address("100.64.0.1:8717#abc")
    ok(ad.url.absoluteString == "ws://100.64.0.1:8717/" && ad.token == "abc" && (try? RemoteEngine.address("ws://example.com")) == nil, "remote engine: address")
    var bs = RemoteEngine(); bs.host = "-oProxyCommand=x"; ok((try? bs.sshArguments()) == nil, "remote engine: ssh address")

    // My Games on two computers
    do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func g(_ n: String) -> String { "[White \"\(n)\"]\n[Black \"B\"]\n\n1. e4 e5 {\(n)} *\n\n" }
        var clock = 1000.0, shared: [String: Data] = [:]
        func file(_ d: String) -> URL { dir.appendingPathComponent(d + ".pgn") }
        func put(_ d: String, _ l: [String]) throws { try Data(l.map(g).joined().utf8).write(to: file(d)) }
        func names(_ d: String) throws -> String { let p = try PGNDatabase(file(d)); return (0..<p.count).map { p.header($0).white }.joined() }
        func sync(_ d: String, remove: Bool = true) throws { clock += 1; shared[d] = try SharedGames.merge(file(d), state: dir.appendingPathComponent(d + ".json"), others: shared.filter { $0.key != d }.map(\.value), remove: remove, now: clock).share }
        try put("a", ["1", "2"]); try put("b", ["3"]); try sync("a"); try sync("b"); try sync("a")
        ok(try names("a") == "123" && names("b") == "312", "shared games: both get all")
        try put("a", ["1", "x", "3"]); try put("b", ["3", "1", "y"])   // the same game edited on both
        try sync("a"); try sync("b"); try sync("a")
        ok(try names("a") == "1x3y" && names("b") == "31yx", "shared games: both edits stay, the old game goes")
        try put("a", ["1", "z", "3", "y"]); try sync("a"); try sync("b", remove: false)
        ok(try names("b") == "31yxz", "shared games: nothing moves while a game is open")
        try sync("b"); try sync("a"); ok(try names("b") == "31yz" && names("a") == "1z3y", "shared games: edited again, no stale copy")
        try put("a", []); try sync("a"); ok(try names("a") == "31yz", "shared games: an emptied file comes back")
        let whole = shared["b"]!; shared["b"] = whole.dropLast(9); try put("b", ["3"]); try sync("a"); ok(try names("a") == "31yz", "shared games: a half-copied file is ignored")
        try sync("b"); try sync("a"); ok(try names("a") == "3" && names("b") == "3", "shared games: removing works")
        try put("a", ["3", "1"]); try sync("a"); try sync("b"); ok(try names("b") == "31", "shared games: a removed game can return")
    }

    // Themes
    let opera = g("1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8# 1-0", h("Morphy, Paul", "Duke", "1-0", 1858))
    let k = opera.keys()
    ok(k.themes[.mate] != nil && k.themes[.queenSacrifice] != nil && k.themes[.pieceSacrifice] != nil, "theme sacrifice \(k.themes.keys.map(\.name))")
    let smother = g("1. e4 c6 2. d4 d5 3. Nc3 dxe4 4. Nxe4 Nd7 5. Qe2 Ngf6 6. Nd6# 1-0", h("A", "B", "1-0")).keys()
    ok(smother.themes[.smotheredMate] != nil && smother.themes[.backRankMate] == nil, "smothered mate")
    let trade = g("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Bxc6 dxc6 5. O-O f6 6. d4 exd4 7. Nxd4 c5 8. Nb3 Qxd1 9. Rxd1 Bg4 10. f3 Be6 11. Nc3 Bd6 12. Be3 b6 13. a4 O-O-O 14. a5 Kb7 1-0", h("A", "B", "1-0")).keys()
    ok(trade.themes[.pieceSacrifice] == nil && trade.themes[.queenSacrifice] == nil && trade.themes[.oppositeCastling] != nil, "exchanges are no sacrifices")
    ok(g("1. e4 e5 2. Nf3 Nf6 3. Nxe5 Nxe4 4. Qe2 Nf6 5. Nc6+ Qe7 6. Nxe7 Bxe7 1-0", h("A", "B", "1-0")).keys().themes[.doubleCheck] == nil, "discovered is not double")
    ok(g("1. e4 e5 2. Nf3 Nc6 3. Nxe5 Nxe5 4. d4 Nf3+ 5. Qxf3 Qe7 6. Nc3 Qxe4+ 7. Nxe4 d5 8. Nf6+ Ke7 1-0", h("A", "B", "1-0")).keys().themes[.doubleCheck] == nil, "single check")

    // Endgames and material
    ok(Position(fen: "8/5k2/8/4p3/8/4R3/r4PK1/8 w - - 0 1")!.endgame == "Rook endings: R v R", "rook ending")
    ok(Position(fen: "8/5k2/3b4/4p3/8/4B3/5PK1/8 w - - 0 1")!.endgame == "Bishop endings: B v B", "bishop ending")
    ok(Position(fen: "8/5k2/4b3/4p3/8/4B3/5PK1/8 w - - 0 1")!.endgame == "Bishop endings: B v B, opposite colours", "opposite bishops")
    ok(Position.start.endgame == nil, "no ending")
    let rook = g("1. Re3 Ra5 2. f4 exf4 3. Re1 f3+ 4. Kg3 Rf5 5. Kf2 Kf6 6. Re8 Rf7 1/2-1/2", h("A", "B", "1/2-1/2") + "\n[SetUp \"1\"]\n[FEN \"8/5k2/8/4p3/8/2R5/r4PK1/8 w - - 0 1\"]")
    ok(Material("R* v R*")?.find(rook) == 0 && Material("R v R+P")?.find(rook) == rook.mainline[3] && Material("R v B") != nil && Material("R") == nil && Material("Q v R*")?.find(rook) == nil, "material")

    // Manoeuvres: the other colour is mirrored
    let ruy = g("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O 9. d3 Na5 10. Bc2 c5 11. Nbd2 Nc6 12. Nf1 Re8 13. Ng3 *", h("A", "B"))
    ok(Manoeuvre("Nb1-d2-f1-g3")?.find(ruy) == ruy.mainline.last && Manoeuvre("Bb5-a4-b3-c2")?.find(ruy) != nil && Manoeuvre("Nb1-c3")?.find(ruy) == ruy.mainline[3] && Manoeuvre("Ng1-h3")?.find(ruy) == nil, "manoeuvre")
    ok(Manoeuvre("Nc3-a4-c3")?.find(ruy) != nil && Manoeuvre("Zb1") == nil && Manoeuvre("Bxh7")?.find(ruy) == nil && Manoeuvre("Bxh7") != nil, "manoeuvre mirrored")

    // A database on disk
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tools-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func base(_ l: [(String, String)], _ name: String) throws -> PGNDatabase {
        let u = dir.appendingPathComponent(name + ".pgn"); try l.map { "\($0.0)\n\n\($0.1)\n" }.joined(separator: "\n").write(to: u, atomically: false, encoding: .utf8); return try PGNDatabase(u)
    }
    let najdorf = "1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 "
    let db = try base([
        (h("Fischer, Robert J", "Geller, Efim", "1-0", 1970, 2700, 2600), najdorf + "6. Bc4 e6 7. Bb3 b5 8. O-O Be7 9. f4 O-O 1-0"),
        (h("Fischer, R", "Tal, Mihail", "0-1", 1959, 2600, 2700), najdorf + "6. Bc4 e6 7. Bb3 b5 8. f4 b4 9. Na4 Nxe4 0-1"),
        (h("FISCHER, ROBERT J", "Spassky, Boris", "1/2-1/2", 1972, 2700, 2650), najdorf + "6. Bg5 e6 7. f4 Be7 8. Qf3 Qc7 1/2-1/2"),
        (h("Fischer, Robert J", "Geller, Efim", "1-0", 1970), najdorf + "6. Bc4 e6 7. Bb3 b5 8. O-O Be7 9. f4 O-O 1-0"),
        (h("Karpov, Anatoly", "Spasky, Boris", "1-0", 1974, 2700, 2650), "1. d4 Nf6 2. c4 e6 3. Nf3 b6 4. g3 Bb7 5. Bg2 Be7 1-0"),
        (h("Spassky, Boris", "Karpov, Anatoly", "1-0", 1974, 2650, 2700), "1. d4 Nf6 2. c4 e6 3. Nf3 b6 4. g3 Bb7 5. Bg2 Be7 6. O-O O-O 1-0"),
        (h("Spassky, Boris", "Fischer, Robert J", "1-0", 1960, 2650, 2700), "1. e4 e5 2. f4 exf4 3. Nf3 g5 4. h4 g4 5. Ne5 Nf6 1-0"),
    ], "a")
    var p = Position.start; for s in ["e4", "c5", "Nf3", "d6", "d4", "cxd4", "Nxd4", "Nf6", "Nc3", "a6"] { p.apply(p.parseSAN(s)!) }
    var f = ReferenceFilter(); f.player = "fischer"; f.color = 1
    ok(reference(db, p, f).games.count == 4, "filter player"); f.color = 2; ok(reference(db, p, f).games.isEmpty, "filter colour")
    f = .init(); f.yearFrom = 1971; ok(reference(db, p, f).games == [2], "filter year")
    var fast = Header(); fast.extra = [("TimeControl", "180+2")]; var slow = fast; slow.extra = [("TimeControl", "40/5400+30:1800+30")]
    ok(Speed.of(fast) == .blitz && Speed.of(slow) == .classical, "time control")
    if let x = Positions(db) {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("chessaic-test.positions"); try? x.write(to: f, stamp: [1, 2])
        ok(Positions(file: f, stamp: [1, 2])?.find(.start).count == x.find(.start).count && Positions(file: f, stamp: [1, 3]) == nil, "index on disk"); try? FileManager.default.removeItem(at: f)
        var q = Position.start, same = true
        for s in ["e4", "e5", "Nf3", "Nc6", "Bb5"] { let (a, b) = (reference(db, q), reference(db, q, in: x)); same = same && a.games == b.games && a.moves.map(\.move) == b.moves.map(\.move); if let m = q.parseSAN(s) { q.apply(m) } }
        let n = novelty(try! db.game(0), in: db), m = novelty(try! db.game(0), in: db, index: x)
        ok(n?.known == m?.known && n?.before == m?.before, "novelty by index")
        let c = Position(fen: "rbbnnkrq/pppppppp/8/8/8/8/PPPPPPPP/RBBNNKRQ w GAga - 0 1")
        ok(c?.fen.contains(" KQkq ") == true, "Shredder-FEN castling")
        ok(same && x.find(.start).count > 0, "position index")
    }
    let r = openingReport(db, p)
    ok(r?.all.games == 4 && r?.moves.first.map { p.san($0.move) } == "Bc4" && r?.years.count == 3 && r?.lines.isEmpty == false && r?.first?.year == 1959 && r?.white.contains { $0.text == "Bf1-c4-b3" } == true, "opening report \(r?.white.map(\.text) ?? [])")

    // Novelty: the game itself and later games do not count
    let n = novelty(try db.game(0), in: db)
    ok(n?.node.map { try! db.game(0).path(to: $0).count } == 15 && n?.before == [1] && n?.known.first == 2, "novelty \(n?.known ?? []) \(n?.before ?? [])")

    // Names, duplicates, merge
    let d = duplicates(db); ok(d == [[0, 3]], "duplicates \(d)")
    let fixes = nameFixes((0..<db.count).map(db.header))
    ok(fixes.first { $0.from == "Fischer, R" }?.to == "Fischer, Robert J" && fixes.first { $0.from == "FISCHER, ROBERT J" }?.sure == true, "name forms \(fixes)")
    ok(fixes.first { $0.from == "Spasky, Boris" }.map { $0.to == "Spassky, Boris" && !$0.sure } == true && fixes.count == 3, "name typing error")
    let typo = nameFixes((0..<4).map { var h = db.header(0); h.white = $0 == 0 ? "Carlsen, Magnsu" : "Carlsen, Magnus"; h.black = $0 == 0 ? "Polgar, Daniel" : "Polgar, Daniela"; return h })
    ok(typo.map(\.from) == ["Carlsen, Magnsu"] && !typo[0].sure, "first name typing error \(typo)")
    // Errors: White is level, then gives a won game away on move 3
    let eg = try db.game(0), cps = eg.mainline.indices.map { $0 < 5 ? 20 : -600 } + [-600]
    var er = ErrorReport(); er.add(eg, cps.map { MoveVerdict(cp: $0, mate: nil, chance: winChance($0), depth: 10, best: []) }, black: false, index: 0)
    ok(er.slips.count == 1 && er.slips[0].node == eg.mainline[4] && er.slips[0].lost > 0.3 && er.colors.map(\.id) == ["White"] && er.phases.reduce(0) { $0 + $1.slips } == 1, "error report \(er.slips)")
    let before = try db.game(2)
    try db.rename(Dictionary(uniqueKeysWithValues: fixes.map { ($0.from, $0.to) }))
    ok(db.count == 7 && db.header(2).white == "Fischer, Robert J" && db.header(4).black == "Spassky, Boris" && (try! db.game(2)).mainline.count == before.mainline.count && db.header(2).event == "T" && db.header(2).year == 1972, "rename")
    let copy = try db.backup(); try db.delete([3, 4]); ok(db.count == 5 && (try! PGNDatabase(copy)).count == 7 && db.header(3).white == "Spassky, Boris" && db.header(3).year == 1974, "delete many")
    var m = Game.merged(try (0..<3).map(db.game))!
    ok(m.mainline.count == (try! db.game(0)).mainline.count && m.nodes.contains { $0.children.count == 2 } && PGN.write(m).contains("Tal"), "merge")
    let size = m.nodes.count; m.merge(try db.game(1)); ok(m.nodes.count == size, "merge twice")

    // Players
    let st = playerStats((0..<db.count).map(db.header), "Fischer, Robert J")
    ok(st?.white.games == 3 && st?.black.games == 1 && st?.white.points == 1.5 && st?.opponents.first?.id == "Spassky, Boris" && st?.performance != nil, "player statistics")
    ok(styleReport(allStyles(db), "Fischer, Robert J")?.games == 4, "style")
    let guess = identify([(try db.game(0), false), (try db.game(1), false)], in: db, except: [])
    ok(guess.first?.name == "Fischer, Robert J", "identify \(guess.map(\.name))")

    // Similar positions, also with the colours changed
    let like = similar(db, p); ok(like.count >= 3 && like[0].score > 0.99 && !like[0].flipped, "similar")
    ok(similar(db, Likeness.flipped(p)).first.map { $0.flipped && $0.score > 0.99 } == true, "similar other side")

    // Opening names follow positions, so transpositions count
    if !Openings.isLoaded { Openings.load("eco\tname\tpgn\nB90\tSicilian Defense: Najdorf Variation\t1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6") }
    ok(Openings.classify(g("1. Nf3 c5 2. e4 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 *", h("A", "B")))?.eco == "B90", "opening name")

    // Repertoire: two ways to one position make one card
    var rep = g("1. d4 Nf6 2. c4 e6 3. Nc3 *", h("", "")); rep.merge(g("1. c4 Nf6 2. d4 e6 3. Nf3 *", h("", "")))
    let cards = Repertoire(rep, black: false).cards
    ok(cards.count == 4 && cards.first { $0.answers.count == 2 && $0.position.fullmove == 3 } != nil, "repertoire cards \(cards.count)")
    var mem = Repertoire.answer(nil, right: true); ok(mem.box == 1 && mem.due > .now, "card right"); mem = Repertoire.answer(mem, right: false); ok(mem.box == 0 && mem.due <= .now, "card wrong")
    // Gaps: 1.e4 is met by c5 in the repertoire, by e5 in half of the games
    let many = try! base((0..<40).map { ("[White \"A\($0)\"]", $0 % 2 == 0 ? "1. e4 e5 2. Nf3 *" : "1. e4 c5 2. Nf3 *") }, "gaps")
    let gaps = Repertoire.gaps(g("1. e4 c5 2. Nf3 *", h("", "")), black: false, in: Positions(many)!)
    ok(gaps.count == 1 && gaps[0].move.uci == "e7e5" && gaps[0].games == 20 && gaps[0].share == 0.5, "repertoire gaps \(gaps.count)")
    // Ideas: what a trainer would say about well-known structures
    func ideas(_ fen: String) -> Ideas { Ideas(Position(fen: fen)!, limit: 20) }
    let french = ideas("rnbqkbnr/pp3ppp/4p3/2ppP3/3P4/8/PPP2PPP/RNBQKBNR w KQkq - 0 4"), indian = ideas("r1bq1rk1/pppnn1bp/3p2p1/3Ppp2/2P1P3/2N2N2/PP2BPPP/R1BQ1RK1 w - - 0 10")
    ok(french.white.contains { $0.contains("point to the kingside") } && french.black.contains { $0.contains("chain with f6") }, "ideas, French \(french)")
    ok(indian.white.contains { $0.contains("queenside") && $0.contains("c5") }, "ideas, King's Indian \(indian)")
    let ending = ideas("8/5pk1/8/1P6/8/8/5PP1/R5K1 w - - 0 40")
    ok(ending.white.contains { $0.contains("passed pawn on b5") } && ending.black.contains { $0.contains("Hold up the passed pawn on b5, best with a piece on b6") }, "ideas, passed pawn \(ending)")
    // A playout ends by mate, repetition and a decided score
    var mate = Playout(Position(fen: "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1")!)
    mate.play([(mate.position.parseUCI("a1a8")!, 9999)], roll: 0)
    ok(mate.result == 1, "playout mate")
    var shuffle = Playout(.start)
    for m in ["g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1", "f6g8"] { shuffle.play([(shuffle.position.parseUCI(m)!, 0)], roll: 0.5) }
    ok(shuffle.result == 0, "playout repetition")
    var picks = Set<String>()
    for r in stride(from: 0.0, to: 1, by: 0.05) { var x = Playout(.start); x.play([(x.position.parseUCI("e2e4")!, 30), (x.position.parseUCI("d2d4")!, 25), (x.position.parseUCI("g2g4")!, -120)], roll: r); picks.insert(x.moves[0].uci) }
    ok(picks == ["e2e4", "d2d4"], "playout picks \(picks)")
    // Live Book: answers put together, only deeper evaluations replace older ones, and all of it is there again next time
    let lf = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UInt32.random(in: 0 ... .max)).txt"), lp = Position.start.after(Position.start.parseUCI("e2e4")!)
    var lb = LiveBook(file: lf)
    let ls = lb.sheet(lp, cloud: Data(#"{"depth":30,"pvs":[{"moves":"e7e5 g1f3","cp":22}]}"#.utf8), all: "move:c7c5,score:-15,rank:2|move:g7g5,score:-29995", pv: "score:-18,depth:40,pv:e7e5|g1f3")
    ok(ls.moves.map { [$0.move.uci, "\($0.cp ?? 0)", "\($0.mate ?? 0)"] } == [["c7c5", "15", "0"], ["e7e5", "22", "0"], ["g7g5", "0", "3"]] && ls.eval?.cp == 18 && ls.visits == 1, "live book \(ls)")
    ok(!lb.keep(lp, .init(cp: 5, depth: 39, source: "x", line: [])) && lb.keep(lp, .init(cp: 7, depth: 41, source: "x", line: ["e7e5"])), "live book depth")
    lb = LiveBook(file: lf); let lt = lb.sheet(.start)
    ok(lb.eval(lp)?.cp == 7 && lt.moves.first?.cp == 7 && lb.sheet(lp).visits == 2, "live book on disk")
    try? FileManager.default.removeItem(at: lf)
    // Endgame tables, when a folder with the 3 and 4 piece ones is given
    // Online Database: the same games and the same reference as the PGN it was made from; nothing twice; a cut-off end is dropped.
    do {
        let own = ProcessInfo.processInfo.environment["RIA_PGN"], dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let src = own.map { URL(fileURLWithPath: $0) } ?? dir.appendingPathComponent("a.pgn"), to = dir.appendingPathComponent("a.chessaic")
        if own == nil {
            func t(_ w: String, _ m: String) -> String { "[Event \"Öpen\"]\n[Date \"2026.12.26\"]\n[White \"\(w)\"]\n[Black \"Yuffa,D\"]\n[Result \"1-0\"]\n[WhiteElo \"2804\"]\n[ECO \"B51\"]\n[WhiteFideId \"1503014\"]\n\n\(m) 1-0\n\n" }
            try Data((t("Carlsen,M", "1. e4 c5 2. Nf3 d6 3. Bb5+ Bd7 4. O-O") + t("Carlsen,M", "1. e4 c5 2. Nf3 d6 3. Bb5+ Bd7 4. O-O") + t("Giri,A", "1. Nf3 c5 2. e4 e6 3. d4")).utf8).write(to: src)
        }
        let t0 = Date(), w = try GamesWriter(to), n = try w.add(src, issue: 7), t1 = Date(); try w.finish(issue: 7)
        let f = try GamesFile(to), pgn = try PGNDatabase(src)
        ok(f.count == n && n > 0 && (own != nil || n == 2) && f.issues == [7], "games file \(n) of \(pgn.count)")
        if own != nil { print("games file", n, "of", pgn.count, String(format: "%.2fs", t1.timeIntervalSince(t0)), f.size) }
        ok(try GamesWriter(to).add(src) == 0, "games file twice")
        var p = Position.start; for m in ["e4", "c5", "Nf3"] { if let x = p.legalMoves().first(where: { p.san($0) == m }) { p.apply(x) } }
        let a = reference(f, p), b = (0..<f.count).filter { (try? f.game($0))?.reaches(p) != nil }
        ok(a.games.sorted() == b && !b.isEmpty && a.moves.reduce(0) { $0 + $1.games } == b.count, "games file reference \(a.games.count) \(b.count)")
        let g = try f.game(0); ok(g.header.white == pgn.header(0).white && g.header.extra.contains { $0.0 == "WhiteFideId" }, "games file header")
        ok(PGN.write(g).split(separator: "\n\n").last == (try? pgn.game(0)).map { var x = $0; x.nodes = x.nodes.map { var n = $0; n.notes = []; return n }; return PGN.write(x) }?.split(separator: "\n\n").last, "games file moves")
        let whole = try Data(contentsOf: to); try (whole + whole.prefix(whole.count / 2)).write(to: to)
        ok(try GamesFile(to).count == n, "games file cut off"); _ = try GamesWriter(to)
        ok(try Data(contentsOf: to).count == whole.count, "games file mended")
    } catch { ok(false, "games file: \(error)") }
    do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chessaic-build"); try? FileManager.default.removeItem(at: dir); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func t(_ w: String, _ y: Int, _ m: String) -> String { "[Event \"E\"]\n[Date \"\(y).??.??\"]\n[White \"\(w)\"]\n[Black \"O'Kelly, A\"]\n[Result \"1-0\"]\n\n\(m) 1-0\n\n" }
        let e4 = "1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7", src = dir.appendingPathComponent("s.pgn"), to = dir.appendingPathComponent("b.pgn")
        try Data((t("Tal, M", 1960, e4) + t("Tal, M", 1960, e4) + t("Old, X", 1900, e4) + t("Fischer, R", 1970, "1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3")).utf8).write(to: src)
        var r = Recipe(); r.title = "My {Book}"; r.about = "# Hi\n**A** & b\n\n- one"; r.sources = [src]; r.query.yearFrom = 1950; r.order = "date"
        ok(try build(r, to: to) == 2, "build count"); let db = try PGNDatabase(to), x = try db.text(0)
        ok(db.count == 3 && db.header(0).isText && !db.header(1).isText && x.title == "My {Book}" && x.isHTML && x.body.contains("<h2>Hi</h2>") && x.body.contains("<b>A</b> &amp; b") && x.body.contains("<li>one</li>"), "build text")
        let at = x.body.components(separatedBy: "cblink:").dropFirst().compactMap { $0.components(separatedBy: "\"")[0].removingPercentEncoding }.map { linkedGame(db, $0.components(separatedBy: ",")) }
        ok(at == [1, 2], "build links \(at)")
        let pair = PGNDatabase(Data(["1", "2"].map { "[Event \"M\"]\n[Round \"\($0)\"]\n[White \"Main, a, b\"]\n[Black \"T\"]\n\n1. e4 *\n\n" }.joined().utf8))
        ok(linkedGame(pair, ["tag_game", "Main", "a  b", "T", "", "M", "2", "0"]) == 1, "link by round")
        try Data([137, 80]).write(to: dir.appendingPathComponent("p.png")); try Data("<title>Own</title><img src=\"p.png\"><img src=\"../p.png\">".utf8).write(to: dir.appendingPathComponent("o.html"))
        let own = try GuidingText(file: dir.appendingPathComponent("o.html")); ok(own.title == "Own" && own.body.contains("data:image/png;base64,iVA=") && own.body.contains("../p.png"), "own page")
        try db.save(own, at: nil); try db.save(GuidingText(title: "Plain", body: "öne\n}", isHTML: false), at: 0)
        ok(try db.count == 4 && db.text(3).body == own.body && db.text(0).body == "öne\n}" && !db.text(0).isHTML && db.game(1).mainline.count == 10, "texts saved")
        let disc = dir.appendingPathComponent("disc"); try writeDisc(db, name: "A: B", to: disc)
        let a = try PGNDatabase(disc.appendingPathComponent("A  B.pgn")), b = try PGNDatabase(disc.appendingPathComponent("For ChessBase/A  B.pgn"))
        ok(try a.count == 4 && a.text(3).body == own.body && b.count == 2 && !b.header(0).isText && FileManager.default.fileExists(atPath: disc.appendingPathComponent("Texts/02 Own.html").path), "disc")
    } catch { ok(false, "build: \(error)") }
    if let d = ProcessInfo.processInfo.environment["RIA_SYZYGY"] {
        ok(Tablebase.open(d) >= 4, "tables open")
        for (fen, r) in [("8/8/8/4k3/8/8/4P3/4K3 w - - 0 1", 0), ("8/8/8/8/4k3/8/4P3/4K3 b - - 0 1", 0), ("4k3/8/4K3/4P3/8/8/8/8 w - - 0 1", 1), ("4k3/8/4K3/4P3/8/8/8/8 b - - 0 1", -1), ("8/8/8/8/8/2k5/1q6/K7 w - - 0 1", -9), ("8/8/8/2k5/3Pp3/8/8/4K3 b - d3 0 1", 0)] {
            let p = Position(fen: fen)!
            if r != -9 { ok(Tablebase.result(p) == r, "table \(fen) \(String(describing: Tablebase.result(p)))") }
            guard let l = Tablebase.moves(p) else { ok(p.legalMoves().isEmpty, "table moves \(fen)"); continue }
            ok(l.count == p.legalMoves().count && l[0].result == Tablebase.result(p), "table moves \(fen) \(l.count)")
            for e in l { if let next = Tablebase.result(p.after(e.move)) { ok(e.result == -next, "table \(fen) \(e.move.uci)") } }
        }
    }
    return bad
}
