import Foundation

public enum Annotation: Sendable {
    case text(String, lang: Int, before: Bool)
    case symbols([Int])                              // NAG numbers
    case squares([(color: Int, square: Int)])
    case arrows([(color: Int, from: Int, to: Int)])
    case training(Training)
    case media(kind: Int, path: String)              // 0x0a sound, 0x0b picture, 0x20 video
    case link(url: String, title: String)
    case videoTime(Int)                              // milliseconds
    case medals(Int)
    case eval(value: Int, kind: Int, depth: Int)     // kind 0 centipawns, 1 mate
    case spent(h: Int, m: Int, s: Int)
    case clock(white: Bool, centis: Int)
    case critical(Int)
    case color(Int)
    case other(kind: Int, bytes: [UInt8])
}

public struct Training: Sendable {
    public struct Solution: Sendable { public var move: Move?; public var text = "", points = 0, feedback = "" }
    public var question = "", hints: [String] = [], seconds = 0, points = 0, solutions: [Solution] = []
}

public let medalNames = ["Best game", "Decided tournament", "Model game", "Novelty", "Pawn structure", "Strategy", "Tactics",
                         "With attack", "Defense", "Opening", "Middlegame", "Endgame", "Theoretical novelty", "Blunder", "User", "Correspondence"]
public func medalList(_ bits: Int) -> [String] { medalNames.indices.filter { bits & (1 << $0) != 0 }.map { medalNames[$0] } }

public struct Header: Sendable {
    public var id = 0
    public var isText = false, isDeleted = false
    public var white = "", black = "", event = "", site = "", annotator = "", source = "", whiteTeam = "", blackTeam = ""
    public var date = 0                 // ChessBase packing: year << 9 | month << 5 | day
    public var result = "*", eco = "", round = 0, subround = 0, whiteElo = 0, blackElo = 0, moves = 0, medals = 0, flags = 0
    public var extra: [(String, String)] = []
    public init() {}
    public var year: Int { date >> 9 & 0xfff }
    public var dateText: String {
        let m = date >> 5 & 15, d = date & 31
        if year == 0 { return "" }
        return m == 0 ? "\(year)" : d == 0 ? String(format: "%04d.%02d", year, m) : String(format: "%04d.%02d.%02d", year, m, d)
    }
    public var roundText: String { round == 0 ? "" : subround == 0 ? "\(round)" : "\(round).\(subround)" }
    public static func pack(date s: String) -> Int {
        let p = s.split(whereSeparator: { ".-/".contains($0) }).map { Int($0) ?? 0 }
        return (p.first ?? 0) << 9 | (p.count > 1 ? p[1] : 0) << 5 | (p.count > 2 ? p[2] : 0)
    }
}

public struct Node: Sendable {
    public var move: Move, parent: Int, children: [Int] = [], notes: [Annotation] = []
}

/// Moves in ChessBase stored order: node 0 is the start position, node n the n-th stored move. children[0] is the main line.
public struct Game: Sendable {
    public var header = Header()
    public var start = Position.start
    public var nodes = [Node(move: .null, parent: -1)]
    public init() {}

    @discardableResult public mutating func add(_ m: Move, to parent: Int) -> Int {
        nodes.append(Node(move: m, parent: parent)); nodes[parent].children.append(nodes.count - 1)
        return nodes.count - 1
    }
    /// Follows an existing child or adds the move.
    public mutating func play(_ m: Move, at n: Int) -> Int {
        nodes[n].children.first { nodes[$0].move == m } ?? add(m, to: n)
    }
    public func path(to n: Int) -> [Int] {
        var p: [Int] = [], x = n
        while x > 0 && x < nodes.count { p.append(x); x = nodes[x].parent }
        return p.reversed()
    }
    public func position(at n: Int) -> Position {
        var p = start
        for x in path(to: n) { p.apply(nodes[x].move) }
        return p
    }
    public func next(_ n: Int) -> Int? { nodes[n].children.first }
    public func end(from n: Int = 0) -> Int { var x = n; while let y = next(x) { x = y }; return x }
    public var mainline: [Int] { path(to: end()) }
    public func isMainline(_ n: Int) -> Bool { path(to: n).allSatisfy { nodes[nodes[$0].parent].children.first == $0 } }

    /// Moves the variation containing n one step up at its branching point.
    public mutating func promote(_ n: Int) {
        for x in path(to: n).reversed() {
            let p = nodes[x].parent
            if let i = nodes[p].children.firstIndex(of: x), i > 0 { nodes[p].children.swapAt(i, i - 1); return }
        }
    }
    /// Detaches a move and everything after it; the nodes stay unused so other indexes remain valid.
    public mutating func delete(_ n: Int) {
        guard n > 0 else { return }
        nodes[nodes[n].parent].children.removeAll { $0 == n }
    }
}
