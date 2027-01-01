import Foundation

/// Board messages that run along with a ChessBase video ("GA:" payloads).
public struct SyncEvent: Sendable {
    public enum Action: Sendable { case load(Game, node: Int), goto(Int), play(Move), notes([Annotation]) }
    public var ms: Int, action: Action
}

public enum Sync {
    /// Events for a video: the .txt sidecar next to an MP4, or the script commands inside a WMV.
    public static func events(for video: URL) throws -> [SyncEvent] {
        let side = video.deletingPathExtension().appendingPathExtension("txt")
        if let s = try? String(contentsOf: side, encoding: .isoLatin1), s.contains("GA:") { return parse(sidecar: s) }
        if ["wmv", "wma", "asf"].contains(video.pathExtension.lowercased()) { return parse(asf: try Bytes(file: video)) }
        return []
    }

    static func parse(sidecar: String) -> [SyncEvent] {
        var t = 0, out: [SyncEvent] = []
        for line in sidecar.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("GA:") {
                if let a = decode(line.dropFirst(3).utf8) { out.append(SyncEvent(ms: t, action: a)) }
            } else {
                let p = line.split(separator: ":")
                if p.count == 3, let h = Int(p[0]), let m = Int(p[1]), let s = Double(p[2]) { t = (h * 60 + m) * 60000 + Int(s * 1000) }
            }
        }
        return out
    }

    /// ASF header: find the Script Command object. Times include the 5 s preroll.
    static func parse(asf b: Bytes) -> [SyncEvent] {
        let guid: [Int] = [0x30, 0x1a, 0xfb, 0x1e, 0x62, 0x0b, 0xd0, 0x11, 0xa3, 0x9b, 0x00, 0xa0, 0xc9, 0x03, 0x48, 0xf6]
        let end = min(b.count, b.le64(16))
        var p = 30, out: [SyncEvent] = []
        while p + 24 <= end {
            let size = b.le64(p + 16)
            guard size >= 24 else { break }
            if guid.indices.allSatisfy({ b.u8(p + $0) == guid[$0] }) {
                let n = b.le16(p + 40), types = b.le16(p + 42)
                var q = p + 44, ga = -1
                for t in 0..<types { let l = b.le16(q); if l >= 2, b.u8(q + 2) == 71, b.u8(q + 4) == 65 { ga = t }; q += 2 + l * 2 }
                for _ in 0..<n where q < p + size {
                    let ms = b.le32(q), type = b.le16(q + 4), l = b.le16(q + 6)
                    if type == ga {
                        let d = b.slice(q + 8, l * 2)
                        if let a = decode(stride(from: 0, to: d.count, by: 2).lazy.map { UInt8(d.u8($0)) }) { out.append(SyncEvent(ms: max(0, ms - 5000), action: a)) }
                    }
                    q += 8 + l * 2
                }
            }
            p += size
        }
        return out
    }

    static func decode<S: Sequence>(_ chars: S) -> SyncEvent.Action? where S.Element == UInt8 {
        var a: [UInt8] = [], acc = 0, n = 0
        for c in chars where c >= 63 && c < 127 {
            acc = (acc << 6 | Int(c - 63)) & 0xffff; n += 6
            if n >= 8 { n -= 8; a.append(UInt8(acc >> n & 0xff)) }
        }
        let b = Bytes(a)
        switch b.le32(0) {
        case 2: return snapshot(b)
        case 3: return .goto(b.le32(4))
        case 4: return .play(move(b, 8))
        case 6: var p = 8; return .notes(blobs(b, &p))
        default: return nil
        }
    }

    /// Bit 6 of the source square marks a promotion; the top bits of the target pick Q, N, B or R.
    private static func move(_ b: Bytes, _ p: Int) -> Move {
        Move(b.u8(p) & 63, b.u8(p + 1) & 63, promo: b.u8(p) & 64 != 0 ? 2 + b.u8(p + 1) >> 6 : 0)
    }

    private static func blobs(_ b: Bytes, _ p: inout Int) -> [Annotation] {
        var out: [Annotation] = []
        let n = b.le16(p); p += 2
        for _ in 0..<n where p < b.count {
            let l = b.le16(p); p += 2
            if l >= 6 { out.append(parseItem(b.u8(p + 3), b.slice(p + 6, min(l, b.be16(p + 4)) - 6))) }
            p += l
        }
        return out
    }

    private static func snapshot(_ b: Bytes) -> SyncEvent.Action? {
        var p = 16, g = Game()
        func str() -> String { let l = b.u8(p); defer { p += 1 + l }; return b.text(p + 1, l) }
        let s = (0..<6).map { _ in str() }
        g.header.white = [s[0], s[1]].filter { !$0.isEmpty }.joined(separator: ", ")
        g.header.black = [s[2], s[3]].filter { !$0.isEmpty }.joined(separator: ", ")
        g.header.event = s[4]; g.header.site = s[5]
        p += 12; g.header.source = str(); _ = str()
        let standard = b.u8(p + 89) == 1
        p += 90
        if !standard {
            var q = Position()
            for i in 0..<64 { let x = b.u8(p + i); if (1...6).contains(x & 7), x < 16 { q.board[i] = UInt8(x) } }
            for (i, (k, r, c)) in [(32, 0, 0), (32, 56, 0), (39, 7, 8), (39, 63, 8)].enumerated() where q.at(k) == 1 + c && q.at(r) == 5 + c { q.castling |= 1 << i }
            q.black = b.u8(p + 64) == 1
            g.start = q
            p += 75
        }
        g.nodes[0].notes = blobs(b, &p)
        if !standard, b.le32(p) > 0 { g.start.black = g.start.at(b.u8(p + 4) & 63) > 8 }
        var ok = true
        // Variations are alternatives to the move they follow; nodes are renumbered in stored order.
        func line(_ parent: Int, _ depth: Int) {
            let plies = b.le32(p); p += 4
            var at = parent
            var later: [(Int, Int)] = []
            for _ in 0..<plies {
                guard ok, p < b.count, depth < 200 else { ok = false; return }
                let m = move(b, p); p += 2
                let n = g.add(m, to: at)
                g.nodes[n].notes = blobs(b, &p)
                let v = b.u8(p); p += 1
                for _ in 0..<v { later.append((at, p)); line(at, depth + 1) }
                at = n
            }
        }
        line(0, 0)
        guard ok, p + 4 == b.count else { return nil }
        return .load(renumber(g), node: b.le32(8))
    }

    /// Rebuilds the node list in ChessBase stored order (main line first, then the latest branch first),
    /// and fills in what the messages leave out: castling and promotion.
    private static func renumber(_ g: Game) -> Game {
        var out = Game(); out.header = g.header; out.start = g.start
        out.nodes[0].notes = g.nodes[0].notes
        var map = [0: 0], stack: [(Int, Position)] = []
        func walk(_ first: Int, _ pos: Position) {
            var x = first, p = pos
            while true {
                let m = complete(g.nodes[x].move, p), parent = map[g.nodes[x].parent]!
                let n = out.add(m, to: parent)
                out.nodes[n].notes = g.nodes[x].notes; map[x] = n
                let siblings = g.nodes[g.nodes[x].parent].children
                if siblings.first == x { for s in siblings.dropFirst().reversed() { stack.append((s, p)) } }
                p.apply(m)
                guard let y = g.nodes[x].children.first else { return }
                x = y
            }
        }
        if let f = g.nodes[0].children.first { walk(f, g.start) }
        while let (s, p) = stack.popLast() { walk(s, p) }
        return out
    }
    public static func complete(_ m: Move, _ p: Position) -> Move {
        let f = Int(m.from), t = Int(m.to), k = p.at(f) & 7
        if k == 1 && abs(f / 8 - t / 8) == 2 { return Move(f, t, castle: true) }
        if k == 6 && (t % 8 == 0 || t % 8 == 7) { return Move(f, t, promo: m.promo == 0 ? 2 : Int(m.promo)) }
        return m
    }
}
