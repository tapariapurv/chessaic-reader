import CFathom
import Foundation

/// Endgame tables on this computer (Syzygy files).
public enum Tablebase {
    private static let lock = NSLock()
    /// The most pieces the tables cover, kings included; 0 without tables.
    nonisolated(unsafe) public private(set) static var pieces = 0
    nonisolated(unsafe) public private(set) static var folder: String?
    @discardableResult public static func open(_ path: String?) -> Int {
        lock.lock(); defer { lock.unlock() }
        pieces = Int(ria_tb_open(path ?? "")); folder = pieces > 0 ? path : nil
        return pieces
    }
    /// 1 for a win of the side to move, 0 for a draw, -1 for a loss. Wins the 50-move rule spoils are draws.
    public static func result(_ p: Position) -> Int? {
        guard let (b, ep) = boards(p) else { return nil }
        lock.lock(); defer { lock.unlock() }
        let r = ria_tb_wdl(b, ep, !p.black)
        return r < 0 ? nil : r == 4 ? 1 : r == 0 ? -1 : 0
    }
    public struct Entry: Identifiable, Sendable {
        public var id: Move { move }
        public let move: Move
        /// As in `result`, for the side that plays the move.
        public let result: Int
        /// Half moves to the next capture or pawn move with best play.
        public let distance: Int
    }
    /// All moves, the best first.
    public static func moves(_ p: Position) -> [Entry]? {
        guard let (b, ep) = boards(p) else { return nil }
        var out = [Int32](repeating: 0, count: 5 * 256)
        lock.lock(); let n = Int(ria_tb_root(b, UInt32(min(p.halfmove, 100)), ep, !p.black, &out, 256)); lock.unlock()
        guard n > 0 else { return nil }
        let legal = p.legalMoves()
        return (0..<n).compactMap { i -> Entry? in
            let x = out[(i * 5)..<(i * 5 + 5)].map { Int($0) }, promo = [0, Kind.queen, Kind.rook, Kind.bishop, Kind.knight][x[2]]
            guard let m = legal.first(where: { Int($0.from) == flip(x[0]) && Int($0.to) == flip(x[1]) && Int($0.promo) & 7 == promo }) else { return nil }
            return Entry(move: m, result: x[3] == 4 ? 1 : x[3] == 0 ? -1 : 0, distance: x[4])
        }.sorted { $0.result != $1.result ? $0.result > $1.result : $0.result < 0 ? $0.distance > $1.distance : $0.result > 0 && $0.distance < $1.distance }
    }
    private static func flip(_ s: Int) -> Int { (s & 7) << 3 | s >> 3 }
    private static func boards(_ p: Position) -> ([UInt64], UInt32)? {
        guard pieces > 0, p.castling == 0 else { return nil }
        var b = [UInt64](repeating: 0, count: 8), n = 0
        for s in 0..<64 where p.board[s] != 0 {
            let k = Int(p.board[s]) & 7, bit = UInt64(1) << flip(s)
            b[p.board[s] & 8 == 0 ? 0 : 1] |= bit; b[[0, 2, 3, 6, 5, 4, 7][k]] |= bit; n += 1
        }
        return n <= pieces ? (b, p.ep < 0 ? 0 : UInt32(flip(p.ep * 8 + (p.black ? 2 : 5)))) : nil
    }
}

/// One fast game of a Monte Carlo analysis. The engine weighs a few moves, chance picks among the good ones early on.
public struct Playout: Sendable {
    public let start: Position
    public private(set) var position: Position, moves: [Move] = []
    /// 1 when White won, 0 for a draw, -1 when Black won.
    public private(set) var result: Int?
    private var seen: [Position: Int] = [:], sure = 0, calm = 0
    public init(_ p: Position) { start = p; position = p; settle(nil) }
    /// `lines`: the engine's moves with their value in centipawns for the side to move, best first; `roll`: 0 up to 1.
    public mutating func play(_ lines: [(move: Move, cp: Int)], roll: Double) {
        guard result == nil, let best = lines.map(\.cp).max() else { return }
        var pick = lines.first { $0.cp == best }!
        if moves.count < 12 {
            let heat = max(8, 45 - 4 * Double(moves.count)), w = lines.map { best - $0.cp > 120 ? 0 : exp(Double($0.cp - best) / heat) }
            var left = roll * w.reduce(0, +)
            for (l, x) in zip(lines, w) where x > 0 { pick = l; left -= x; if left < 0 { break } }
        }
        let white = position.black ? -best : best
        position.apply(pick.move); moves.append(pick.move)
        settle(white)
    }
    private mutating func settle(_ cp: Int?) {
        if position.legalMoves().isEmpty { result = position.inCheck ? (position.black ? 1 : -1) : 0; return }
        if let t = Tablebase.result(position) { result = position.black ? -t : t; return }
        var key = position; key.halfmove = 0; key.fullmove = 0
        seen[key, default: 0] += 1
        let c = [position.counts(false), position.counts(true)], minor = c.map { $0[3] + $0[4] }
        if seen[key]! >= 3 || position.halfmove >= 100 || c.allSatisfy({ $0[2] + $0[5] + $0[6] == 0 }) && minor.max()! <= 1 { result = 0; return }
        guard let cp else { return }
        sure = abs(cp) >= 700 ? (sure * cp > 0 ? sure + cp.signum() : cp.signum()) : 0
        calm = abs(cp) <= 12 ? calm + 1 : 0
        if abs(sure) >= 4 { result = sure.signum() }
        else if moves.count >= 60 && calm >= 12 { result = 0 }
        else if moves.count >= 240 { result = abs(cp) >= 250 ? cp.signum() : 0 }
    }
}
