import Foundation

/// What is known about a position from everywhere at once: master games, other people's analysis and one's own engine.
/// Evaluations are kept on disk, and only a deeper one takes the place of an older one.
public final class LiveBook {
    public struct Eval: Sendable, Equatable {
        public var cp: Int, mate: Int?, depth: Int, source: String, line: [String]      // White's view
        public init(cp: Int, mate: Int? = nil, depth: Int, source: String, line: [String]) { (self.cp, self.mate, self.depth, self.source, self.line) = (cp, mate, depth, source, line) }
    }
    public struct Sheet: Sendable { public var moves: [BookMove], eval: Eval?, visits: Int }

    private var evals: [String: Eval] = [:], visits: [String: Int] = [:]
    private let file: URL?
    public init(file: URL?) {
        self.file = file
        guard let file, let s = try? String(contentsOf: file, encoding: .utf8) else { return }
        var n = 0
        for l in s.split(separator: "\n") {
            let f = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init); n += 1
            guard f.count == 7 else { continue }          // a line cut short by a crash is left out
            visits[f[0]] = Int(f[4]) ?? 0
            if let cp = Int(f[1]), let d = Int(f[3]) { evals[f[0]] = Eval(cp: cp, mate: Int(f[2]), depth: d, source: f[5], line: f[6].split(separator: " ").map(String.init)) }
        }
        if n > 1000 + 2 * visits.count {
            let all = Data(visits.keys.map(row).joined().utf8)
            #if os(WASI)
            try? all.write(to: file)
            #else
            try? all.write(to: file, options: .atomic)
            #endif
        }
    }
    static func key(_ p: Position) -> String { p.fen.split(separator: " ").prefix(4).joined(separator: " ") }
    private func row(_ k: String) -> String {
        let e = evals[k]
        return "\(k)\t\(e.map { "\($0.cp)" } ?? "")\t\(e?.mate.map { "\($0)" } ?? "")\t\(e?.depth ?? 0)\t\(visits[k] ?? 0)\t\(e?.source ?? "")\t\(e?.line.joined(separator: " ") ?? "")\n"
    }
    private func save(_ k: String) {
        guard let file else { return }
        if let h = try? FileHandle(forWritingTo: file) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(row(k).utf8)); try? h.close() } else { try? Data(row(k).utf8).write(to: file) }
    }
    public func eval(_ p: Position) -> Eval? { evals[Self.key(p)] }
    @discardableResult public func keep(_ p: Position, _ e: Eval) -> Bool {
        let k = Self.key(p)
        if let old = evals[k], old.depth >= e.depth { return false }
        evals[k] = e; save(k); return true
    }

    /// Puts the answers together; each may be missing. `explorer` and `cloud` are Lichess's, `all` and `pv` those of the Chess Cloud Database.
    public func sheet(_ p: Position, explorer: Data? = nil, cloud: Data? = nil, all: String? = nil, pv: String? = nil, visit: Bool = true) -> Sheet {
        var l = explorer.flatMap { try? explorerMoves($0, p) } ?? []
        func note(_ m: Move, _ cp: Int, _ mate: Int?) {
            let i = l.firstIndex { $0.move == m } ?? { l.append(BookMove(move: m)); return l.count - 1 }()
            if l[i].cp == nil { l[i].cp = cp; l[i].mate = mate }
        }
        for part in (all ?? "").split(separator: "|") {
            let f = Self.fields(part)
            if let m = f["move"].flatMap(p.parseUCI), let s = f["score"].flatMap({ Int($0) }) { let v = Self.score(s, p); note(m, v.cp, v.mate) }
        }
        struct Cloud: Decodable { struct PV: Decodable { let moves: String, cp: Int?, mate: Int? }; let depth: Int, pvs: [PV] }
        if let c = cloud.flatMap({ try? JSONDecoder().decode(Cloud.self, from: $0) }) {
            for (i, v) in c.pvs.enumerated() {
                let u = v.moves.split(separator: " ").map(String.init)
                guard let m = u.first.flatMap(p.parseUCI) else { continue }
                note(m, v.cp ?? 0, v.mate)
                if i == 0 { keep(p, Eval(cp: v.cp ?? 0, mate: v.mate, depth: c.depth, source: "Lichess", line: u)) }
            }
        }
        if let pv, let r = pv.range(of: "pv:") {
            let f = Self.fields(pv[..<r.lowerBound]), u = pv[r.upperBound...].split { $0 == "|" || $0.isWhitespace || $0 == "\0" }.map(String.init)
            if let s = f["score"].flatMap({ Int($0) }), let d = f["depth"].flatMap({ Int($0) }), u.first.flatMap(p.parseUCI) != nil {
                let v = Self.score(s, p); keep(p, Eval(cp: v.cp, mate: v.mate, depth: d, source: "Chess Cloud Database", line: u))
            }
        }
        for m in p.legalMoves() { if let e = eval(p.after(m)) { note(m, e.cp, e.mate) } }      // known from an earlier look
        let k = Self.key(p)
        if visit { visits[k, default: 0] += 1; save(k) }
        func worth(_ b: BookMove) -> Int { let v = b.mate.map { $0 > 0 ? 100_000 - $0 : -100_000 - $0 } ?? b.cp ?? -200_000; return b.mate == nil && b.cp == nil ? v : p.black ? -v : v }
        return Sheet(moves: l.sorted { ($0.games, worth($0)) > ($1.games, worth($1)) }, eval: evals[k], visits: visits[k] ?? 0)
    }
    private static func fields(_ s: Substring) -> [String: String] {
        var d: [String: String] = [:]
        for x in s.split(separator: ",") { let kv = x.split(separator: ":", maxSplits: 1); if kv.count == 2 { d[String(kv[0])] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\0")) } }
        return d
    }
    /// The database counts from the side to move, and a mate down from 30000 in half moves.
    private static func score(_ s: Int, _ p: Position) -> (cp: Int, mate: Int?) {
        let w = p.black ? -s : s
        return abs(s) >= 29_000 ? (0, (30_001 - abs(s)) / 2 * w.signum()) : (w.clamped(-10_000, 10_000), nil)
    }
}
private extension Int { func clamped(_ a: Int, _ b: Int) -> Int { Swift.min(b, Swift.max(a, self)) } }
