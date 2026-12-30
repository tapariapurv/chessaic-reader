import Foundation

/// A player on the official rating list of FIDE.
public struct FidePlayer: Sendable, Identifiable, Hashable {
    public var id = 0, name = "", country = "", title = "", standard = 0, rapid = 0, blitz = 0, born = 0
    public var best: Int { max(standard, rapid, blitz) }
}

/// The rating list of one month: all rated players, one line each. `make` reads FIDE's own text file, a piece at a time.
public final class FideList: @unchecked Sendable {
    let b: [UInt8]
    public init(_ url: URL) throws { b = [UInt8](try Data(contentsOf: url)) }

    public static func make(from: URL, to: URL) throws -> Int {
        let h = try FileHandle(forReadingFrom: from); defer { try? h.close() }
        var out = Data(), held = [UInt8](), at: [Int] = [], n = 0
        func line(_ l: ArraySlice<UInt8>) {
            func cut(_ k: Int, _ w: Int) -> String {
                let s = l.startIndex + k; guard s < l.endIndex else { return "" }
                return String(decoding: l[s..<min(s + w, l.endIndex)], as: UTF8.self).replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
            }
            if at.isEmpty {
                let s = String(decoding: l, as: UTF8.self)
                at = ["Name", "Fed", " Tit", "SRtng", "RRtng", "BRtng", "B-day"].compactMap { s.range(of: $0).map { s.distance(from: s.startIndex, to: $0.lowerBound) } }
                if at.count == 7 { at[2] += 1 }; return
            }
            guard at.count == 7 else { return }
            let r = [cut(at[3], 4), cut(at[4], 4), cut(at[5], 4)].map { Int($0) ?? 0 }
            guard r.contains(where: { $0 > 0 }), let id = Int(cut(0, at[0])) else { return }
            out.append(contentsOf: "\(id)\t\(cut(at[0], at[1] - at[0]))\t\(cut(at[1], 3))\t\(cut(at[2], 4))\t\(r[0])\t\(r[1])\t\(r[2])\t\(Int(cut(at[6], 4)) ?? 0)\n".utf8); n += 1
        }
        while let d = try h.read(upToCount: 4 << 20), !d.isEmpty {
            try Task.checkCancellation(); held += d; var s = 0
            while let e = held[s...].firstIndex(of: 10) { line(held[s..<e]); s = e + 1 }
            held.removeFirst(s)
        }
        line(held[...])
        guard at.count == 7, n > 0 else { throw CBError("The rating list has a new form. Look for a new version of this app.") }
        try out.writeSafely(to: to); return n
    }

    private func lines(_ f: (Range<Int>) -> Void) {
        b.withUnsafeBufferPointer { p in var s = 0; for i in 0..<p.count where p[i] == 10 { f(s..<i); s = i + 1 } }
    }
    private func player(_ r: Range<Int>) -> FidePlayer {
        let f = b[r].split(separator: 9, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }; guard f.count == 8 else { return FidePlayer() }
        return FidePlayer(id: Int(f[0]) ?? 0, name: f[1], country: f[2], title: f[3], standard: Int(f[4]) ?? 0, rapid: Int(f[5]) ?? 0, blitz: Int(f[6]) ?? 0, born: Int(f[7]) ?? 0)
    }
    public subscript(id: Int) -> FidePlayer? {
        let k = Array("\(id)\t".utf8); var hit: Range<Int>?
        lines { if hit == nil, $0.count > k.count, b[$0.lowerBound] == k[0], b[$0.lowerBound..<$0.lowerBound + k.count].elementsEqual(k) { hit = $0 } }
        return hit.map(player)
    }
    /// Every typed word must begin a word of the name; a number is a FIDE ID. The strongest come first.
    public func search(_ text: String, limit: Int = 200) -> [FidePlayer] {
        if let id = Int(text.trimmingCharacters(in: .whitespaces)) { return self[id].map { [$0] } ?? [] }
        let words = text.folding(options: .diacriticInsensitive, locale: nil).lowercased().split { !$0.isLetter }.map { Array($0.utf8) }
        var found: [(Int, Range<Int>)] = []
        lines { r in
            guard let a = b[r].firstIndex(of: 9), let e = b[(a + 1)..<r.upperBound].firstIndex(of: 9) else { return }
            for w in words {
                var ok = false, i = a
                while !ok, i + w.count < e { if !letter(b[i]), (0..<w.count).allSatisfy({ low(b[i + 1 + $0]) == w[$0] }) { ok = true }; i += 1 }
                if !ok { return }
            }
            var best = 0, v = 0, tab = 0   // the three ratings are fields 4, 5 and 6
            for i in e...r.upperBound { let c = i < r.upperBound ? b[i] : 9; if c == 9 { if tab >= 3, tab <= 5 { best = max(best, v) }; tab += 1; v = 0 } else if c >= 48, c < 58 { v = v &* 10 &+ Int(c - 48) } }
            if words.isEmpty, best < 2600 { return }
            found.append((best, r))
        }
        return found.sorted { $0.0 > $1.0 }.prefix(limit).map { player($0.1) }
    }
    @inline(__always) private func low(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
    @inline(__always) private func letter(_ c: UInt8) -> Bool { let l = low(c); return l >= 97 && l <= 122 || c > 127 }

    /// The player behind a name in a database: by the FIDE ID in the games, else only when a single player has this name.
    public func who(_ name: String, in db: Database, _ hs: [Header]) -> FidePlayer? {
        if let g = db as? GamesFile {
            var n: [Int: Int] = [:]
            for (i, h) in hs.enumerated() where h.white == name || h.black == name { let f = g.fide(i); n[h.white == name ? f.white : f.black, default: 0] += 1 }
            n[0] = nil; if let id = n.max(by: { $0.value < $1.value })?.key { return self[id] }
        }
        let l = search(name).filter { NameKey($0.name) == NameKey(name) }
        return l.count == 1 ? l[0] : nil
    }
}

/// Surname and first name, for comparing “Carlsen,M” with “Carlsen, Magnus”.
struct NameKey: Equatable {
    let last: String, first: String
    init(_ s: String) {
        let p = s.folding(options: .diacriticInsensitive, locale: nil).lowercased().split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        last = p.first ?? ""; first = p.count > 1 ? String(p[1].prefix { $0.isLetter }) : ""
    }
    func near(_ o: NameKey) -> Bool { last == o.last && !first.isEmpty && !o.first.isEmpty && (first.hasPrefix(o.first) || o.first.hasPrefix(first)) }
}

/// How a database writes a player of the rating list; nil when it has none of their games.
public func nameInDatabase(_ p: FidePlayer, _ db: Database, _ hs: [Header]) -> String? {
    var n: [String: Int] = [:]; let key = NameKey(p.name), g = db as? GamesFile
    var near: [String: Bool] = [:]
    for (i, h) in hs.enumerated() where !h.isText {
        if let g { let f = g.fide(i); if f.white == p.id { n[h.white, default: 0] += 1; continue }; if f.black == p.id { n[h.black, default: 0] += 1; continue }; if f.white > 0, f.black > 0 { continue } }
        for s in [h.white, h.black] { let ok = near[s] ?? { let k = NameKey(s).near(key); near[s] = k; return k }(); if ok { n[s, default: 0] += 1 } }
    }
    return n.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
}

func fideTest() throws {
    let d = FileManager.default.temporaryDirectory, a = d.appendingPathComponent("fide-test.txt"), z = d.appendingPathComponent("fide-test.tab")
    defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: z) }
    func row(_ v: [String]) -> String { zip(v, [15, 61, 4, 4, 5, 5, 15, 4, 6, 4, 3, 6, 4, 3, 6, 4, 3, 6, 5]).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined() + "\r\n" }
    let t = row(["ID Number", "Name", "Fed", "Sex", "Tit", "WTit", "OTit", "FOA", "SRtng", "SGm", "SK", "RRtng", "RGm", "Rk", "BRtng", "BGm", "BK", "B-day", "Flag"])
        + row(["7", "Strong, Anna Maria", "NOR", "F", "GM", "", "", "", "2700", "0", "10", "0", "0", "0", "2750", "0", "0", "1990", ""])
        + row(["70", "Strong, Bo", "NOR", "M", "", "", "", "", "1900", "0", "10", "0", "0", "0", "0", "0", "0", "2001", ""])
        + row(["8", "Unrated, Al", "NOR", "M", "", "", "", "", "0", "0", "0", "0", "0", "0", "0", "0", "0", "2010", ""])
    try Data(t.utf8).write(to: a)
    let made = try FideList.make(from: a, to: z); precondition(made == 2); let l = try FideList(z)
    precondition(l[7] == FidePlayer(id: 7, name: "Strong, Anna Maria", country: "NOR", title: "GM", standard: 2700, rapid: 0, blitz: 2750, born: 1990), "\(l[7] as Any)")
    precondition(l[70]?.born == 2001 && l[8] == nil && l.search("strong").map(\.id) == [7, 70] && l.search("maria STR").map(\.id) == [7] && l.search("trong").isEmpty && l.search("").map(\.id) == [7])
    precondition(NameKey("Strong,A").near(NameKey("Strong, Anna Maria")) && !NameKey("Strong,B").near(NameKey("Strong, Anna Maria")))
}
