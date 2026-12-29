import Foundation

/// Decodes a classic .cbg record. Port of the layout documented by cbvault (MIT).
public func decodeMoves(_ b: Bytes) throws -> Game {
    let flags = b.u8(0), mode = flags & 0x3f, size = b.be24(1)
    guard flags & 0x80 == 0 else { throw CBError("This record holds a text, not a game.") }
    var g = Game(), p = 4
    if flags & 0x40 != 0 { g.start = decodeStart(b.slice(p, 28)); p += 28 }
    var is960 = false
    var table = mode
    if mode == 10 || mode == 11 {
        is960 = true; table = 10
        g.start.rooks = SIMD4(UInt8(b.u8(p + 3) & 63), UInt8(b.u8(p + 2) & 63), UInt8(b.u8(p + 5) & 63), UInt8(b.u8(p + 4) & 63))
        p += 8
    }
    guard [0, 4, 5, 10].contains(table) else { throw CBError("Unsupported move encoding \(mode).") }
    var d = MoveDecoder(g: g, b: b.slice(p, max(0, size - p)), mode: table, is960: is960)
    try d.run()
    return d.g
}

public func decodeStart(_ b: Bytes) -> Position {
    var p = Position()
    p.black = b.u8(1) & 0x10 != 0
    let e = b.u8(1) & 15
    p.ep = (1...8).contains(e) ? e - 1 : -1
    p.castling = b.u8(2) & 15
    p.fullmove = max(1, b.u8(3))
    var bit = 32
    func take() -> Int { defer { bit += 1 }; return b.u8(bit / 8) >> (7 - bit % 8) & 1 }
    for s in 0..<64 where take() == 1 {
        let c = take(), k = take() << 2 | take() << 1 | take()
        if (1...6).contains(k) { p.board[s] = UInt8(k + c * 8) }
    }
    return p
}

private let dirs = [(0, 1), (1, 0), (1, 1), (1, -1)]
private let kings = [(0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1)]
private let knights = [(2, 1), (1, 2), (-1, 2), (-2, 1), (-2, -1), (-1, -2), (1, -2), (2, -1)]

private struct State {
    var pos: Position
    var lists: [[Int]]      // [colour * 6 + kind - 1] -> squares; pawns use -1 for "gone"
}

private struct MoveDecoder {
    var g: Game
    let b: Bytes, mode: Int, is960: Bool
    var st: State
    var node = 0, n = 0, i = 0
    var stack: [(State, Int)] = []
    let table: [UInt8]

    init(g: Game, b: Bytes, mode: Int, is960: Bool) {
        self.g = g; self.b = b; self.mode = mode; self.is960 = is960
        table = [0: MoveTables.mode0, 4: MoveTables.mode4, 5: MoveTables.mode5, 10: MoveTables.mode10][mode]!
        var l = [[Int]](repeating: [], count: 12)
        for s in 0..<64 { let p = g.start.at(s); if p != 0 { l[(p > 8 ? 6 : 0) + (p & 7) - 1].append(s) } }
        for c in [0, 6] { for k in 1...4 where l[c + k].count > 3 { l[c + k].removeSubrange(3...) } }
        st = State(pos: g.start, lists: l)
    }

    mutating func byte() -> Int {
        let c = UInt8(b.u8(i)); i += 1
        return Int(mode == 0 ? table[Int(c &- UInt8(truncatingIfNeeded: n))] : table[Int(c)] &- UInt8(truncatingIfNeeded: n))
    }

    mutating func run() throws {
        var branch = false
        func push(_ d: inout MoveDecoder) throws {
            guard d.stack.count < 1024 else { throw CBError("Variations are nested too deeply.") }
            d.stack.append((d.st, d.node))
        }
        while i < b.count {
            if mode == 5 {
                let w = byte() << 8 | byte()
                if w & 0x8000 != 0 { try push(&self) }
                if w != 0x4000 || n > 0 { try play(twoByte(w & 0x3fff)) }
                if w & 0x4000 != 0 { guard let s = stack.popLast() else { return }; (st, node) = s }
                continue
            }
            let v = byte()
            switch v {
            case 236: continue
            case 254: branch = true; continue
            case 255:
                guard let s = stack.popLast() else { return }
                (st, node) = s; continue
            case 237...253: throw CBError("Damaged move data at move \(n).")
            default: break
            }
            let m = v == 235 ? twoByte(byte() << 8 | byte()) : try compact(v)
            if branch { try push(&self); branch = false }
            try play(m)
        }
    }

    func twoByte(_ v: Int) -> Move {
        if v & 0xfff == 0 { return .null }
        let f = v & 63, t = v >> 6 & 63, k = st.pos.at(f) & 7, r = st.pos.black ? 7 : 0
        if k == 1 {
            if is960 {
                if f == t, t % 8 == r, t / 8 == 6 || t / 8 == 2 { return Move(f, t, castle: true) }
            } else if f == sq(4, r), t == sq(6, r) || t == sq(2, r) { return Move(f, t, castle: true) }
        }
        return Move(f, t, promo: k == 6 && (t % 8 == 0 || t % 8 == 7) ? [2, 5, 4, 3][v >> 12 & 3] : 0)
    }

    func compact(_ v: Int) throws -> Move {
        let c = st.pos.black ? 6 : 0
        func piece(_ kind: Int, _ idx: Int) throws -> Int {
            let l = st.lists[c + kind - 1]
            guard idx < l.count, l[idx] >= 0 else { throw CBError("Damaged move data at move \(n).") }
            return l[idx]
        }
        func shift(_ s: Int, _ d: (Int, Int), _ k: Int = 1) -> Int { sq((s / 8 + d.0 * k) & 7, (s % 8 + d.1 * k) & 7) }
        func line(_ kind: Int, _ idx: Int, _ k: Int) throws -> Move {
            let s = try piece(kind, idx)
            return Move(s, shift(s, dirs[k / 7 + (kind == 4 ? 2 : 0)], k % 7 + 1))
        }
        func jump(_ idx: Int, _ k: Int) throws -> Move { let s = try piece(3, idx); return Move(s, shift(s, knights[k])) }
        switch v {
        case 0: return .null
        case 1...8: let s = try piece(1, 0); return Move(s, shift(s, kings[v - 1]))
        case 9, 10:
            let s = try piece(1, 0)
            return Move(s, sq(v == 9 ? 6 : 2, st.pos.black ? 7 : 0), castle: true)
        case 11...38: return try line(2, 0, v - 11)
        case 39...52: return try line(5, 0, v - 39)
        case 53...66: return try line(5, 1, v - 53)
        case 67...80: return try line(4, 0, v - 67)
        case 81...94: return try line(4, 1, v - 81)
        case 95...102: return try jump(0, v - 95)
        case 103...110: return try jump(1, v - 103)
        case 111...142:
            let s = try piece(6, (v - 111) / 4), f = st.pos.black ? -1 : 1
            let d = [(0, f), (0, 2 * f), (f, f), (-f, f)][(v - 111) % 4]
            return Move(s, shift(s, d))
        case 143...170: return try line(2, 1, v - 143)
        case 171...198: return try line(2, 2, v - 171)
        case 199...212: return try line(5, 2, v - 199)
        case 213...226: return try line(4, 2, v - 213)
        case 227...234: return try jump(2, v - 227)
        default: throw CBError("Damaged move data at move \(n).")
        }
    }

    mutating func play(_ m: Move) throws {
        node = g.add(m, to: node); n += 1
        defer { st.pos.apply(m) }
        if m.isNull { return }
        let f = Int(m.from), t = Int(m.to), p = st.pos.at(f)
        guard p != 0 else { throw CBError("Damaged move data at move \(n).") }
        let c = p > 8 ? 6 : 0, k = p & 7
        func replace(_ i: Int, _ a: Int, _ b: Int) { if let x = st.lists[i].firstIndex(of: a) { st.lists[i][x] = b } }
        if m.castle {
            let r = Int(st.pos.rooks[(c == 6 ? 2 : 0) + (t / 8 == 6 ? 1 : 0)])
            replace(c, f, t); replace(c + 4, r, sq(t / 8 == 6 ? 5 : 3, t % 8))
            return
        }
        var cap = t
        if k == 6 && f / 8 != t / 8 && st.pos.board[t] == 0 { cap = sq(t / 8, f % 8) }
        let q = st.pos.at(cap)
        if q != 0, (q > 8) != (p > 8) {
            let i = (q > 8 ? 6 : 0) + (q & 7) - 1
            if q & 7 == 6 { replace(i, cap, -1) } else { st.lists[i].removeAll { $0 == cap } }
        }
        if m.promo != 0 {
            replace(c + 5, f, -1)
            let i = c + Int(m.promo) - 1
            if st.lists[i].count < 3 { st.lists[i].append(t) }
        } else { replace(c + k - 1, f, t) }
    }
}
