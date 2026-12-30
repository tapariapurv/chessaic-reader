import Foundation

/// Keeps My Games the same on several computers without ever losing a game.
///
/// Every computer writes only its own file to the shared folder, so no cloud service can overwrite one computer's work with
/// another's. A file holds all games of that computer and, in its first line, when games were removed:
/// `%chessaic 1 <hash of the rest> <game>:<time> …`, a negative time for a removed game. The later time wins. An edited game is
/// the old one removed and a new one added, so edits on two computers at once give two games, not a loss.
public enum SharedGames {
    public static let kinds = ["My Games", "White Repertoire", "Black Repertoire"]
    public static func fileName(_ kind: String, _ device: String) -> String { "\(kind) (\(device)).pgn" }
    public static func kind(of file: String) -> String? { file.hasSuffix(".pgn") ? kinds.first { file.hasPrefix($0 + " (") } : nil }

    struct State: Codable { var present: [String] = []; var times: [String: Double] = [:] }
    private static func hash(_ d: Data) -> String { var h: UInt64 = 0xcbf29ce484222325; for c in d { h = (h ^ UInt64(c)) &* 0x100000001b3 }; return String(h, radix: 36) }
    private static func games(_ d: Data) throws -> [(id: String, text: Data)] {
        PGNDatabase(d).texts.map { g in
            var t = g.filter { $0 != 13 }; while let c = t.last, c <= 32 { t.removeLast() }
            return (hash(t), t)
        }
    }
    static func parse(_ d: Data) throws -> (games: [(id: String, text: Data)], times: [String: Double])? {
        guard let nl = d.firstIndex(of: 10) else { return nil }
        let head = String(decoding: d[..<nl], as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\r" }), body = Data(d[(nl + 1)...])
        guard head.count >= 3, head[0] == "%chessaic", head[1] == "1", head[2] == hash(body) else { return nil }   // half copied, or not ours
        var t: [String: Double] = [:]
        for x in head.dropFirst(3) { let p = x.split(separator: ":"); if p.count == 2, let v = Double(p[1]) { t[String(p[0])] = v } }
        return (try games(body), t)
    }

    /// Brings `file` up to date with the other computers' files and returns what this computer should share.
    /// With `remove` false, games removed elsewhere stay in `file` for now, so that the numbers of open games stay right.
    public static func merge(_ file: URL, state: URL, others: [Data], remove: Bool, now: Double = Date().timeIntervalSince1970) throws -> (share: Data, added: Int, removed: Int) {
        let fm = FileManager.default
        var s = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: state))) ?? State()
        let old = fm.fileExists(atPath: file.path) ? try Data(contentsOf: file) : Data(), mine = try games(old), have = Set(mine.map(\.id))
        if have.isEmpty { s.present = [] }   // a lost or new file must not empty the other computers
        func later(_ id: String) -> Double { max(now.rounded(), abs(s.times[id] ?? 0) + 1) }
        for id in s.present where !have.contains(id) { s.times[id] = -later(id) }
        let known = Set(s.present)
        for id in have where !known.contains(id) && (s.times[id] ?? 0) < 0 { s.times[id] = later(id) }
        let files = try others.compactMap(parse)
        for f in files { for (id, t) in f.times where abs(t) > abs(s.times[id] ?? 0) { s.times[id] = t } }
        func gone(_ id: String) -> Bool { (s.times[id] ?? 0) < 0 }

        var all = have, new: [Data] = []
        for f in files { for g in f.games where !gone(g.id) && all.insert(g.id).inserted { new.append(g.text) } }
        let out = remove ? mine.filter { gone($0.id) }.count : 0
        if out > 0 || !new.isEmpty {
            var d = out > 0 ? joined(mine.filter { !gone($0.id) }.map(\.text)) : old
            if !d.isEmpty, d.last != 10 { d.append(10) }
            for g in new { if !d.isEmpty { d.append(10) }; d += g; d.append(10) }
            if out > 0 { try keep(old, of: file, beside: state, now: now) }
            try d.writeSafely(to: file)
        }
        s.present = Array(out > 0 ? all.filter { !gone($0) } : all).sorted()
        try JSONEncoder().encode(s).writeSafely(to: state)
        var once = Set<String>()
        let body = joined(mine.filter { !gone($0.id) && once.insert($0.id).inserted }.map(\.text) + new)
        let head = "%chessaic 1 \(hash(body))" + s.times.sorted { $0.key < $1.key }.map { " \($0.key):\(String(format: "%.0f", $0.value))" }.joined() + "\n"
        return (Data(head.utf8) + body, new.count, out)
    }
    private static func joined(_ l: [Data]) -> Data { var d = Data(); for g in l { if !d.isEmpty { d.append(10) }; d += g; d.append(10) }; return d }
    /// The file as it was, before games leave it. The last 20 are kept.
    private static func keep(_ d: Data, of file: URL, beside state: URL, now: Double) throws {
        let fm = FileManager.default, dir = state.deletingLastPathComponent().appendingPathComponent("Earlier Versions")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = file.deletingPathExtension().lastPathComponent + " "
        try d.writeSafely(to: dir.appendingPathComponent(name + String(format: "%.0f", now) + ".pgn"))
        for f in try fm.contentsOfDirectory(atPath: dir.path).filter({ $0.hasPrefix(name) }).sorted().dropLast(20) { try? fm.removeItem(at: dir.appendingPathComponent(f)) }
    }
}
