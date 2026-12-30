import Foundation

/// What each side can aim for, read off the pawns, files, kings and pieces.
public struct Ideas: Sendable {
    public var white: [String] = [], black: [String] = [], general: [String] = []

    public init(_ p: Position, limit: Int = 5) {
        let b = (0..<64).map { Int(p.board[$0]) }
        func at(_ s: Int, _ blk: Bool, _ k: Int) -> Bool { b[s] == k + (blk ? 8 : 0) }
        func all(_ blk: Bool, _ k: Int) -> [Int] { (0..<64).filter { at($0, blk, k) } }
        func file(_ s: Int) -> Int { s >> 3 }
        /// Rank as this side counts it, 0 to 7.
        func rank(_ s: Int, _ blk: Bool) -> Int { blk ? 7 - s & 7 : s & 7 }
        func at(_ f: Int, _ r: Int, _ blk: Bool) -> Int { f * 8 + (blk ? 7 - r : r) }
        let c = [p.counts(false), p.counts(true)]
        let worth = c.map { $0[2] * 9 + ($0[3] + $0[4]) * 3 + $0[5] * 5 }, total = zip(worth, c).map { $0 + $1[6] }
        let ending = worth[0] + worth[1] <= 26, queens = c[0][2] + c[1][2] > 0
        let pawns = [all(false, 6), all(true, 6)], letters = Array("abcdefgh")
        func side(_ s: Int) -> String { file(s) < 4 ? "queenside" : "kingside" }
        func list(_ l: [String]) -> String { l.count < 2 ? l.joined() : l.dropLast().joined(separator: ", ") + " and " + l.last! }

        for blk in [false, true] {
            let me = blk ? 1 : 0, mine = pawns[me], theirs = pawns[1 - me], they = blk ? "White" : "Black"
            var out: [(Int, String)] = []
            func say(_ w: Int, _ t: String) { out.append((w, t)) }
            /// No enemy pawn can ever attack or stop a pawn here.
            func free(_ s: Int, _ files: ClosedRange<Int>) -> Bool { !theirs.contains { files.contains(file($0) - file(s)) && rank($0, blk) > rank(s, blk) } }
            let king = p.kingSquare(blk) ?? 0, foe = p.kingSquare(!blk) ?? 0

            // Material
            let lead = total[me] - total[1 - me]
            if lead >= 2 { say(ending ? 84 : 66, "Exchange pieces, not pawns: the extra material counts more with every trade.") }
            if lead <= -2 { say(60, "Keep the pieces on and exchange pawns, which makes a draw more likely.") }

            // Development and kings
            if p.fullmove <= 16 && !ending {
                let home = [(1, 3), (2, 4), (5, 4), (6, 3)].filter { at(at($0.0, 0, blk), blk, $0.1) }.map { ($0.1 == 3 ? "knight on " : "bishop on ") + squareName(at($0.0, 0, blk)) }
                if home.count >= 2 { say(92, "Finish development: the \(list(home)) have not moved yet.") }
                if p.castling & (blk ? 12 : 3) != 0 { say(88, "Bring the king to safety by castling.") }
            }
            if queens && !ending {
                if p.fullmove >= 9, (3...4).contains(file(foe)), rank(foe, blk) >= 6 { say(82, "\(they)'s king is still in the centre: open lines before it gets away.") }
                else if file(king) <= 2 && file(foe) >= 5 || file(king) >= 5 && file(foe) <= 2 { say(80, "The kings stand on opposite wings: push the pawns on the \(side(foe)) at \(they)'s king, and do it fast.") }
                else if rank(foe, blk) >= 6 {
                    let cover = theirs.filter { abs(file($0) - file(foe)) <= 1 && (4...6).contains(rank($0, blk)) }.count
                    if cover <= 1 && c[me][2] > 0 { say(76, "\(they)'s king has little cover on the \(side(foe)): bring the queen and other pieces over there.") }
                }
            }
            if ending && c[0][2] + c[1][2] == 0 && rank(king, blk) <= 1 { say(86, "Bring the king from \(squareName(king)) towards the centre; in the endgame it is a strong piece.") }

            // Passed pawns
            for s in mine where free(s, -1...1) && !mine.contains(where: { file($0) == file(s) && rank($0, blk) > rank(s, blk) }) && rank(s, blk) >= (ending ? 2 : 3) {
                let front = at(file(s), rank(s, blk) + 1, blk)
                say(58 + rank(s, blk) * 5 + (ending ? 8 : 0), b[front] == 0 ? "Advance the passed pawn on \(squareName(s))." : "Clear the way for the passed pawn on \(squareName(s)): \(squareName(front)) is blocked.")
                if all(blk, 5).contains(where: { file($0) != file(s) }) && ending && c[me][5] > 0 { say(56, "Put a rook behind the passed pawn, on the \(letters[file(s)])-file.") }
            }
            for s in theirs where rank(s, !blk) >= 3 && !mine.contains(where: { abs(file($0) - file(s)) <= 1 && rank($0, !blk) > rank(s, !blk) }) && !theirs.contains(where: { file($0) == file(s) && rank($0, !blk) > rank(s, !blk) }) {
                let front = at(file(s), rank(s, !blk) + 1, !blk)
                say(54 + rank(s, !blk) * 5, "Hold up the passed pawn on \(squareName(s))" + (b[front] == 0 ? ", best with a piece on \(squareName(front))." : "; it is blocked on \(squareName(front)) for now."))
            }

            // A locked centre: play where the pawns point
            func has(_ x: Bool, _ f: Int, _ r: Int) -> Bool { at(at(f, r, blk), x, 6) }
            func ready(_ f: Int, _ r: Int) -> Bool { mine.contains { file($0) == f && rank($0, blk) < r } && !has(!blk, f, r) }
            func to(_ f: Int, _ r: Int) -> String { squareName(at(f, r, blk)) }
            if has(blk, 3, 3) && has(blk, 4, 4) && has(!blk, 3, 4) && has(!blk, 4, 5) { say(74, "The centre is locked and the pawns point to the kingside: attack there" + (ready(5, 4) ? ", with \(to(5, 4)) as the break." : ".")) }
            if has(blk, 4, 3) && has(blk, 3, 4) && has(!blk, 4, 4) && has(!blk, 3, 5) { say(74, "The centre is locked and the pawns point to the queenside: gain space there" + (ready(2, 4) ? ", with \(to(2, 4)) as the break." : ".")) }
            for (d, e, breaks) in [(3, 4, [(2, 3), (5, 2)]), (4, 3, [(5, 3), (2, 2)])] where has(blk, d, 3) && has(blk, e, 2) && has(!blk, d, 4) && has(!blk, e, 3) {
                let l = breaks.filter { ready($0.0, $0.1) }.map { to($0.0, $0.1) }
                if !l.isEmpty { say(73, "Attack \(they)'s pawn chain with \(l.joined(separator: " or ")).") }
            }

            // Files and weak pawns
            let rooks = all(blk, 5)
            if !rooks.isEmpty && p.fullmove > 8 {
                for f in 0..<8 where !mine.contains(where: { file($0) == f }) && !theirs.contains(where: { file($0) == f }) {
                    if let r = rooks.first(where: { file($0) == f }) { if rank(r, blk) < 5 { say(52, "Use the open \(letters[f])-file: the rook on \(squareName(r)) can aim for \(squareName(at(f, 6, blk))).") } }
                    else { say(66, "Take the open \(letters[f])-file with a rook.") }
                }
            }
            for s in theirs {
                let near = theirs.filter { abs(file($0) - file(s)) == 1 }, open = !mine.contains { file($0) == file(s) }, stop = at(file(s), rank(s, blk) - 1, blk)
                if near.isEmpty && rank(s, blk) <= 6 && (open || (2...5).contains(file(s))) && !ending || near.isEmpty && ending && open {
                    say(open ? 64 : 50, "Aim at the isolated pawn on \(squareName(s)): no other pawn can protect it" + (open && !rooks.isEmpty ? ", and the \(letters[file(s)])-file is open to the rooks." : "."))
                } else if open, !near.isEmpty, near.allSatisfy({ rank($0, blk) < rank(s, blk) }), mine.contains(where: { abs(file($0) - file(s)) == 1 && rank($0, blk) == rank(stop, blk) - 1 }) {
                    say(62, "Press the backward pawn on \(squareName(s)); it cannot safely move to \(squareName(stop)).")
                }
            }
            if !ending, let s = mine.first(where: { s in file(s) == 3 && !mine.contains { abs(file($0) - 3) == 1 } }) { say(48, "Keep the pieces active: the isolated pawn on \(squareName(s)) gets weaker with every exchange.") }
            let wing = { (l: [Int], r: ClosedRange<Int>) in l.filter { r.contains(file($0)) }.count }
            if !rooks.isEmpty, !ending, wing(mine, 0...2) == 2, !mine.contains(where: { file($0) == 2 }), wing(theirs, 0...2) == 3, theirs.contains(where: { file($0) == 2 }) {
                say(63, "Minority attack: push the b-pawn at \(they)'s queenside to leave a weak pawn there.")
            }
            for (r, n) in [(0...2, "queenside"), (5...7, "kingside")] where wing(mine, r) > wing(theirs, r) && wing(theirs, r) > 0 && (ending || p.fullmove > 20) {
                say(ending ? 64 : 40, "Use the \(n) majority, \(wing(mine, r)) pawns against \(wing(theirs, r)), to make a passed pawn.")
            }

            // Pieces
            let posts = (1...6).flatMap { f in (3...5).map { at(f, $0, blk) } }.filter { s in
                b[s] == 0 && mine.contains { abs(file($0) - file(s)) == 1 && rank($0, blk) == rank(s, blk) - 1 } && !theirs.contains { abs(file($0) - file(s)) == 1 && rank($0, blk) > rank(s, blk) }
            }
            if c[me][3] > 0, let s = posts.max(by: { rank($0, blk) * 2 - abs(file($0) * 2 - 7) < rank($1, blk) * 2 - abs(file($1) * 2 - 7) }) {
                say(65, "Head for \(squareName(s)) with a knight: no pawn can drive it away from there.")
            }
            let bishops = all(blk, 4)
            if bishops.count == 1, let s = bishops.first {
                let same = mine.filter { ($0 >> 3 + $0 & 7) & 1 == (s >> 3 + s & 7) & 1 }
                if same.count >= 5 || same.count >= 4 && mine.count <= 6 { say(55, "The bishop on \(squareName(s)) is shut in by its own pawns: trade it, or move the pawns to the other colour.") }
            }
            if c[me][4] >= 2 && c[1 - me][4] < 2 { say(47, "Open the position: the two bishops like long diagonals.") }
            if c[1 - me][4] >= 2 && c[me][4] < 2 { say(43, "Keep the position closed, or exchange one of \(they)'s two bishops.") }
            let q = p.black == blk ? p : p.after(.null)
            if !p.inCheck, p.fullmove > 10 || ending {
                let slow = (all(blk, 3) + bishops).map { ($0, q.legalMoves(from: $0).count) }.filter { $0.1 <= 2 }.min { $0.1 < $1.1 }
                if let (s, n) = slow { say(57, "Find a better square for the \(b[s] & 7 == 3 ? "knight" : "bishop") on \(squareName(s)): it has \(n == 0 ? "no moves" : n == 1 ? "only one move" : "only two moves").") }
            }
            let best = out.sorted { $0.0 > $1.0 }.prefix(limit).map(\.1)
            if blk { black = best } else { white = best }
        }
        // The position as a whole
        let d = total[0] - total[1]
        general.append(d == 0 ? "Material is even." : "\(d > 0 ? "White" : "Black") is ahead by \(abs(d) == 1 ? "a pawn" : "\(abs(d)) points of material").")
        if p.oppositeBishops && c.allSatisfy({ $0[4] == 1 }) { general.append(ending ? "Opposite-coloured bishops make a draw more likely." : "Opposite-coloured bishops favour the side that attacks.") }
        if let e = p.endgame { general.append(e + ".") }
    }
}
