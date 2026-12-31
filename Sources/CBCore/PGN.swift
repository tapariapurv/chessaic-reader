import Foundation

/// A PGN file. Only game offsets are indexed up front; games are parsed when opened.
public final class PGNDatabase: Database {
    public let url: URL
    public var name: String { url.deletingPathExtension().lastPathComponent }
    private var b: Bytes
    private var offsets: [Int] = []
    public var count: Int { offsets.count }

    public init(_ url: URL) throws {
        self.url = url
        b = try Bytes(file: url)
        index()
    }
    init(_ d: Data) { url = URL(fileURLWithPath: "/"); b = Bytes(d); index() }
    /// Reads the file again after something else wrote it.
    public func reread() throws { b = try Bytes(file: url); index() }
    var texts: [Data] { (0..<count).map { raw($0).data } }
    private func index() {
        // A game starts at a tag line that follows something other than a tag line.
        offsets = []
        var p = 0, inTags = false, inComment = false
        while p < b.count {
            let nl = memchr(b.base + p, 10, b.count - p).map { UnsafeRawPointer($0) - b.base } ?? b.count
            let c = b.u8(p)
            if c == 91 && !inComment {
                if !inTags { offsets.append(p); inTags = true }
            } else if nl - p > 1 || c > 32 {
                inTags = false
                var q = p
                while q < nl { let x = b.u8(q); if x == 123 { inComment = true } else if x == 125 { inComment = false } else if x == 59 && !inComment { break }; q += 1 }
            }
            p = nl + 1
        }
        if offsets.isEmpty, b.array.contains(where: { $0 > 32 }) { offsets = [0] }
    }
    private func raw(_ i: Int) -> Bytes { b.from(offsets[i]).slice(0, (i + 1 < count ? offsets[i + 1] : b.count) - offsets[i]) }

    public func header(_ i: Int) -> Header {
        let r = raw(i); var (h, _, p) = PGN.tags(r)
        if h.moves == 0 { h.moves = PGN.length(r, from: p) }
        h.id = i
        return h
    }
    public func game(_ i: Int) throws -> Game {
        guard var g = PGN.parse(raw(i)).first else { throw CBError("This game could not be read.") }
        g.header.id = i
        return g
    }

    /// Replaces game i, or appends when i is nil.
    public func save(_ g: Game, at i: Int?) throws { try put(PGN.write(g) + "\n", at: i) }
    /// Own texts are entries without moves: a tag names the kind, a comment holds the text.
    public func save(_ t: GuidingText, at i: Int?) throws { try put(Self.entry(t), at: i) }
    static func entry(_ t: GuidingText) -> String {
        var g = Game(); g.header.white = t.title; g.header.extra = [("ChessAicText", t.isHTML ? "html" : "text")]
        return PGN.write(g).components(separatedBy: "\n\n")[0] + "\n\n{\(Data(t.body.utf8).base64EncodedString())} *\n\n"
    }
    public func text(_ i: Int) throws -> GuidingText {
        let r = raw(i), (h, _, p) = PGN.tags(r); var a = p; while a < r.count, r.u8(a) != 123 { a += 1 }; var e = a; while e < r.count, r.u8(e) != 125 { e += 1 }
        guard h.isText, a < e, let d = Data(base64Encoded: r.slice(a + 1, e - a - 1).data) else { throw CBError("This entry is not a text.") }
        return GuidingText(title: h.white, body: String(decoding: d, as: UTF8.self), isHTML: h.extra.contains { $0 == ("ChessAicText", "html") })
    }
    private func put(_ s: String, at i: Int?) throws {
        var d = Data()
        if let i {
            d += b.slice(0, offsets[i]).data; d += Data(s.utf8)
            if i + 1 < count { d += b.from(offsets[i + 1]).data }
        } else {
            d += b.data
            if !d.isEmpty { d += Data("\n".utf8) }
            d += Data(s.utf8)
        }
        try d.writeSafely(to: url)
        b = try Bytes(file: url); index()
    }
    /// Appends many games in one write.
    public func add(_ l: [Game]) throws {
        try (b.data + Data(l.map { "\n" + PGN.write($0) + "\n" }.joined().utf8)).writeSafely(to: url)
        b = try Bytes(file: url); index()
    }
    public func delete(_ i: Int) throws { try rewrite { $0 == i ? nil : $1.data } }
    public func delete(_ l: Set<Int>) throws { try rewrite { l.contains($0) ? nil : $1.data } }
    /// Writes other player names into the White and Black tags; everything else stays byte for byte.
    public func rename(_ names: [String: String]) throws {
        try rewrite { _, g in
            var d = Data(), p = 0
            while p < g.count {
                let e = memchr(g.base + p, 10, g.count - p).map { UnsafeRawPointer($0) - g.base + 1 } ?? g.count
                let line = g.slice(p, e - p), c = line.u8(0)
                if c > 32 && c != 91 { break }   // the moves begin
                let t = c == 91 ? cbText(line) : ""
                if let k = ["White", "Black"].first(where: { t.hasPrefix("[\($0) \"") }), let to = names[k == "White" ? PGN.tags(line).0.white : PGN.tags(line).0.black] {
                    d += Data("[\(k) \"\(to.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\"]\(t.hasSuffix("\r\n") ? "\r\n" : "\n")".utf8)
                } else { d += line.data }
                p = e
            }
            return p < g.count ? d + g.from(p).data : d
        }
    }
    /// One write for a change to any number of games; nil drops a game.
    private func rewrite(_ f: (Int, Bytes) -> Data?) throws {
        guard count > 0 else { return }
        var d = b.slice(0, offsets[0]).data
        for i in 0..<count { if let x = f(i, raw(i)) { d += x } }
        try d.writeSafely(to: url)
        b = try Bytes(file: url); index()
    }
}

private let glyphNAG = ["!": 1, "?": 2, "!!": 3, "??": 4, "!?": 5, "?!": 6]
private let colorLetters: [Character: Int] = ["G": 2, "Y": 3, "R": 4, "B": 7, "C": 8, "O": 9]

public enum PGN {
    /// The last move number of the game itself, outside comments and variations.
    static func length(_ b: Bytes, from start: Int) -> Int {
        var p = start, depth = 0, n = 0, last = 0
        while p < b.count {
            let c = b.u8(p)
            switch c {
            case 123: while p < b.count, b.u8(p) != 125 { p += 1 }
            case 59: while p < b.count, b.u8(p) != 10 { p += 1 }
            case 40: depth += 1
            case 41: depth -= 1
            case 48...57 where n < 10_000: n = n * 10 + Int(c) - 48; p += 1; continue
            case 46: if depth == 0, n > 0 { last = n }
            default: break
            }
            n = 0; p += 1
        }
        return last
    }

    static func tags(_ b: Bytes) -> (Header, String?, Int) {
        var h = Header(), fen: String?, p = 0
        while p < b.count {
            while p < b.count, b.u8(p) <= 32 { p += 1 }
            guard b.u8(p) == 91 else { break }
            var e = p; while e < b.count, b.u8(e) != 10 { e += 1 }
            let line = cbText(b.slice(p, e - p)); p = e
            guard let q = line.firstIndex(of: "\""), let r = line.lastIndex(of: "\""), q < r else { continue }
            let k = line[line.index(after: line.startIndex)..<q].trimmingCharacters(in: .whitespaces)
            var v = String(line[line.index(after: q)..<r])
            if v.contains("\\") { v = v.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }
            if v == "?" || v == "-" { v = "" }
            switch k {
            case "White": h.white = v
            case "Black": h.black = v
            case "Event": h.event = v
            case "Site": h.site = v
            case "Date": h.date = Header.pack(date: v)
            case "Result": h.result = v
            case "ECO": h.eco = v
            case "Round": let x = v.split(separator: ".").map { Int($0) ?? 0 }; h.round = x.first ?? 0; h.subround = x.count > 1 ? x[1] : 0
            case "WhiteElo": h.whiteElo = Int(v) ?? 0
            case "BlackElo": h.blackElo = Int(v) ?? 0
            case "Annotator": h.annotator = v
            case "Source", "SourceTitle": h.source = v
            case "WhiteTeam": h.whiteTeam = v
            case "BlackTeam": h.blackTeam = v
            case "PlyCount": h.moves = ((Int(v) ?? 0) + 1) / 2
            case "FEN": fen = v
            case "SetUp": break
            case "ChessAicText": h.isText = true; h.extra.append((k, v))
            default: h.extra.append((k, v))
            }
        }
        return (h, fen, p)
    }

    public static func parse(_ text: String) -> [Game] {
        let b = Bytes(Array(text.utf8))
        var out: [Game] = [], p = 0
        while p < b.count { let (g, n) = one(b.from(p)); if let g { out.append(g) }; p += max(n, 1) }
        return out
    }
    static func parse(_ b: Bytes) -> [Game] { one(b).0.map { [$0] } ?? [] }

    private static func one(_ b: Bytes) -> (Game?, Int) {
        var g = Game()
        let (h, fen, start) = tags(b)
        g.header = h
        if let fen, let p = Position(fen: fen) { g.start = p }
        var p = start, node = 0, pos = g.start, prev = g.start
        var stack: [(Int, Position, Position)] = [], pending: [Annotation] = [], fresh = true, any = b.slice(0, start).array.contains(91)
        // A comment at the start of a line, or after a variation, belongs to the move that follows it.
        func early() -> Bool { fresh && (node > 0 || !stack.isEmpty) }
        func flush() {
            g.nodes[node].notes += pending.map { if case .text(let t, let l, _) = $0 { return .text(t, lang: l, before: false) }; return $0 }
            pending = []
        }
        func comment(_ s: String) {
            var text = s, notes: [Annotation] = []
            while let a = text.range(of: "[%"), let e = text.range(of: "]", range: a.upperBound..<text.endIndex) {
                let cmd = text[a.upperBound..<e.lowerBound].split(separator: " ", maxSplits: 1).map(String.init)
                let items = cmd.count > 1 ? cmd[1].split(whereSeparator: { ", ".contains($0) }) : []
                switch cmd.first {
                case "csl": notes.append(.squares(items.compactMap { i in i.first.flatMap { c in parseSquare(i.dropFirst()).map { (colorLetters[c] ?? 2, $0) } } }))
                case "cal": notes.append(.arrows(items.compactMap { i in
                    guard i.count == 5, let c = i.first, let f = parseSquare(i.dropFirst().prefix(2)), let t = parseSquare(i.suffix(2)) else { return nil }
                    return (colorLetters[c] ?? 2, f, t)
                }))
                case "eval": if let v = items.first {
                    notes.append(v.hasPrefix("#") ? .eval(value: Int(v.dropFirst()) ?? 0, kind: 1, depth: 0) : .eval(value: Int((Double(v) ?? 0) * 100), kind: 0, depth: 0)) }
                case "clk": let t = items.first?.split(separator: ":").compactMap { Double($0) } ?? []
                    if t.count == 3 { notes.append(.clock(white: prev.black == false, centis: Int((t[0] * 3600 + t[1] * 60 + t[2]) * 100))) }
                case "mdl": notes.append(.medals(items.first.flatMap { Int($0) } ?? 0))
                default: break
                }
                text.removeSubrange(a.lowerBound..<e.upperBound)
            }
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { notes.append(.text(text, lang: 7, before: early())) }
            if early() { pending += notes } else { g.nodes[node].notes += notes }
        }
        func nag(_ n: Int) {
            if case .symbols(let s)? = g.nodes[node].notes.last { g.nodes[node].notes[g.nodes[node].notes.count - 1] = .symbols(s + [n]) } else { g.nodes[node].notes.append(.symbols([n])) }
        }
        while p < b.count {
            let c = b.u8(p)
            switch c {
            case 0...32: p += 1
            case 123:
                var e = p + 1; while e < b.count, b.u8(e) != 125 { e += 1 }
                comment(cbText(b.slice(p + 1, e - p - 1))); p = e + 1
            case 59: var e = p; while e < b.count, b.u8(e) != 10 { e += 1 }; comment(cbText(b.slice(p + 1, e - p - 1))); p = e
            case 37 where p == 0 || b.u8(p - 1) == 10: while p < b.count, b.u8(p) != 10 { p += 1 }
            case 40:
                p += 1
                if node > 0 { stack.append((node, pos, prev)); node = g.nodes[node].parent; pos = prev; fresh = true }
            case 41:
                p += 1; flush(); fresh = true
                if let s = stack.popLast() { (node, pos, prev) = s }
            case 36:
                p += 1; var n = 0; while (48...57).contains(b.u8(p)) { n = min(n * 10 + b.u8(p) - 48, 999); p += 1 }
                nag(n)
            case 91: return (any ? g : nil, p)
            default:
                var e = p
                while e < b.count, case let x = b.u8(e), x > 32, x != 123, x != 40, x != 41, x != 36, x != 59 { e += 1 }
                var t = String(decoding: b.slice(p, e - p).array, as: UTF8.self); p = e
                if ["1-0", "0-1", "1/2-1/2", "*"].contains(t) { if g.header.result == "*" || g.header.result.isEmpty { g.header.result = t }; if stack.isEmpty { flush(); return (g, p) }; continue }
                if let f = t.first, f.isNumber, !t.hasPrefix("0-0") { t = String(t.drop { $0.isNumber || $0 == "." }) }
                t = String(t.drop { $0 == "." })
                if t.isEmpty { continue }
                let glyph = String(t.reversed().prefix { "!?".contains($0) }.reversed())
                if glyph.count == t.count { if let n = glyphNAG[glyph] { nag(n) }; continue }
                guard let m = pos.parseSAN(t) else {
                    // An unreadable move ends its line; skip to the end of this variation.
                    var depth = 0
                    while p < b.count { let x = b.u8(p); if x == 123 { while p < b.count, b.u8(p) != 125 { p += 1 } } else if x == 40 { depth += 1 } else if x == 41 { if depth == 0 { break }; depth -= 1 }; p += 1 }
                    if stack.isEmpty { return (g, b.count) }
                    continue
                }
                any = true
                node = g.add(m, to: node); g.nodes[node].notes = pending; pending = []; fresh = false
                prev = pos; pos.apply(m)
                if !glyph.isEmpty, let n = glyphNAG[glyph] { nag(n) }
            }
        }
        return (any ? g : nil, p)
    }

    // MARK: Writing

    public static func write(_ g: Game) -> String {
        let h = g.header
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ") }
        var s = ""
        func tag(_ k: String, _ v: String) { s += "[\(k) \"\(esc(v))\"]\n" }
        func q(_ v: String) -> String { v.isEmpty ? "?" : v }
        let res = ["1-0", "0-1", "1/2-1/2"].contains(h.result) ? h.result : "*"
        tag("Event", q(h.event)); tag("Site", q(h.site))
        let d = h.dateText.split(separator: ".")
        tag("Date", d.isEmpty ? "????.??.??" : ([String](d.map(String.init)) + ["??", "??"]).prefix(3).joined(separator: "."))
        tag("Round", q(h.roundText)); tag("White", q(h.white)); tag("Black", q(h.black)); tag("Result", res)
        if !h.eco.isEmpty { tag("ECO", h.eco) }
        if h.whiteElo > 0 { tag("WhiteElo", "\(h.whiteElo)") }
        if h.blackElo > 0 { tag("BlackElo", "\(h.blackElo)") }
        for (k, v) in [("WhiteTeam", h.whiteTeam), ("BlackTeam", h.blackTeam), ("Annotator", h.annotator), ("Source", h.source)] + h.extra where !v.isEmpty { tag(k, v) }
        if g.start != .start { tag("SetUp", "1"); tag("FEN", g.start.fen) }
        var t: [String] = []
        func comments(_ n: Int, before: Bool) {
            var c: [String] = []
            for a in g.nodes[n].notes {
                switch a {
                case .text(let x, _, let b) where b == before:
                    let x = x.replacingOccurrences(of: "}", with: ")").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    if !x.isEmpty { c.append(x) }
                case .squares(let l) where !before: c.append("[%csl " + l.map { "\(letter($0.color))\(squareName($0.square))" }.joined(separator: ",") + "]")
                case .arrows(let l) where !before: c.append("[%cal " + l.map { "\(letter($0.color))\(squareName($0.from))\(squareName($0.to))" }.joined(separator: ",") + "]")
                case .medals(let m) where !before: c.append("[%mdl \(m)]")
                case .eval(let v, let k, _) where !before: c.append(k == 1 ? "[%eval #\(v)]" : "[%eval \(Double(v) / 100)]")
                case .clock(_, let x) where !before: c.append(String(format: "[%%clk %d:%02d:%02d]", x / 360000, x / 6000 % 60, x / 100 % 60))
                default: break
                }
            }
            c = c.filter { $0.hasPrefix("[%") } + c.filter { !$0.hasPrefix("[%") }
            if !c.isEmpty { t.append("{" + c.joined(separator: " ") + "}") }
        }
        func line(_ first: Int, _ pos: Position) {
            var x: Int? = first, p = pos, number = true
            while let n = x {
                let before = t.count
                comments(n, before: true)
                if t.count > before { number = true }
                if !p.black { t.append("\(p.fullmove).") } else if number { t.append("\(p.fullmove)...") }
                t.append(p.san(g.nodes[n].move)); number = false
                let k = t.count
                for case .symbols(let l) in g.nodes[n].notes { t += l.map { "$\($0)" } }
                comments(n, before: false)
                let sib = g.nodes[g.nodes[n].parent].children
                if sib.first == n { for v in sib.dropFirst() { t.append("("); line(v, p); t.append(")") } }
                if t.count > k { number = true }
                p.apply(g.nodes[n].move); x = g.next(n)
            }
        }
        comments(0, before: true); comments(0, before: false)
        if let f = g.next(0) { line(f, g.start) }
        t.append(res)
        s += "\n"
        var w = 0
        for x in t {
            if w + x.count + 1 > 80 { s += "\n"; w = 0 } else if w > 0, x != ")", !s.hasSuffix("(") { s += " "; w += 1 }
            s += x; w += x.count
        }
        return s + "\n"
    }
    private static func letter(_ c: Int) -> Character { colorLetters.first { $0.value == c }?.key ?? "G" }
}

public func openDatabase(_ url: URL) throws -> Database {
    switch url.pathExtension.lowercased() {
    case "cbh": return try CBHDatabase(url)
    case "pgn": return try PGNDatabase(url)
    case "chessaic": return try GamesFile(url)
    default: throw CBError("“\(url.lastPathComponent)” is not a database this app can read.")
    }
}

extension Data {
    /// Replaces the file in one step, so that an interrupted save leaves the old one whole.
    func writeSafely(to u: URL) throws {
        #if os(WASI)
        let t = u.path + ".new"
        try write(to: URL(fileURLWithPath: t))
        if rename(t, u.path) != 0 { throw CBError("The file could not be saved. It may be open in another program.") }
        #else
        try write(to: u, options: .atomic)
        #endif
    }
}
