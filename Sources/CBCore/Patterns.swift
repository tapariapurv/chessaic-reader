import Foundation

let pieceValue = [0, 0, 9, 3, 3, 5, 1]
@inline(__always) func kind(_ x: UInt8) -> Int { x == 0 ? 0 : Int(x > 8 ? x - 8 : x) }

public enum Theme: Int, CaseIterable, Sendable {
    case pieceSacrifice, exchangeSacrifice, queenSacrifice, greekGift, doubleCheck, knightFork, kingWalk, seventhRank, underpromotion, perpetual
    case mate, smotheredMate, backRankMate, oppositeCastling, isolatedPawn, hangingPawns, bishopPair, passedPawn
    public var name: String {
        ["Piece sacrifice", "Exchange sacrifice", "Queen sacrifice", "Bishop sacrifice on h7 or h2", "Double check", "Knight fork", "King walk", "Two rooks on the seventh", "Underpromotion", "Perpetual check",
         "Checkmate", "Smothered mate", "Back-rank mate", "Castling on opposite sides", "Isolated queen’s pawn", "Hanging pawns", "Bishop pair", "Advanced passed pawn"][rawValue]
    }
}

/// What happened in the main line of a game: themes with the node where each first appears, and the endgames it went through.
public struct GameKeys: Sendable { public var themes: [Theme: Int] = [:], endgames: [(name: String, node: Int)] = [] }

/// White and Black pawns as bit sets, one bit a square.
func pawnSets(_ p: Position) -> (UInt64, UInt64) {
    var w: UInt64 = 0, b: UInt64 = 0
    for s in 0..<64 { if p.board[s] == 6 { w |= 1 << UInt64(s) } else if p.board[s] == 14 { b |= 1 << UInt64(s) } }
    return (w, b)
}
private func fileSet(_ s: UInt64) -> [Int] { (0..<8).filter { s >> UInt64($0 * 8) & 0xff != 0 } }

extension Position {
    /// How many pieces of each kind a side has, indexed by kind.
    public func counts(_ blk: Bool) -> [Int] { var c = [Int](repeating: 0, count: 7); for s in 0..<64 where board[s] != 0 && (board[s] > 8) == blk { c[kind(board[s])] += 1 }; return c }
    /// Bishops of one a side that run on different colours.
    public var oppositeBishops: Bool {
        let w = (0..<64).filter { board[$0] == 4 }, b = (0..<64).filter { board[$0] == 12 }
        return w.count == 1 && b.count == 1 && (w[0] / 8 + w[0]) % 2 != (b[0] / 8 + b[0]) % 2
    }
    /// The kind of endgame on the board, such as "Rook endings: R+P v R", or nil while there are too many pieces.
    public var endgame: String? {
        let c = [counts(false), counts(true)]
        for x in c { guard x[2] + x[3] + x[4] + x[5] <= 2, x[2] * 9 + (x[3] + x[4]) * 3 + x[5] * 5 <= 12 else { return nil } }
        func text(_ x: [Int]) -> String { let l = [(2, "Q"), (5, "R"), (4, "B"), (3, "N")].flatMap { Array(repeating: $0.1, count: x[$0.0]) }; return l.isEmpty ? "pawns" : l.joined(separator: "+") }
        func value(_ x: [Int]) -> Int { (2...5).reduce(0) { $0 + x[$1] * [0, 0, 90, 30, 31, 50][$1] } }
        let (a, b) = value(c[0]) >= value(c[1]) ? (c[0], c[1]) : (c[1], c[0]), all = (0..<7).map { a[$0] + b[$0] }
        if value(a) == 0 { return all[6] == 0 ? nil : "Pawn endings" }
        let group = all[2] > 0 ? (all[5] > 0 ? "Queen and rook" : all[3] + all[4] > 0 ? "Queen and minor piece" : "Queen")
            : all[5] > 0 ? (all[3] + all[4] > 0 ? (a[5] > 0 && b[5] > 0 ? "Rook and minor piece" : "Rook against minor piece") : "Rook") : all[3] == 0 ? "Bishop" : all[4] == 0 ? "Knight" : "Bishop and knight"
        return "\(group) endings: \(text(a)) v \(text(b))" + (oppositeBishops && all[2] + all[3] + all[5] == 0 ? ", opposite colours" : "")
    }
}

extension Game {
    /// Walks the main line. `body` gets the node reached, the position before it, the move, and the position after it; false stops.
    @inline(__always) func walk(_ body: (Int, Position, Move, Position) -> Bool) {
        var p = start, n = 0
        while let x = next(n) {
            let q = p.after(nodes[x].move)
            if !body(x, p, nodes[x].move, q) { return }
            p = q; n = x
        }
    }

    public func keys() -> GameKeys {
        var k = GameKeys(), line: [(node: Int, black: Bool, balance: Int, q: Int, r: Int, minor: Int)] = []   // White minus Black after each move
        func mark(_ t: Theme, _ n: Int) { if k.themes[t] == nil { k.themes[t] = n } }
        var castled = [0, 0], checks = [0, 0], fork: (Int, Bool)?, last: (String, Int, Int)?, held: [Theme: (Int, Int)] = [:], final = start
        var bal = 0, q = 0, r = 0, minor = 0, pawns = pawnSets(start), queens = 0
        func count(_ x: UInt8, _ d: Int) {
            let w = x > 8 ? -d : d
            switch kind(x) { case 2: q += w; queens += d; case 5: r += w; case 3, 4: minor += w; default: break }
            bal += w * pieceValue[kind(x)]
        }
        for s in 0..<64 where start.board[s] != 0 { count(start.board[s], 1) }
        let first = (balance: bal, q: q, r: r, minor: minor)
        var ply = 0
        func lasting(_ t: Theme, _ on: Bool, _ n: Int, _ need: Int) {
            guard on else { held[t] = nil; return }
            let (from, c) = held[t] ?? (n, 0); held[t] = (from, c + 1)
            if c + 1 == need { mark(t, from) }
        }
        walk { n, p, m, a in
            ply += 1
            let me = p.black ? 1 : 0, piece = p.board[Int(m.from)], hit = m.castle ? 0 : p.board[Int(m.to)], own: UInt8 = p.black ? 8 : 0
            let ep = kind(piece) == 6 && hit == 0 && m.from / 8 != m.to / 8
            if hit != 0 { count(hit, -1) } else if ep { count(p.black ? 6 : 14, -1) }
            if m.promo != 0 { count(6 + own, -1); count(UInt8(m.promo) + own, 1); if m.promo != 2 { mark(.underpromotion, n) } }
            if kind(piece) == 6 || kind(hit) == 6 { pawns = pawnSets(a) }
            line.append((n, p.black, bal, q, r, minor))
            if m.castle { castled[me] = m.to / 8 == 6 ? 2 : 1; if castled[0] + castled[1] == 3 { mark(.oppositeCastling, n) } }
            if !m.isNull, let king = a.kingSquare(a.black) {
                let check = a.attacked(king, by: p.black)
                checks[me] = check ? checks[me] + 1 : 0
                if check {
                    // Two attackers: without the moved piece there is still a check, and the moved piece gives one too.
                    var without = a; without.board[Int(m.to)] = a.black ? 14 : 6   // a blocker of the defender's colour
                    if without.attacked(king, by: p.black) {
                        var alone = Position(); alone.board = a.board; alone.board[Int(m.from)] = a.black ? 14 : 6
                        if !m.castle && !ep && kind(piece) != 1 && alone.attacked(king, by: p.black) { mark(.doubleCheck, n) }
                    }
                    if kind(piece) == 4, hit != 0, m.to == (p.black ? 57 : 62), king == Int(m.to) - (p.black ? 1 : -1) || king == Int(m.to) + (p.black ? -9 : 9) || king == 48 + (p.black ? 0 : 7) { mark(.greekGift, n) }
                }
                if let f = fork, f.1 == p.black { if Int(m.from) == f.0, kind(hit) == 2 || kind(hit) == 5 { mark(.knightFork, n) }; fork = nil }
                if check && kind(piece) == 3 { fork = (Int(m.to), p.black) }
            }
            if kind(piece) == 1, !m.castle, queens > 0, p.black ? m.to % 8 <= 4 : m.to % 8 >= 3 { mark(.kingWalk, n) }
            if kind(piece) == 5 || kind(piece) == 2 {
                let rank = p.black ? 1 : 6
                if (0..<8).filter({ a.board[$0 * 8 + rank] == 5 + own }).count > 1 { mark(.seventhRank, n) }
            }
            if ply > 8 {
                let structures = [(pawns.0, pawns.1), (pawns.1, pawns.0)].map { (fileSet($0.0), fileSet($0.1)) }
                lasting(.isolatedPawn, structures.contains { $0.0.contains(3) && !$0.0.contains(2) && !$0.0.contains(4) && !$0.1.contains(3) }, n, 10)
                lasting(.hangingPawns, structures.contains { $0.0.contains(2) && $0.0.contains(3) && !$0.0.contains(1) && !$0.0.contains(4) && !$0.1.contains(2) && !$0.1.contains(3) }, n, 8)
                if kind(piece) == 6, m.promo == 0, p.black ? m.to % 8 <= 2 : m.to % 8 >= 5 {
                    let f = Int(m.to) / 8, r = Int(m.to) % 8, his = p.black ? pawns.0 : pawns.1
                    if !(max(0, f - 1)...min(7, f + 1)).contains(where: { x in (0..<8).contains { (p.black ? $0 < r : $0 > r) && his >> UInt64(x * 8 + $0) & 1 == 1 } }) { mark(.passedPawn, n) }
                }
            }
            if hit != 0 || ply == 24 || held[.bishopPair] != nil {
                let w = a.counts(false), b = a.counts(true)
                lasting(.bishopPair, w[4] == 2 && b[4] < 2 && b[3] > 0 || b[4] == 2 && w[4] < 2 && w[3] > 0, n, 16)
            }
            // Endgames need the count of pieces only after captures and promotions.
            if hit != 0 || m.promo != 0 || last != nil {
                let e = hit != 0 || m.promo != 0 ? a.endgame : last?.0
                if let e { last = last?.0 == e ? (e, last!.1, last!.2 + 1) : (e, n, 1) } else { last = nil }
                if let l = last, l.2 == 6, !k.endgames.contains(where: { $0.name == l.0 }) { k.endgames.append((l.0, l.1)) }
            }
            final = a
            return true
        }
        let end = line.last?.node ?? 0
        if final.inCheck && final.legalMoves().isEmpty {
            mark(.mate, end)
            let king = final.kingSquare(final.black)!, m = nodes[end].move, f = king / 8, r = king % 8, own = final.black
            let around = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)].map { (f + $0.0, r + $0.1) }.filter { (0..<8).contains($0.0) && (0..<8).contains($0.1) }.map { final.board[sq($0.0, $0.1)] }
            if kind(final.board[Int(m.to)]) == 3 && around.allSatisfy({ $0 != 0 && ($0 > 8) == own }) { mark(.smotheredMate, end) }
            if [2, 5].contains(kind(final.board[Int(m.to)])), r == (own ? 7 : 0), Int(m.to) % 8 == r || nodes[end].move.promo != 0 {
                let front = (max(0, f - 1)...min(7, f + 1)).map { final.board[sq($0, own ? 6 : 1)] }
                if front.contains(where: { $0 == (own ? 14 : 6) }) { mark(.backRankMate, end) }
            }
        }
        if header.result == "1/2-1/2", max(checks[0], checks[1]) >= 4 { mark(.perpetual, end) }
        // A sacrifice: material given up on purpose that does not come back in the next moves, by a side that did not lose.
        for i in line.indices where i + 5 < line.count || (k.themes[.mate] != nil && i + 1 < line.count) {
            let x = line[i], s = x.black ? -1 : 1
            if header.result == (x.black ? "1-0" : "0-1") { continue }
            func before(_ j: Int) -> (balance: Int, q: Int, r: Int, minor: Int) { j < 0 ? first : (line[j].balance, line[j].q, line[j].r, line[j].minor) }
            let base = [i - 1, i - 3, i - 5].filter { $0 >= -1 }.map { before($0).balance * s }.min()!
            let window = line[(i + 1)..<min(line.count, i + 6)], b = before(i - 1)
            guard line[i + 1].balance * s < x.balance * s, window.allSatisfy({ $0.balance * s < base }) else { continue }
            func all(_ f: ((q: Int, r: Int, minor: Int)) -> Bool) -> Bool { window.allSatisfy { f((($0.q - b.q) * s, ($0.r - b.r) * s, ($0.minor - b.minor) * s)) } }
            if all({ $0.q < 0 }), window.allSatisfy({ $0.balance * s <= base - 2 }) { mark(.queenSacrifice, x.node) }
            else if all({ $0.q == 0 && $0.r == -1 && $0.minor == 1 }) { mark(.exchangeSacrifice, x.node) }
            else if all({ $0.q == 0 && $0.r <= 0 && $0.minor <= 0 && $0.r + $0.minor < 0 }) { mark(.pieceSacrifice, x.node) }
        }
        return k
    }
}

// MARK: Material

/// Piece counts of the two sides, indexed by kind; -1 is any number. Either side may be White.
public struct Material: Equatable, Sendable {
    public var a = [0, 1, -1, -1, -1, -1, -1], b = [0, 1, -1, -1, -1, -1, -1]
    public var plies = 4, oppositeBishops = false
    /// As it was typed.
    public private(set) var text = ""
    public init() {}
    /// "R v B+P": pieces that are not named are not there; pawns may be left open with a star.
    public init?(_ text: String) {
        let sides = text.uppercased().replacingOccurrences(of: "VS.", with: "V").replacingOccurrences(of: "VS", with: "V").replacingOccurrences(of: ":", with: "V").split(separator: "V", omittingEmptySubsequences: false)
        guard sides.count == 2 else { return nil }
        func side(_ s: Substring) -> [Int]? {
            var c = [0, 1, 0, 0, 0, 0, 0]
            for x in s where x != "+" && x != " " && x != "K" {
                if x == "*" { c[6] = -1; continue }
                guard let k = kindLetters.firstIndex(of: x), k > 1 else { return nil }
                if c[k] >= 0 { c[k] += 1 }
            }
            return c
        }
        guard let x = side(sides[0]), let y = side(sides[1]) else { return nil }
        a = x; b = y; self.text = text
    }
    public var isOpen: Bool { a[2...].allSatisfy { $0 < 0 } && b[2...].allSatisfy { $0 < 0 } && !oppositeBishops }
    func fits(_ p: Position) -> Bool {
        let w = p.counts(false), k = p.counts(true)
        func ok(_ c: [Int], _ q: [Int]) -> Bool { (2...6).allSatisfy { q[$0] < 0 || q[$0] == c[$0] } }
        return (ok(w, a) && ok(k, b) || ok(w, b) && ok(k, a)) && (!oppositeBishops || p.oppositeBishops)
    }
    /// The node where the balance starts and then lasts.
    public func find(_ g: Game) -> Int? {
        var from: Int? = fits(g.start) ? 0 : nil, n = from == nil ? 0 : 1, found: Int?, was = from != nil
        g.walk { x, p, m, q in
            if p.board[Int(m.to)] != 0 || m.promo != 0 || p.board[Int(m.from)] & 7 == 6 { was = fits(q) }
            if was { if from == nil { from = x }; n += 1; if n >= plies { found = from; return false } } else { from = nil; n = 0 }
            return true
        }
        return found ?? (from != nil && plies <= 1 ? from : nil)
    }
}

// MARK: Manoeuvres

/// The route of one piece, such as "Nb1-d2-f1-g3". "?" stands for any file or rank and "x" before a square for a capture there.
public struct Manoeuvre: Equatable, Sendable {
    struct Step: Equatable, Sendable { var file: Int?, rank: Int?, takes = false; func fits(_ s: Int, _ flip: Bool) -> Bool { (file ?? s / 8) == s / 8 && (rank.map { flip ? 7 - $0 : $0 } ?? s % 8) == s % 8 } }
    let piece: Int, steps: [Step]
    /// 0 either side, the route mirrored for the other one; 1 White as written; 2 Black as written.
    public var side = 0
    /// The whole route within this many moves of the player.
    public var within = 15
    /// As it was typed.
    public let text: String
    public init?(_ text: String) {
        var t = text.filter { !" +#!".contains($0) }.map { $0 == "–" || $0 == ">" ? "-" : $0 }
        guard let c = t.first else { return nil }
        if let k = kindLetters.firstIndex(of: c), k > 0 { piece = k; t.removeFirst() } else { piece = 6 }
        var l: [Step] = []
        for part in String(t).replacingOccurrences(of: "x", with: "-x").split(separator: "-") {
            var p = part, s = Step(); if p.first == "x" { s.takes = true; p.removeFirst() }
            guard p.count == 2, let f = p.first?.asciiValue, let r = p.last?.asciiValue else { return nil }
            if f != 63 { guard (97...104).contains(f) else { return nil }; s.file = Int(f) - 97 }
            if r != 63 { guard (49...56).contains(r) else { return nil }; s.rank = Int(r) - 49 }
            l.append(s)
        }
        guard !l.isEmpty else { return nil }
        steps = l.count == 1 ? [Step()] + l : l; self.text = text
    }
    /// The node that completes the route.
    public func find(_ g: Game) -> Int? {
        var live: [(step: Int, at: Int, black: Bool, since: Int)] = [], found: Int?, ply = 0
        g.walk { n, p, m, _ in
            ply += 1
            if m.isNull { return true }
            let x = p.board[Int(m.from)], takes = p.board[Int(m.to)] != 0 && !m.castle, flip = side == 0 && p.black
            var add: [(step: Int, at: Int, black: Bool, since: Int)] = []
            if kind(x) == piece && !m.castle && (side == 0 || (side == 2) == p.black) {
                func reach(_ k: Int, _ since: Int) {
                    guard steps[k].fits(Int(m.to), flip), !steps[k].takes || takes else { return }
                    if k == steps.count - 1 { found = n } else { add.append((k, Int(m.to), p.black, since)) }
                }
                if steps[0].fits(Int(m.from), flip) { reach(1, ply) }
                for l in live where l.at == Int(m.from) && l.black == p.black && ply - l.since < within * 2 { reach(l.step + 1, l.since) }
            }
            live.removeAll { $0.at == Int(m.from) || $0.at == Int(m.to) }
            live += add
            return found == nil
        }
        return found
    }
}

// MARK: Similar positions

/// A position reduced to what makes two positions alike: pawns first, then the pieces on the board and where they stand.
public struct Likeness: Sendable {
    let white: UInt64, black: UInt64, board: SIMD64<UInt8>, turn: Bool, count: [[Int]], pieces: Int
    public init(_ p: Position) {
        (white, black) = pawnSets(p); board = p.board; turn = p.black; count = [p.counts(false), p.counts(true)]
        pieces = count.reduce(0) { $0 + $1[2...5].reduce(0, +) }
    }
    /// The same position seen from the other side.
    public static func flipped(_ p: Position) -> Position {
        var q = Position(); q.black = !p.black
        for s in 0..<64 where p.board[s] != 0 { q.board[s / 8 * 8 + 7 - s % 8] = p.board[s] > 8 ? p.board[s] - 8 : p.board[s] + 8 }
        return q
    }
    /// 0...1. A pawn one square off counts half.
    func pawns(_ w: UInt64, _ b: UInt64) -> Double {
        func side(_ x: UInt64, _ y: UInt64) -> (Double, Int) {
            let both = x & y, a = x & ~both, c = y & ~both, near = a & (c << 1 | c >> 1)
            return (Double(both.nonzeroBitCount) + Double(near.nonzeroBitCount) / 2, max(x.nonzeroBitCount, y.nonzeroBitCount))
        }
        let l = side(white, w), r = side(black, b), n = l.1 + r.1
        return n == 0 ? 1 : (l.0 + r.0) / Double(n)
    }
    func men(_ p: Position) -> Double {
        let c = [p.counts(false), p.counts(true)]
        var off = 0, same = 0
        for s in 0..<2 { for k in 2...5 { off += abs(c[s][k] - count[s][k]) * (k == 2 ? 3 : k == 5 ? 2 : 1) } }
        for s in 0..<64 where board[s] != 0 && board[s] & 7 != 6 && board[s] == p.board[s] { same += 1 }
        return max(0, 1 - Double(off) / 8) * 0.6 + Double(same) / Double(pieces + 2) * 0.4
    }
}

public struct Similar: Identifiable, Sendable { public var id: Int { game }; public let game: Int, node: Int, score: Double, flipped: Bool, position: Position }

/// The most similar moment of every main line, best first. Endgames must have the same pieces.
public func similar(_ db: Database, _ p: Position, least: Double = 0.7, limit: Int = 300, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void = { _ in }) -> [Similar] {
    let total = Double(db.count)
    let targets = [(Likeness(p), false), (Likeness(Likeness.flipped(p)), true)], ending = p.endgame != nil
    let all: [Similar] = parallel(db.count, cancelled: cancelled) { i in
        if i % 256 == 0 { progress(Double(i) / total) }
        let h = db.header(i)
        guard !h.isText, !h.isDeleted, let g = try? db.game(i) else { return nil }
        var best: Similar?, pawns = pawnSets(g.start), like = targets.map { $0.0.pawns(pawns.0, pawns.1) }
        g.walk { n, a, m, q in
            if a.board[Int(m.from)] & 7 == 6 || a.board[Int(m.to)] & 7 == 6 { pawns = pawnSets(q); like = targets.map { $0.0.pawns(pawns.0, pawns.1) } }
            for (k, t) in targets.enumerated() where like[k] * 0.65 + 0.35 >= max(least, best?.score ?? 0) && q.black == t.0.turn {
                if ending && t.0.count.map({ Array($0[2...5]) }) != [Array(q.counts(false)[2...5]), Array(q.counts(true)[2...5])] { continue }
                let s = like[k] * 0.65 + t.0.men(q) * 0.35
                if s >= least && s > best?.score ?? 0 { best = Similar(game: i, node: n, score: s, flipped: t.1, position: q) }
            }
            return true
        }
        return best
    }
    return Array(all.sorted { ($1.score, $0.game) < ($0.score, $1.game) }.prefix(limit))
}
