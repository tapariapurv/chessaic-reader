import Foundation

/// Writes the board messages of a recording next to its video, in ChessBase's own format.
public struct SyncLog: Sendable {
    private var out = "", numbers: [Int: Int] = [:]
    public private(set) var count = 0
    public init() {}
    /// The board at a moment: with a game when it was opened or changed, without one when only the move shown is another.
    public mutating func add(ms: Int, game: Game?, node: Int) {
        var b: [UInt8]
        if let game { numbers = Self.order(game); b = Self.snapshot(game, numbers[node] ?? 0) } else { b = le(3) + le(numbers[node] ?? 0) }
        var s = "", acc = 0, n = 0
        for x in b { acc = (acc << 8 | Int(x)) & 0xffff; n += 8; while n >= 6 { n -= 6; s.unicodeScalars.append(Unicode.Scalar(UInt8(63 + acc >> n & 63))) } }
        if n > 0 { s.unicodeScalars.append(Unicode.Scalar(UInt8(63 + acc << (6 - n) & 63))) }
        let t = max(0, ms) / 100
        out += "\(t / 36000):" + String(format: "%02d:%02d.%d", t / 600 % 60, t / 10 % 60, t % 10) + "\r\nGA:" + s + "\r\n"; count += 1
        b = []
    }
    public func write(beside video: URL) throws { try Data(out.utf8).write(to: video.deletingPathExtension().appendingPathExtension("txt")) }
    var text: String { out }

    /// Nodes in ChessBase stored order: the main line first, then the latest branch first.
    private static func order(_ g: Game) -> [Int: Int] {
        var map = [0: 0], stack = g.nodes[0].children.first.map { [$0] } ?? []
        while var x = stack.popLast() {
            while true {
                map[x] = map.count
                let l = g.nodes[g.nodes[x].parent].children
                if l.first == x { stack += l.dropFirst().reversed() }
                guard let y = g.nodes[x].children.first else { break }; x = y
            }
        }
        return map
    }

    private static func snapshot(_ g: Game, _ node: Int) -> [UInt8] {
        let h = g.header, standard = g.start.board == Position.start.board && !g.start.black
        func str(_ s: String) -> [UInt8] { let b = bytes(s).prefix(250); return [UInt8(b.count + 1)] + b + [0] }
        func name(_ s: String) -> [UInt8] { let p = s.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }; return str(p.first ?? "") + str(p.count > 1 ? p[1] : "") }
        var b = le(2) + le(0) + le(node) + le(0) + name(h.white) + name(h.black) + str(h.event) + str(h.site)
        b += le(h.date) + [3, 0, 0, 0, 0, 0, 0, 0] + str(h.source) + str("")
        // Layout of a real recording: dates, ratings, moves and round; the rest stays as ChessBase leaves it for a new game.
        var d = [UInt8](repeating: 0, count: 90)
        func put(_ at: Int, _ v: [UInt8]) { d.replaceSubrange(at..<at + v.count, with: v) }
        put(10, [1]); put(12, le2(h.whiteElo)); put(14, le2(h.blackElo)); put(17, [0x64]); put(20, le(h.date)); put(24, le2((g.path(to: g.end(from: 0)).count + 1) / 2)); put(26, [UInt8(clamping: h.round)])
        put(36, [0x30]); put(40, [1]); put(44, le(2012)); put(48, [1]); put(52, le(2012)); if standard { put(89, [1]) }
        b += d
        if !standard { b += (0..<64).map { UInt8(g.start.at($0)) } + [g.start.black ? 1 : 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0] }
        b += blobs(g.nodes[0].notes)
        func line(_ first: Int?) {
            var l: [Int] = [], x = first; while let y = x { l.append(y); x = g.nodes[y].children.first }
            b += le(l.count)
            for y in l {
                let m = g.nodes[y].move, all = g.nodes[g.nodes[y].parent].children, rest = all.first == y ? all.dropFirst().prefix(255) : []
                let promo = Int(m.promo)
                b += [UInt8(Int(m.from) & 63 | (promo >= 2 ? 64 : 0)), UInt8(Int(m.to) & 63 | (promo >= 2 ? (promo - 2) << 6 : 0))] + blobs(g.nodes[y].notes) + [UInt8(rest.count)]
                for v in rest { line(v) }
            }
        }
        line(g.nodes[0].children.first)
        return b + le(0)
    }

    private static func blobs(_ l: [Annotation]) -> [UInt8] {
        let items = l.compactMap { a -> [UInt8]? in
            let kind: UInt8, d: [UInt8]
            switch a {
            case .text(let s, let lang, let before): kind = before ? 0x82 : 0x02; d = [0, UInt8(languages.first { $0.value == lang }?.key ?? 42)] + bytes(s).prefix(30000)
            case .symbols(let s): kind = 0x03; d = s.map { UInt8(clamping: $0) }
            case .squares(let s): kind = 0x04; d = s.flatMap { [UInt8($0.0), UInt8($0.1 + 1)] }
            case .arrows(let s): kind = 0x05; d = s.flatMap { [UInt8($0.0), UInt8($0.1 + 1), UInt8($0.2 + 1)] }
            default: return nil   // clocks, links and the like have no place in a lesson
            }
            let n = d.count + 6
            return le2(n) + [0, 0, 0, kind, UInt8(n >> 8), UInt8(n & 255)] + d
        }
        return le2(items.count) + items.joined()
    }
    /// Windows text where it fits, UTF-8 for everything else.
    private static func bytes(_ s: String) -> [UInt8] { [UInt8](s.data(using: .windowsCP1252) ?? Data(s.utf8)).filter { $0 != 0 } }
}
private func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
private func le2(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
