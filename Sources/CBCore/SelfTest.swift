import CryptoKit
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
    let castle = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")!
    if castle.parseUCI("e1h1") != castle.parseUCI("e1g1") || castle.parseUCI("e1a1") != castle.parseUCI("e1c1") || castle.parseUCI("e1h1") == nil { bad.append("uci castling") }
    let book = try explorerMoves(Data(#"{"moves":[{"uci":"e7e5","san":"e5","averageRating":2400,"white":3,"draws":2,"black":1}]}"#.utf8), g.position(at: g.mainline[0]))
    if book.first?.wins != 1 || book.first?.losses != 3 || book.first?.games != 6 { bad.append("explorer") }
    // An engine archive with the program one folder down.
    let inner = dir.appendingPathComponent("pack/stockfish"), tgz = dir.appendingPathComponent("e.tar.gz")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: inner.appendingPathComponent("stockfish-x"), atomically: true, encoding: .utf8)
    try "text".write(to: inner.appendingPathComponent("stockfish.txt"), atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inner.appendingPathComponent("stockfish-x").path)
    let tar = Process(); tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); tar.arguments = ["-czf", tgz.path, "-C", dir.appendingPathComponent("pack").path, "stockfish"]
    try tar.run(); tar.waitUntilExit()
    let sum = SHA256.hash(data: try Data(contentsOf: tgz)).map { String(format: "%02x", $0) }.joined()
    if (try? unpackEngine(tgz, sha256: sum, to: dir.appendingPathComponent("out")))?.lastPathComponent != "stockfish-x" { bad.append("engine archive") }
    let mach = Data([0xCF, 0xFA, 0xED, 0xFE, 1]), bare = dir.appendingPathComponent("bare"); try mach.write(to: bare)
    let one = try? unpackEngine(bare, sha256: SHA256.hash(data: mach).map { String(format: "%02x", $0) }.joined(), to: dir.appendingPathComponent("out3"), named: "X")
    if one?.lastPathComponent != "X" || !FileManager.default.isExecutableFile(atPath: one!.path) { bad.append("engine program") }
    if (try? unpackEngine(tgz, sha256: "0", to: dir.appendingPathComponent("out2"))) != nil { bad.append("engine checksum") }
    return bad
}
