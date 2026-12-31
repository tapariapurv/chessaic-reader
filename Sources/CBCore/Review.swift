import Foundation

/// What a finished engine pass says about a game: a class and a note for each move, and an accuracy for each player.
public struct Review: Sendable {
    public enum Class: Int, CaseIterable, Sendable {
        case brilliant, great, best, excellent, good, inaccuracy, mistake, miss, blunder, book
        public var name: String { "\(self)".capitalized }
        public var symbol: String { ["!!", "!", "★", "✓", "✓", "?!", "?", "✕", "??", "≡"][rawValue] }
        /// Worth a stop when walking through the game.
        public var key: Bool { self != .book && (self < .best || self > .good) }
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        static func > (a: Self, b: Self) -> Bool { b < a }
    }
    public struct Entry: Sendable { public let move: Move, black: Bool, kind: Class, accuracy: Double, note: String, phase: Phase; let written: Bool }
    public enum Phase: String, CaseIterable, Sendable { case opening, middlegame, endgame }
    public let start: Position, entries: [Entry], white: Double?, black: Double?

    /// One verdict per position, so one more than there are moves. The first `book` moves are known theory.
    public init?(start: Position, moves: [Move], verdicts v: [MoveVerdict], book: Int = 0) {
        guard !moves.isEmpty, v.count == moves.count + 1 else { return nil }
        var p = start, list: [Entry] = [], before = 0.0   // what the move before this one gave away
        for (i, m) in moves.enumerated() {
            let a = v[i], b = v[i + 1], s = p.black ? -1 : 1, q = p.after(m), top = a.best.first
            func mine(_ c: Double) -> Double { p.black ? 1 - c : c }
            let had = mine(a.chance), has = mine(b.chance), loss = top == m ? 0 : max(0, had - has)
            let mateBefore = (a.mate ?? 0) * s, mateAfter = (b.mate ?? 0) * s
            let taken = value(p.at(Int(m.to))), only = p.legalMoves().count == 1, mated = q.inCheck && q.legalMoves().isEmpty
            let better = top.flatMap { $0 == m ? nil : p.san($0) }

            var kind: Class = top == m || mated ? .best : loss < 0.02 ? .excellent : loss < 0.05 ? .good : loss < 0.10 ? .inaccuracy : loss < 0.15 ? .mistake : .blunder
            if i < book, loss < 0.10 { kind = .book }
            var offered: Int?
            if kind == .best, !only, !mated, !p.inCheck, !m.isNull {
                if had < 0.9, has >= 0.5 { offered = (0..<64).first { value(q.at($0)) >= 3 && q.gain(on: $0) - taken >= 2 } }
                if offered != nil { kind = .brilliant }
                else if before >= 0.10, p.gain(on: Int(m.to)) < 1 { kind = .great }
            }
            // The opponent slipped and this move gives it back.
            if loss >= 0.10, before >= 0.10, has >= had - before - 0.05 { kind = .miss }

            var say: [String] = [], missedMate = false
            switch kind {
            case _ where mated: say = ["Checkmate."]
            case .book: say = ["Known theory."]
            case .brilliant: say = ["Offers the \(piece(q.at(offered!))) on \(squareName(offered!)), and it works."]
            case .great: say = ["The right answer to the slip before it."]
            case .best: say = [only ? "The only legal move." : mateAfter > 0 ? "Leads to mate in \(mateAfter)." : "The engine’s first choice."]
            default:
                if mateBefore > 0, mateAfter <= 0, let better { say = ["There was mate in \(mateBefore) with \(better)."]; missedMate = true; break }
                if kind == .excellent { say = ["Nearly as strong as \(better ?? "the best move")."]; break }
                if kind == .good { say = ["Playable, but \(better ?? "another move") was stronger."]; break }
                if mateAfter < 0, mateBefore >= 0 { say = ["Allows mate in \(-mateAfter)."] }
                else if let r = b.best.first, value(q.at(Int(r.to))) > 0, q.gain(on: Int(r.to)) - taken >= 1 { say = ["Leaves the \(piece(q.at(Int(r.to)))) on \(squareName(Int(r.to))) open to \(q.san(r))."] }
                else if let t = top, p.gain(on: Int(t.to)) >= 2, better != nil { say = [p.gain(on: Int(t.to)) == value(p.at(Int(t.to))) ? "Passes up a free \(piece(p.at(Int(t.to))))." : "Passes up a chance to win material."] }
                if state(had) != state(has) { say.append("It turns \(state(had)) position into \(state(has)) one.") }
                if let better { say.append("\(better) was best.") }
            }
            // Lichess's published curve, on the winning chances in per cent.
            let acc = loss == 0 ? 100 : min(100, max(0, 103.1668100711649 * exp(-4.354415386753951 * loss) - 3.166924740191411 + 1))
            let army = (0..<64).reduce(0) { let x = p.at($1); return $0 + (x & 7 == 6 ? 0 : value(x)) }   // both sides, without pawns
            list.append(Entry(move: m, black: p.black, kind: kind, accuracy: acc, note: say.joined(separator: " "), phase: army <= 26 ? .endgame : i < 20 ? .opening : .middlegame, written: kind.key || missedMate))
            before = loss; p = q
        }
        // Moves in sharp stretches weigh more: the spread of the chances in a window around each.
        let c = v.map { $0.chance * 100 }, w = min(8, max(2, moves.count / 10))
        let weights = moves.indices.map { i -> Double in
            let from = max(0, i + 2 - w), l = c[from..<min(from + w, c.count)], mean = l.reduce(0, +) / Double(l.count)
            return min(12, max(0.5, (l.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(l.count)).squareRoot()))
        }
        func score(_ black: Bool) -> Double? {
            let l = list.indices.filter { list[$0].black == black }
            guard !l.isEmpty else { return nil }
            let mean = l.reduce(0) { $0 + list[$1].accuracy * weights[$1] } / l.reduce(0) { $0 + weights[$1] }
            return (mean + Double(l.count) / l.reduce(0) { $0 + 1 / max(1, list[$1].accuracy) }) / 2
        }
        self.start = start; entries = list; white = score(false); black = score(true)
    }
    /// How well one side played a part of the game; nil when it had no move there.
    public func accuracy(_ phase: Phase, black: Bool) -> Double? {
        let l = entries.filter { $0.phase == phase && $0.black == black }
        return l.isEmpty ? nil : l.reduce(0) { $0 + $1.accuracy } / Double(l.count)
    }
    /// The strength a side played at in this one game, to the nearest 50; nil when it is too short to say.
    // ponytail: a rough curve from accuracy alone; fit it to rated games if it has to be trusted.
    public func rating(black: Bool) -> Int? {
        guard let a = black ? self.black : white, entries.count(where: { $0.black == black }) >= 5 else { return nil }
        let c: [(Double, Double)] = [(0, 100), (50, 300), (65, 600), (80, 1100), (90, 1500), (95, 2200), (100, 2900)]
        let i = max(1, c.firstIndex { a <= $0.0 } ?? c.count - 1), (x, y) = c[i - 1], (u, w) = c[i]
        return Int(((y + (a - x) / (u - x) * (w - y)) / 50).rounded()) * 50
    }
    public func count(_ k: Class, black: Bool) -> Int { entries.count { $0.kind == k && $0.black == black } }
    /// The review still belongs to this game as long as the main line is the one that was looked at.
    public func fits(_ g: Game) -> Bool { let l = g.mainline; return g.start == start && l.count == entries.count && zip(l, entries).allSatisfy { g.nodes[$0].move == $1.move } }
}

private func value(_ p: Int) -> Int { [0, 0, 9, 3, 3, 5, 1, 0][p & 7] }
private func piece(_ p: Int) -> String { ["", "king", "queen", "knight", "bishop", "rook", "pawn", ""][p & 7] }
private func state(_ c: Double) -> String { c >= 0.76 ? "a winning" : c >= 0.6 ? "a better" : c > 0.4 ? "an equal" : c > 0.24 ? "a worse" : "a losing" }

extension Position {
    /// What the side to move wins by capturing on a square, both sides taking back with their cheapest piece as long as it pays.
    func gain(on s: Int) -> Int {
        func cost(_ m: Move) -> Int { let v = value(at(Int(m.from))); return v == 0 ? 99 : v }   // the king last
        guard value(at(s)) > 0, (at(s) > 8) != black, attacked(s, by: black),
              let m = legalMoves().filter({ $0.to == s }).min(by: { cost($0) < cost($1) }) else { return 0 }
        return max(0, value(at(s)) - after(m).gain(on: s))
    }
}

extension Game {
    /// Exactly the sentences a review writes: a saved file joins them with the reader's own comment, which has to stay.
    private static let written = try! NSRegularExpression(pattern: #"\s*Review: (accuracy( (White|Black) [\d.]+,?)+\.|(\#(Review.Class.allCases.map(\.name).joined(separator: "|")))\.( (Offers the \w+ on \w\d, and it works\.|The right answer to the slip before it\.|There was mate in \d+ with \S+\.|Allows mate in \d+\.|Leaves the \w+ on \w\d open to \S+\.|Passes up a (free \w+|chance to win material)\.|It turns an? \w+ position into an? \w+ one\.|\S+ was best\.))*)"#)
    /// Annotates the main line from an engine pass: marks, better lines, evaluations and written notes. A second review replaces the notes of the first.
    public mutating func review(_ v: [MoveVerdict], book: Int = 0) -> Review? {
        let line = mainline
        guard let r = Review(start: start, moves: line.map { nodes[$0].move }, verdicts: v, book: book) else { return nil }
        // Out with the last review first: its sentences, and the mark that went with them.
        for n in [0] + line {
            var old: [Int] = []
            nodes[n].notes = nodes[n].notes.compactMap {
                guard case .text(let s, let l, let b) = $0, s.contains("Review: ") else { return $0 }
                for (k, marks) in [(Review.Class.brilliant, [3]), (.great, [1]), (.inaccuracy, [6]), (.mistake, [2]), (.miss, [2, 4]), (.blunder, [4])] where s.contains("Review: \(k.name).") { old = marks }
                let own = Self.written.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "").trimmingCharacters(in: .whitespaces)
                return own.isEmpty ? nil : .text(own, lang: l, before: b)
            }
            if !old.isEmpty { nodes[n].notes = nodes[n].notes.compactMap {
                guard case .symbols(let l) = $0 else { return $0 }
                let rest = l.filter { !old.contains($0) }
                return rest.isEmpty ? nil : .symbols(rest)
            } }
        }
        annotate(v)
        func write(_ n: Int, _ t: String?) { if let t { nodes[n].notes.append(.text("Review: " + t, lang: 7, before: false)) } }
        write(0, "accuracy " + [("White", r.white), ("Black", r.black)].compactMap { n, a in a.map { "\(n) \(String(format: "%.1f", $0))" } }.joined(separator: ", ") + ".")
        for (n, e) in zip(line, r.entries) {
            write(n, e.written ? "\(e.kind.name). \(e.note)" : nil)
            let marked = nodes[n].notes.contains { if case .symbols(let l) = $0 { return l.contains { $0 < 10 } }; return false }
            if e.kind < .best, !marked { nodes[n].notes.insert(.symbols([e.kind == .brilliant ? 3 : 1]), at: 0) }
        }
        return r
    }
}

/// What the coach says. The facts come from the review; the voice is his.
public enum Coach {
    private static let openers: [Review.Class: [String]] = [
        .brilliant: ["Wow. I had to look twice!", "Now that is a move to show your friends.", "Courage and calculation in one move."],
        .great: ["Sharp eyes!", "That is how you punish a slip.", "Exactly the moment to be precise."],
        .best: ["Spot on.", "I would have played the same.", "Clean and strong.", "Nothing to add here.", "Textbook."],
        .excellent: ["Very nice.", "A fine move.", "Good instincts.", "That keeps everything under control."],
        .good: ["Solid enough.", "No harm done.", "A sensible move."],
        .inaccuracy: ["Hmm, a little loose.", "Not quite the most precise.", "Close, but there was more here."],
        .mistake: ["Careful!", "This one hurts a bit.", "Take another look at this position."],
        .miss: ["Oh, a chance slipped by!", "The door was open for a moment.", "The other side slipped, and it went unpunished."],
        .blunder: ["Ouch.", "This is the kind of move we learn the most from.", "Oh no. Always check what the other side can do next."],
        .book: ["Still on the well-known path.", "Masters have been here many times.", "Theory so far, and good theory.", "A tried and tested move."],
    ]
    private static let first = [
        "e4": "Ah, the classic. It claims the center and opens lines for the bishop and queen.", "d4": "Solid and ambitious. The queen already guards that pawn.",
        "c4": "The English! It fights for the center from the side.", "Nf3": "Flexible. The knight comes out and the plans stay hidden.",
        "e5": "Meeting it head-on: an equal share of the center.", "c5": "A fight from move one, and no symmetry.", "e6": "Modest, but a very sturdy setup.",
        "c6": "A solid base for the center.", "d5": "Straight into the center.", "Nf6": "Developing and eyeing the center at once.",
    ]
    public static func title(_ k: Review.Class, _ san: String) -> String {
        switch k {
        case .best: "\(san) is best"
        case .book: "\(san) is a book move"
        case .miss: "\(san) is a miss"
        case .excellent, .inaccuracy: "\(san) is an \(k.name.lowercased()) \(k == .excellent ? "move" : "")".trimmingCharacters(in: .whitespaces)
        case .mistake, .blunder: "\(san) is a \(k.name.lowercased())"
        default: "\(san) is a \(k.name.lowercased()) move"
        }
    }
    public static func say(_ e: Review.Entry, _ i: Int, _ san: String) -> String {
        if e.note == "Checkmate." { return "Checkmate! That is how you finish a game." }
        if e.kind == .book, i < 2, let t = first[san] { return t }
        let l = openers[e.kind] ?? [""], t = l[(i / 2 + i) % l.count]
        // Nothing new in these: the title already says it.
        return ["Known theory.", "The engine’s first choice."].contains(e.note) ? t : "\(t) \(e.note)"
    }
    public static func sum(_ r: Review, _ g: Game) -> String {
        let h = g.header, w = h.white.isEmpty ? "White" : h.white, b = h.black.isEmpty ? "Black" : h.black
        var s: [String] = []
        if let x = r.white, let y = r.black { s.append(abs(x - y) < 4 ? (min(x, y) >= 85 ? "A well-played game by both sides!" : "A close fight, with chances for both.") : "\(x > y ? w : b) was the more accurate player here.") }
        if let i = r.entries.indices.first(where: { r.entries[$0].kind == .brilliant }) { s.append("Don’t miss the brilliant \(name(g, i)).") }
        else if let i = r.entries.indices.filter({ [.mistake, .miss, .blunder].contains(r.entries[$0].kind) }).min(by: { r.entries[$0].accuracy < r.entries[$1].accuracy }) { s.append("The biggest turn came with \(name(g, i)).") }
        return s.joined(separator: " ")
    }
    private static func name(_ g: Game, _ i: Int) -> String {
        let n = g.nodes[g.mainline[i]], p = g.position(at: n.parent)
        return "\(p.fullmove)\(p.black ? "…" : ".")\(p.black ? "" : " ")\(p.san(n.move))"
    }
}

extension OpeningBook {
    /// How many of these moves are in the book, from the first on.
    public func length(_ moves: [Move], from start: Position) -> Int {
        var p = start, n = 0
        for m in moves { guard self.moves(p).contains(where: { $0.move == m }) else { break }; p.apply(m); n += 1 }
        return n
    }
}
