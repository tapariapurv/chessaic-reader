import Foundation

/// Squares are file-major like ChessBase: a1=0, a2=1, … h8=63.
@inline(__always) public func sq(_ file: Int, _ rank: Int) -> Int { file * 8 + rank }
public func squareName(_ s: Int) -> String { "\(Character(UnicodeScalar(UInt8(97 + s / 8))))\(s % 8 + 1)" }
public func parseSquare<S: StringProtocol>(_ s: S) -> Int? {
    let u = Array(s.utf8)
    guard u.count == 2, (97...104).contains(u[0]), (49...56).contains(u[1]) else { return nil }
    return sq(Int(u[0]) - 97, Int(u[1]) - 49)
}

/// Piece kinds use ChessBase numbers; black adds 8. 0 is an empty square.
public enum Kind { public static let king = 1, queen = 2, knight = 3, bishop = 4, rook = 5, pawn = 6 }
public let kindLetters: [Character] = [" ", "K", "Q", "N", "B", "R", "P"]
public let kindFigurines: [String] = [" ", "♔", "♕", "♘", "♗", "♖", ""]

public struct Move: Hashable, Sendable {
    public var from: UInt8, to: UInt8, promo: UInt8 = 0
    public var castle = false   // `to` is the king's target square (c or g file)
    public init(_ f: Int, _ t: Int, promo: Int = 0, castle: Bool = false) {
        from = UInt8(f); to = UInt8(t); self.promo = UInt8(promo); self.castle = castle
    }
    public static let null = Move(0, 0)
    public var isNull: Bool { from == to && !castle }
    public var uci: String {
        isNull ? "0000" : squareName(Int(from)) + squareName(Int(to)) + (promo == 0 ? "" : String(kindLetters[Int(promo)]).lowercased())
    }
}

private let knightD = [(2, 1), (1, 2), (-1, 2), (-2, 1), (-2, -1), (-1, -2), (1, -2), (2, -1)]
private let kingD = [(0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1)]

public struct Position: Hashable, Sendable {
    public var board = SIMD64<UInt8>(repeating: 0)
    public var black = false
    public var castling = 0            // 1 white O-O-O, 2 white O-O, 4 black O-O-O, 8 black O-O
    public var ep = -1                 // en passant file
    public var halfmove = 0
    public var fullmove = 1
    public var rooks: SIMD4<UInt8> = [0, 56, 7, 63]   // start squares of the castling rooks, by right

    public init() {}
    public static let start: Position = {
        var p = Position()
        for (f, k) in [5, 3, 4, 2, 1, 4, 3, 5].enumerated() {
            p.board[sq(f, 0)] = UInt8(k); p.board[sq(f, 1)] = 6; p.board[sq(f, 6)] = 14; p.board[sq(f, 7)] = UInt8(k + 8)
        }
        p.castling = 15
        return p
    }()

    @inline(__always) public func at(_ s: Int) -> Int { Int(board[s]) }
    @inline(__always) func own(_ s: Int, _ blk: Bool) -> Bool { let p = board[s]; return p != 0 && (p > 8) == blk }
    public func kingSquare(_ blk: Bool) -> Int? { let k: UInt8 = blk ? 9 : 1; return (0..<64).first { board[$0] == k } }

    public func attacked(_ s: Int, by blk: Bool) -> Bool {
        let f = s / 8, r = s % 8, c: UInt8 = blk ? 8 : 0
        for (df, dr) in knightD where (0..<8).contains(f + df) && (0..<8).contains(r + dr) && board[sq(f + df, r + dr)] == 3 + c { return true }
        let pr = blk ? r + 1 : r - 1
        if (0..<8).contains(pr) {
            if f > 0 && board[sq(f - 1, pr)] == 6 + c { return true }
            if f < 7 && board[sq(f + 1, pr)] == 6 + c { return true }
        }
        for (df, dr) in kingD {
            var x = f + df, y = r + dr, n = 1
            while (0..<8).contains(x) && (0..<8).contains(y) {
                let p = board[sq(x, y)]
                if p != 0 {
                    if p == 2 + c || (n == 1 && p == 1 + c) || p == (df == 0 || dr == 0 ? 5 : 4) + c { return true }
                    break
                }
                x += df; y += dr; n += 1
            }
        }
        return false
    }
    public var inCheck: Bool { kingSquare(black).map { attacked($0, by: !black) } ?? false }

    /// Plays a move without checking it.
    public mutating func apply(_ m: Move) {
        defer { if black { fullmove += 1 }; black.toggle() }
        halfmove += 1
        let oldEp = ep; ep = -1
        if m.isNull { return }
        let f = Int(m.from), t = Int(m.to), p = board[f], c: UInt8 = black ? 8 : 0
        if m.castle {
            let kingside = t / 8 == 6, i = (black ? 2 : 0) + (kingside ? 1 : 0), r = Int(rooks[i])
            board[f] = 0; board[r] = 0
            board[t] = 1 + c; board[sq(kingside ? 5 : 3, t % 8)] = 5 + c
            castling &= black ? 3 : 12
            return
        }
        if board[t] != 0 || p & 7 == 6 { halfmove = 0 }
        if p & 7 == 6 {
            if f / 8 != t / 8 && board[t] == 0 && oldEp == t / 8 { board[sq(t / 8, f % 8)] = 0 }
            if abs(f - t) == 2 {
                let F = t / 8, r = t % 8, e = 6 + (black ? UInt8(0) : 8)
                if (F > 0 && board[sq(F - 1, r)] == e) || (F < 7 && board[sq(F + 1, r)] == e) { ep = F }
            }
        }
        board[f] = 0
        board[t] = m.promo != 0 ? m.promo + c : p
        if p & 7 == 1 { castling &= black ? 3 : 12 }
        for i in 0..<4 where Int(rooks[i]) == f || Int(rooks[i]) == t { castling &= ~(1 << i) }
    }
    public func after(_ m: Move) -> Position { var p = self; p.apply(m); return p }

    /// Legal moves, optionally only those starting on one square.
    public func legalMoves(from only: Int? = nil) -> [Move] {
        var out: [Move] = []
        func add(_ m: Move) {
            let q = after(m)
            if let k = q.kingSquare(black), q.attacked(k, by: !black) { return }
            out.append(m)
        }
        for s in 0..<64 where own(s, black) && (only == nil || only == s) {
            let f = s / 8, r = s % 8, k = at(s) & 7
            switch k {
            case 6:
                let d = black ? -1 : 1, last = black ? 0 : 7
                func pawn(_ t: Int) {
                    if t % 8 == last { for pr in [2, 5, 4, 3] { add(Move(s, t, promo: pr)) } } else { add(Move(s, t)) }
                }
                guard (0..<8).contains(r + d) else { continue }
                if board[s + d] == 0 {
                    pawn(s + d)
                    if r == (black ? 6 : 1) && board[s + 2 * d] == 0 { add(Move(s, s + 2 * d)) }
                }
                for x in [f - 1, f + 1] where (0..<8).contains(x) {
                    let t = sq(x, r + d)
                    if own(t, !black) || (board[t] == 0 && ep == x && r == (black ? 3 : 4)) { pawn(t) }
                }
            case 1, 3:
                for (a, b) in k == 1 ? kingD : knightD where (0..<8).contains(f + a) && (0..<8).contains(r + b) {
                    let t = sq(f + a, r + b)
                    if !own(t, black) { add(Move(s, t)) }
                }
                if k == 1 { for side in [6, 2] { if let m = castleMove(s, side) { out.append(m) } } }
            default:
                for (a, b) in kingD where k == 2 || (k == 5) == (a == 0 || b == 0) {
                    var x = f + a, y = r + b
                    while (0..<8).contains(x) && (0..<8).contains(y) {
                        let t = sq(x, y)
                        if own(t, black) { break }
                        add(Move(s, t))
                        if board[t] != 0 { break }
                        x += a; y += b
                    }
                }
            }
        }
        return out
    }
    private func castleMove(_ k: Int, _ file: Int) -> Move? {
        let i = (black ? 2 : 0) + (file == 6 ? 1 : 0), rank = black ? 7 : 0
        guard castling & (1 << i) != 0, k % 8 == rank else { return nil }
        let r = Int(rooks[i]), t = sq(file, rank), rt = sq(file == 6 ? 5 : 3, rank)
        guard board[r] == (black ? 13 : 5) else { return nil }
        let lo = min(k, r, t, rt), hi = max(k, r, t, rt)
        for s in stride(from: lo, through: hi, by: 8) where s != k && s != r && board[s] != 0 { return nil }
        var q = self; q.board[k] = 0
        for s in stride(from: min(k, t), through: max(k, t), by: 8) where q.attacked(s, by: !black) { return nil }
        return Move(k, t, castle: true)
    }

    // MARK: SAN

    public func san(_ m: Move, figurines: Bool = false) -> String {
        if m.isNull { return "--" }
        let q = after(m)
        var suffix = ""
        if q.inCheck { suffix = q.legalMoves().isEmpty ? "#" : "+" }
        if m.castle { return (m.to / 8 == 6 ? "O-O" : "O-O-O") + suffix }
        let f = Int(m.from), t = Int(m.to), k = at(f) & 7
        let capture = board[t] != 0 || (k == 6 && f / 8 != t / 8)
        func letter(_ k: Int) -> String { figurines ? kindFigurines[k] : String(kindLetters[k]) }
        var s = ""
        if k == 6 {
            if capture { s = String(squareName(f).prefix(1)) }
        } else {
            s = letter(k)
            var others: [Int] = []
            for o in 0..<64 where o != f && board[o] == board[f] && reaches(o, t) {
                let n = after(Move(o, t))
                if let ks = n.kingSquare(black), n.attacked(ks, by: !black) { continue }
                others.append(o)
            }
            if !others.isEmpty {
                let n = squareName(f)
                if !others.contains(where: { $0 / 8 == f / 8 }) { s += n.prefix(1) }
                else if !others.contains(where: { $0 % 8 == f % 8 }) { s += n.suffix(1) }
                else { s += n }
            }
        }
        if capture { s += "x" }
        s += squareName(t)
        if m.promo != 0 { s += "=" + letter(Int(m.promo)) }
        return s + suffix
    }
    /// Pseudo-legal reach of a piece (not pawns, not castling).
    private func reaches(_ s: Int, _ t: Int) -> Bool {
        let k = at(s) & 7, df = t / 8 - s / 8, dr = t % 8 - s % 8
        if k == 3 { return abs(df * dr) == 2 }
        if k == 1 { return max(abs(df), abs(dr)) == 1 }
        let straight = df == 0 || dr == 0, diag = abs(df) == abs(dr)
        guard (k == 2 && (straight || diag)) || (k == 5 && straight) || (k == 4 && diag) else { return false }
        let step = df.signum() * 8 + dr.signum()
        var x = s + step
        while x != t { if board[x] != 0 { return false }; x += step }
        return true
    }

    public func parseSAN(_ text: String) -> Move? {
        var s = text.filter { !"+#!?x:=".contains($0) }
        if s == "--" || s == "Z0" || s == "0000" { return .null }
        if s.hasPrefix("O-O") || s.hasPrefix("0-0") {
            guard let k = kingSquare(black) else { return nil }
            return castleMove(k, s.count > 3 ? 2 : 6)
        }
        var kind = 6, promo = 0
        if let c = s.first, let i = kindLetters.firstIndex(of: c), i > 0 { kind = i; s.removeFirst() }
        if let c = s.last, let i = kindLetters.firstIndex(of: c), i > 0 { promo = i; s.removeLast() }
        guard s.count >= 2, let to = parseSquare(s.suffix(2)) else { return nil }
        let hint = s.dropLast(2)
        let want = UInt8(kind + (black ? 8 : 0))
        for f in 0..<64 where board[f] == want {
            if !hint.allSatisfy({ squareName(f).contains($0) }) { continue }
            if kind != 6 {
                guard reaches(f, to), !own(to, black) else { continue }
                let q = after(Move(f, to))
                if let k = q.kingSquare(black), q.attacked(k, by: !black) { continue }
                return Move(f, to)
            }
            if abs(f / 8 - to / 8) > 1 || (hint.isEmpty && f / 8 != to / 8) { continue }
            if let m = legalMoves(from: f).first(where: { $0.to == to && ($0.promo == 0 || Int($0.promo) == (promo == 0 ? 2 : promo)) }) { return m }
        }
        return nil
    }
    /// Castling may name the king's square or, as in Chess960, the rook's.
    public func parseUCI(_ s: String) -> Move? {
        guard s.count >= 4, let f = parseSquare(s.prefix(2)), let t = parseSquare(s.dropFirst(2).prefix(2)) else { return nil }
        let pr = s.count > 4 ? s.last! : " "
        return legalMoves(from: f).first { (Int($0.to) == t || $0.castle && Int(rooks[(black ? 2 : 0) + ($0.to / 8 == 6 ? 1 : 0)]) == t) && ($0.promo == 0 || kindLetters[Int($0.promo)].lowercased() == String(pr)) }
    }

    // MARK: FEN

    public var fen: String {
        var s = ""
        for r in (0..<8).reversed() {
            var e = 0
            for f in 0..<8 {
                let p = at(sq(f, r))
                if p == 0 { e += 1; continue }
                if e > 0 { s += "\(e)"; e = 0 }
                s += p > 8 ? kindLetters[p & 7].lowercased() : String(kindLetters[p])
            }
            if e > 0 { s += "\(e)" }
            if r > 0 { s += "/" }
        }
        let c = [(2, "K"), (1, "Q"), (8, "k"), (4, "q")].filter { castling & $0.0 != 0 }.map(\.1).joined()
        return "\(s) \(black ? "b" : "w") \(c.isEmpty ? "-" : c) \(ep < 0 ? "-" : squareName(sq(ep, black ? 2 : 5))) \(halfmove) \(fullmove)"
    }
    public init?(fen: String) {
        let p = fen.split(separator: " ")
        guard let b = p.first else { return nil }
        let rows = b.split(separator: "/")
        guard rows.count == 8 else { return nil }
        for (i, row) in rows.enumerated() {
            var f = 0
            for c in row {
                if let n = c.wholeNumberValue { f += n; continue }
                guard f < 8, let k = kindLetters.firstIndex(of: Character(c.uppercased())), k > 0 else { return nil }
                board[sq(f, 7 - i)] = UInt8(k + (c.isLowercase ? 8 : 0)); f += 1
            }
            if f != 8 { return nil }
        }
        black = p.count > 1 && p[1] == "b"
        if p.count > 2 {
            for (i, rank) in [0, 0, 7, 7].enumerated() {
                let king = "QKqk".map { $0 }[i]
                guard p[2].contains(king) else { continue }
                // X-FEN: the outermost rook on that side.
                let files = i % 2 == 1 ? Array((0..<8).reversed()) : Array(0..<8)
                if let f = files.first(where: { board[sq($0, rank)] == (rank == 0 ? 5 : 13) }) { rooks[i] = UInt8(sq(f, rank)); castling |= 1 << i }
            }
        }
        // Shredder-FEN names the files of the castling rooks instead: HAha.
        if p.count > 2 { for c in p[2] {
            guard let v = c.asciiValue, let f = Int(exactly: Int(v & 0xDF) - 65), (0..<8).contains(f), v & 0x40 != 0 else { continue }
            let low = c.isLowercase, rank = low ? 7 : 0
            guard board[sq(f, rank)] == (low ? 13 : 5), let k = kingSquare(low) else { continue }
            let i = (low ? 2 : 0) + (f > k / 8 ? 1 : 0); rooks[i] = UInt8(sq(f, rank)); castling |= 1 << i
        } }
        if p.count > 3, let e = parseSquare(p[3]) { ep = e / 8 }
        halfmove = p.count > 4 ? Int(p[4]) ?? 0 : 0
        fullmove = p.count > 5 ? max(1, Int(p[5]) ?? 1) : 1
    }
    /// Identity for searches: placement, side, castling and en passant.
    public var key: Int { var h = Hasher(); h.combine(board); h.combine(black); h.combine(castling); h.combine(ep); return h.finalize() }
}

public func perft(_ p: Position, _ d: Int) -> Int {
    let ms = p.legalMoves()
    return d <= 1 ? ms.count : ms.reduce(0) { $0 + perft(p.after($1), d - 1) }
}
