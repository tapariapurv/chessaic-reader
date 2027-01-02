#if !os(WASI)
import CryptoKit
#endif
import Foundation

/// Checks for the formats no sample file is at hand for. Returns what failed.
public func selfTest() throws -> [String] {
    var bad: [String] = []
    // Start position key as found in a real opening book.
    let root: [UInt8] = [0x56, 0xb6, 0x0f, 0x79, 0x60, 0xf3, 0xa6, 0x0f, 0x58, 0xb0, 0x78, 0xe0, 0xc1, 0xe1, 0xa6, 0x0f, 0x59, 0x60, 0xf3, 0xb6, 0x0f, 0x7f]
    if CTGBook.keys(CTGBook.normalize(.start).0) != [root] { bad.append("ctg key") }

    // One archive member per codec.
    func huff(_ data: String) -> [UInt8] {   // "A" = 0, "B" = 1
        var bits = String(repeating: "0", count: 16 - String(data.count, radix: 2).count) + String(data.count, radix: 2)
        for i in 0..<256 { bits += i == 65 ? "00010" : i == 66 ? "00011" : "0000" }
        bits += data.map { $0 == "A" ? "0" : "1" }.joined()
        while bits.count % 8 != 0 { bits += "0" }
        let c = Array(bits)
        return stride(from: 0, to: c.count, by: 8).map { UInt8(String(c[$0..<$0 + 8]), radix: 2)! }
    }
    // abcde, then 9 bytes from 5 back, then 4 x "z".
    let lz: [UInt8] = [0x00, 0x06] + Array("abcde".utf8) + [0x92, 0x00, 0x01, 0x7a]
    let members: [(String, [UInt8], String)] = [
        ("a.txt", [0] + Array("plain".utf8), "plain"), ("d.html\\b.txt", [2] + huff("ABBA"), "ABBA"), ("c.txt", [1] + lz, "abcdeabcdeabcdzzzz"),
    ]
    func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
    var head: [UInt8] = [8, 0, 3, 0, 173, 0, 3, 0], pool: [UInt8] = []
    for (name, payload, text) in members {
        let packed = le(payload.count, 2) + [0, 0] + payload, off = 8 + 3 * 173 + pool.count
        head += Array(name.utf8) + [UInt8](repeating: 0, count: 128 - name.utf8.count)
        head += le(off, 4) + le(packed.count, 4) + le(text.count, 4) + [UInt8](repeating: 0, count: 9) + le(off, 4) + le(0, 4) + le(packed.count, 8) + le(text.count, 8)
        pool += packed
    }
    var file = head + pool
    file += [UInt8](repeating: 0, count: (8 - file.count % 8) % 8)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ria-selftest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let cbv = dir.appendingPathComponent("t.cbv"), cbz = dir.appendingPathComponent("t.cbz")
    try Data(file).write(to: cbv)
    try CBVArchive.des(Bytes(file), "long password", encrypt: true).write(to: cbz)
    for (u, p) in [(cbv, nil), (cbz, "long password")] as [(URL, String?)] {
        let out = try CBVArchive.extract(u, to: dir.appendingPathComponent(u.pathExtension), password: p)
        for (f, m) in zip(out, members) where try String(contentsOf: f, encoding: .utf8) != m.2 { bad.append("\(u.pathExtension) \(m.0)") }
    }
    do { _ = try CBVArchive.extract(cbz, to: dir, password: "wrong"); bad.append("cbz wrong password") } catch is CBVArchive.WrongPassword {}
    for n in ["..\\x", "a\\..\\..\\x", "C:\\x", ""] where (try? safePath(n, in: dir)) != nil { bad.append("unsafe path \(n)") }
    // Engine verdicts on a game: 1.e4 e5 2.Qh5 Ke7 is a blunder, with the better move as a variation.
    var g = PGN.parse("1. e4 e5 2. Qh5 Ke7 *")[0]
    let at = g.position(at: g.mainline[2]), nc6 = at.parseSAN("Nc6")!
    let v = [30, 30, 30, 20, 0].map { MoveVerdict(cp: $0, mate: nil, chance: winChance($0), depth: 9, best: [nc6]) }
    g.annotate(Array(v.dropLast()) + [MoveVerdict(cp: 0, mate: 1, chance: 1, depth: 9, best: [])])
    let text = PGN.write(g)
    if !text.contains("Ke7 $4") && !text.contains("Ke7??") || !text.contains("Nc6") || !text.contains("%eval #1") || g.profile.count != 4 { bad.append("annotate: \(text)") }
    // Game review: a blunder, a sound sacrifice (Legal's mate), a slip given back, accuracies, and a second run that adds nothing.
    func reviewed(_ pgn: String, _ cps: [Int], _ best: [String], mates: [Int: Int] = [:]) -> (Game, Review?) {
        var g = PGN.parse(pgn)[0], p = g.start, v: [MoveVerdict] = []
        let moves = g.mainline.map { g.nodes[$0].move }
        for i in 0...moves.count {
            let b = i < best.count ? best[i] : "", m = b.isEmpty ? (i < moves.count ? moves[i] : nil) : p.parseSAN(b)
            v.append(p.legalMoves().isEmpty ? MoveVerdict(over: p) : MoveVerdict(cp: cps[i], mate: mates[i], chance: mates[i].map { $0 > 0 ? 1 : 0 } ?? winChance(cps[i]), depth: 9, best: m.map { [$0] } ?? []))
            if i < moves.count { p.apply(moves[i]) }
        }
        let first = g.review(v), once = PGN.write(g), notes = g.nodes.map(\.notes.count)
        _ = g.review(v)
        if PGN.write(g) != once || g.nodes.map(\.notes.count) != notes { bad.append("review twice") }
        var back = PGN.parse(once)[0]
        _ = back.review(v)
        if PGN.write(back) != once { bad.append("review after saving: \(PGN.write(back)) / \(once)") }
        return (g, first)
    }
    let (legal, r1) = reviewed("1. e4 e5 2. Nf3 d6 3. Bc4 Bg4 4. Nc3 g6 {My own note} 5. Nxe5 Bxd1 6. Bxf7+ Ke7 7. Nd5# 1-0", [30, 30, 30, 40, 40, 50, 60, 70, 250, 250, 0, 0, 0, 0], ["", "", "", "", "", "", "", "Nc6", "", "dxe5"], mates: [10: 2, 11: 2, 12: 1])
    if let r = r1 {
        let k = r.entries.map(\.kind)
        if k[8] != .brilliant || k[7] != .blunder || k[9] != .blunder || k[12] != .best || r.entries[12].note != "Checkmate." || !r.entries[9].note.hasPrefix("Allows mate in 2. ") || !r.entries[9].note.hasSuffix("dxe5 was best.") { bad.append("review classes: \(r.entries.map { "\($0.kind) \($0.note)" })") }
        if r.white != 100 || !(20...90).contains(r.black ?? 0) || !r.fits(legal) { bad.append("review accuracy \(r.white ?? -1) \(r.black ?? -1)") }
        let t = PGN.write(legal); if !t.contains("My own note") || !t.contains("Review: Brilliant.") || !t.contains("Review: accuracy") { bad.append("review notes: \(t)") }
    } else { bad.append("no review") }
    let r2 = reviewed("1. e4 e5 2. Qh5 Ke7 3. a3 *", [30, 30, 30, 0, 0, 0], ["", "", "", "Nc6", "Qxe5+", ""], mates: [4: 1]).1
    if r2?.entries[4].kind != .miss || r2?.entries[4].note.hasPrefix("There was mate in 1 with Qxe5#") != true { bad.append("review miss: \(r2?.entries.last?.note ?? "")") }
    var again = reviewed("1. e4 e5 2. Qh5 Ke7 *", [30, 30, 30, 0, 0], ["", "", "", "Nc6"], mates: [4: 1]).0
    _ = again.review([30, 30, 30, 30, 90].map { MoveVerdict(cp: $0, mate: nil, chance: winChance($0), depth: 9, best: [Move(15, 21)]) })
    let marks = again.nodes[again.mainline[3]].notes.compactMap { if case .symbols(let l) = $0 { return l }; return nil }
    if marks != [[6]] { bad.append("review replaces its marks: \(marks)") }
    if ["localhost", "192.168.1.4", "mac.local", "10.0.0.2", "studio"].contains(where: { !isPrivate(host: $0) }) || ["api.openai.com", "8.8.8.8", "10.evil.com", "", "172.32.0.1"].contains(where: isPrivate) { bad.append("private hosts") }
    // What a move does, the only good move, and what a language model is told and believed.
    for (fen, san, want) in [("r3k2r/8/8/3N4/8/8/8/4K3 w - - 0 30", "Nc7+", "The knight forks the king and the rook."), ("r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3", "Bb5", "Develops the bishop."), ("3qk3/8/8/8/8/8/8/R3K2R w KQ - 0 20", "O-O", "Castles: the king is safe and the rook joins in."), ("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 40", "exd5", "Wins a pawn."), ("rnbqkbnr/ppp2ppp/3p4/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3", "Bg4", "Pins the knight on f3 to the queen. Develops the bishop.")] {
        let p = Position(fen: fen)!, t = p.parseSAN(san).map { insight(p, $0) } ?? "illegal"; if !t.hasPrefix(want) { bad.append("insight \(san): \(t)") }
    }
    let duel = PGN.parse("1. e4 e5 2. Nf3 *")[0], dm = duel.mainline.map { duel.nodes[$0].move }
    let dv = [0.5, 0.5, 0.5, 0.5].enumerated().map { i, c in MoveVerdict(cp: 0, mate: nil, chance: c, depth: 9, best: i < 3 ? [dm[i]] : [], second: i == 2 ? 0.3 : 0.5) }
    if let r = Review(start: duel.start, moves: dm, verdicts: dv) {
        if r.entries.map(\.kind) != [.best, .best, .great] || r.entries[2].note != "The only move that holds." { bad.append("review only move: \(r.entries.map(\.note))") }
        let t = Brief.tasks(duel, r, dv), f = Brief.facts(duel, duel.mainline[1], lines: [Brief.Line(cp: 30, mate: nil, depth: 9, moves: [dm[2]])], review: r)
        if t.map(\.index) != [2, 0, 1] || Brief.comments("3: Nf3 brings out the knight and hits e5.", t).count != 1 || !Brief.comments("3: Better was Qh5, which wins at once.", t).isEmpty || Brief.comments("**3:**\nNf3 brings out the knight. After 3. Qh5 White wins.", t) != [2: "Nf3 brings out the knight."] || Brief.secret("It drops a pawn. Nf3 was better.", best: "Nf3+") != "It drops a pawn." { bad.append("comments: \(t.map(\.facts))") }
        if !f.contains("Engine line 1 (+0.30): 2.Nf3") || Brief.named("why not Bc4 or Ke4?", duel.position(at: duel.mainline[1])).count != 1 || Brief.clean("<think>a</think> b") != "b" { bad.append("brief: \(f)") }
    } else { bad.append("review second best") }
    if reviewed("1. e4 *", [30, 30], []).1?.black != nil { bad.append("review of one move") }
    // Theory is only what comes before the book ends, and the estimate needs a real game.
    let flat = [MoveVerdict](repeating: MoveVerdict(cp: 0, mate: nil, chance: 0.5, depth: 1, best: []), count: 5), open = PGN.parse("1. e4 e5 2. Nf3 Nc6 *")[0]
    if let r = Review(start: open.start, moves: open.mainline.map { open.nodes[$0].move }, verdicts: flat, book: 3) {
        if r.entries.map({ $0.kind == .book }) != [true, true, true, false] || r.entries.contains(where: { $0.kind.key }) { bad.append("review book moves") }
        if r.rating(black: false) != nil || r.accuracy(.opening, black: true) != 100 || r.accuracy(.endgame, black: true) != nil { bad.append("review phases") }
    } else { bad.append("review book") }
    if Review(start: g.start, moves: [], verdicts: []) != nil { bad.append("review of nothing") }
    let castle = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")!
    if castle.parseUCI("e1h1") != castle.parseUCI("e1g1") || castle.parseUCI("e1a1") != castle.parseUCI("e1c1") || castle.parseUCI("e1h1") == nil { bad.append("uci castling") }
    let book = try explorerMoves(Data(#"{"moves":[{"uci":"e7e5","san":"e5","averageRating":2400,"white":3,"draws":2,"black":1}]}"#.utf8), g.position(at: g.mainline[0]))
    if book.first?.wins != 1 || book.first?.losses != 3 || book.first?.games != 6 { bad.append("explorer") }
    // A recording read back: names, comments, arrows, variations and node numbers.
    var rec = PGN.parse("[White \"Tal, Mihail\"]\n[Black \"Fischer\"]\n\n1. e4 {Good} (1. d4 d5 (1... Nf6 2. c4) 2. c4) 1... c5 (1... e5 2. Nf3) 2. Nf3 d6 *")[0], log = SyncLog()
    rec.nodes[1].notes.append(.arrows([(2, 12, 28)]))
    let last = rec.nodes.count - 1; log.add(ms: 0, game: rec, node: 0); log.add(ms: 3_661_500, game: nil, node: last)
    let ev = Sync.parse(sidecar: log.text)
    if ev.count == 2, case .load(let g, 0) = ev[0].action, case .goto(let n) = ev[1].action {
        if PGN.write(g) != PGN.write(rec) || g.position(at: n).board != rec.position(at: last).board || ev[1].ms != 3_661_500 { bad.append("video sync: read back") }
    } else { bad.append("video sync") }
    var mate = Game(); mate.start = Position(fen: "7k/P7/8/8/8/8/8/K7 b - - 0 1") ?? .start; log = SyncLog(); log.add(ms: 0, game: mate, node: 0)
    if case .load(let g, _)? = Sync.parse(sidecar: log.text).first?.action { if g.start.board != mate.start.board || !g.start.black { bad.append("video sync: position") } } else { bad.append("video sync: set-up position") }
    if !richText("See [the intro](video:A & B.mp4)").contains("<a href=\"\(videoLink("A & B.mp4"))\">the intro</a>") || linkedVideo(videoLink("x\\A, B.mp4") + ",)") != "A, B.mp4" { bad.append("video links") }
    #if !os(WASI)
    // An engine archive with the program one folder down.
    let inner = dir.appendingPathComponent("pack/stockfish"), tgz = dir.appendingPathComponent("e.tar.gz")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: inner.appendingPathComponent("stockfish-x"), atomically: false, encoding: .utf8)
    try "text".write(to: inner.appendingPathComponent("stockfish.txt"), atomically: false, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inner.appendingPathComponent("stockfish-x").path)
    let tar = Process(); tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); tar.arguments = ["-czf", tgz.path, "-C", dir.appendingPathComponent("pack").path, "stockfish"]
    try tar.run(); tar.waitUntilExit()
    let sum = SHA256.hash(data: try Data(contentsOf: tgz)).map { String(format: "%02x", $0) }.joined()
    if (try? unpackEngine(tgz, sha256: sum, to: dir.appendingPathComponent("out")))?.lastPathComponent != "stockfish-x" { bad.append("engine archive") }
    let mach = Data([0xCF, 0xFA, 0xED, 0xFE, 1]), bare = dir.appendingPathComponent("bare"); try mach.write(to: bare)
    let one = try? unpackEngine(bare, sha256: SHA256.hash(data: mach).map { String(format: "%02x", $0) }.joined(), to: dir.appendingPathComponent("out3"), named: "X")
    if one?.lastPathComponent != "X" || !FileManager.default.isExecutableFile(atPath: one!.path) { bad.append("engine program") }
    if (try? unpackEngine(tgz, sha256: "0", to: dir.appendingPathComponent("out2"))) != nil { bad.append("engine checksum") }
    #endif
    return bad
}
