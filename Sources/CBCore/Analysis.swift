#if !os(WASI)
import CryptoKit
#endif
import Foundation

/// Mark for a move from White's winning chances (0...1) before and after it: 6 dubious, 2 mistake, 4 blunder.
public func judge(before: Double, after: Double, black: Bool) -> Int? {
    let lost = black ? after - before : before - after
    return lost >= 0.15 ? 4 : lost >= 0.10 ? 2 : lost >= 0.05 ? 6 : nil
}

public struct MoveVerdict: Sendable {
    public var cp: Int, mate: Int?, chance: Double, depth: Int, best: [Move]   // White's view, before the move
    public var second: Double?   // the chance after the second-best move, when the engine looked at two
    public init(cp: Int, mate: Int?, chance: Double, depth: Int, best: [Move], second: Double? = nil) { self.second = second; self.cp = cp; self.mate = mate; self.chance = chance; self.depth = depth; self.best = best }
    /// No legal move left: mate or stalemate.
    public init(over p: Position) { self.init(cp: 0, mate: nil, chance: p.inCheck ? (p.black ? 1 : 0) : 0.5, depth: 0, best: []) }
}

extension Game {
    /// Puts an engine's verdicts on the main line: one per position, so one more than there are moves.
    /// The annotator's own marks and variations stay.
    public mutating func annotate(_ v: [MoveVerdict]) {
        let line = mainline
        guard v.count == line.count + 1 else { return }
        var p = start
        for (i, n) in line.enumerated() {
            let m = nodes[n].move, a = v[i], b = v[i + 1]
            nodes[n].notes.removeAll { if case .eval = $0 { return true }; return false }
            if b.depth > 0 { nodes[n].notes.append(.eval(value: b.mate ?? b.cp, kind: b.mate == nil ? 0 : 1, depth: b.depth)) }
            if let mark = judge(before: a.chance, after: b.chance, black: p.black), let best = a.best.first, best != m {
                let marked = nodes[n].notes.contains { if case .symbols(let l) = $0 { return l.contains { $0 < 10 } }; return false }
                if !marked { nodes[n].notes.insert(.symbols([mark]), at: 0) }
                var at = nodes[n].parent
                if !nodes[at].children.contains(where: { nodes[$0].move == best }) { for x in a.best.prefix(8) { at = play(x, at: at) } }
            }
            p.apply(m)
        }
    }
    /// White's winning chances after each main line move that has an evaluation.
    public var profile: [(node: Int, chance: Double)] {
        mainline.compactMap { n in
            for case .eval(let v, let k, _) in nodes[n].notes { return (n, k == 1 ? (v > 0 ? 1 : 0) : winChance(v)) }
            return nil
        }
    }
}
public func winChance(_ cp: Int) -> Double { 1 / (1 + exp(-Double(cp) / 100 * 0.37)) }

/// Moves of a lichess opening explorer answer, as the side to move sees them.
public func explorerMoves(_ json: Data, _ p: Position) throws -> [BookMove] {
    struct R: Decodable { struct M: Decodable { let uci, san: String; let averageRating: Int?; let white, draws, black: Int }; let moves: [M] }
    return try JSONDecoder().decode(R.self, from: json).moves.compactMap { r in
        guard let m = p.parseUCI(r.uci) ?? p.parseSAN(r.san) else { return nil }
        var b = BookMove(move: m); b.games = r.white + r.draws + r.black; b.draws = r.draws; b.elo = r.averageRating ?? 0
        b.wins = p.black ? r.black : r.white; b.losses = p.black ? r.white : r.black
        return b
    }
}

#if !os(WASI)
/// Installs a downloaded engine, a program or an archive of one, after checking that it is the expected file; returns the program.
public func unpackEngine(_ archive: URL, sha256: String, to dir: URL, named: String = "stockfish") throws -> URL {
    let fm = FileManager.default
    guard SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == sha256 else { throw CBError("The download is damaged. Try again.") }
    try? fm.removeItem(at: dir)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    // Mach-O, thin or universal: the download is the program itself.
    let h = try FileHandle(forReadingFrom: archive); defer { try? h.close() }
    if let m = try h.read(upToCount: 4), [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]].contains(Array(m)) {
        let u = dir.appendingPathComponent(named)
        try fm.copyItem(at: archive, to: u); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        return u
    }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); p.arguments = ["-xf", archive.path, "-C", dir.path]; p.standardError = FileHandle.nullDevice
    try p.run(); p.waitUntilExit()
    let all = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? []
    guard p.terminationStatus == 0, let e = all.first(where: { $0.lastPathComponent.lowercased().hasPrefix(named.lowercased()) && fm.isExecutableFile(atPath: $0.path) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true })
    else { throw CBError("The engine could not be unpacked.") }
    return e
}
#endif
