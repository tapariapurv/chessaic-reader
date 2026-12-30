import Foundation

// MARK: Duplicates

/// Groups of games that are the same: same players, and one move list is the start of the other. The best copy comes first.
public func duplicates(_ db: Database, cancelled: @escaping () -> Bool = { false }) -> [[Int]] {
    struct Entry { var i: Int, key: String, moves: [Move], year: Int, worth: Int }
    let l: [Entry] = parallel(db.count, cancelled: cancelled) { i in
        let h = db.header(i)
        guard !h.isText, !h.isDeleted, let g = try? db.game(i) else { return nil }
        let m = g.mainline.map { g.nodes[$0].move }
        guard m.count >= 8 else { return nil }
        // Annotated copies first, then the fuller header, then the longer game.
        let notes = g.nodes.reduce(0) { $0 + $1.notes.count }, full = [h.event, h.site, h.eco, h.annotator, h.source].count { !$0.isEmpty } + (h.date & 31 != 0 ? 2 : h.year > 0 ? 1 : 0) + (h.whiteElo > 0 ? 1 : 0) + (h.blackElo > 0 ? 1 : 0) + h.white.count / 8 + h.black.count / 8
        return Entry(i: i, key: surname(h.white) + "|" + surname(h.black) + "|" + m.prefix(8).map(\.uci).joined(), moves: m, year: h.year, worth: (g.nodes.count - m.count + notes) * 1000 + full * 10 + min(9, m.count / 20))
    }
    var out: [[Int]] = []
    for (_, all) in Dictionary(grouping: l, by: \.key) where all.count > 1 {
        var rest = all.sorted { ($0.moves.count, $1.i) > ($1.moves.count, $0.i) }
        while let a = rest.first {
            // A short start in common proves little, so a copy that breaks off needs twenty moves or the same year.
            let same = rest.filter { b in (a.year == b.year || a.year == 0 || b.year == 0) && a.moves.starts(with: b.moves) && (a.moves.count == b.moves.count || b.moves.count >= 40 || a.year == b.year && a.year > 0 && b.moves.count >= 16) }
            rest.removeAll { x in same.contains { $0.i == x.i } }
            if same.count > 1 { out.append(same.sorted { ($0.worth, $1.i) > ($1.worth, $0.i) }.map(\.i)) }
        }
    }
    return out.sorted { $0[0] < $1[0] }
}

// MARK: Names

public struct NameFix: Identifiable, Sendable { public var id: String { from }; public let from: String, to: String, games: Int; public let sure: Bool, why: String }

/// Different spellings of one player. Sure ones differ in form only; the others look like typing errors and need a look.
public func nameFixes(_ hs: [Header]) -> [NameFix] {
    var count: [String: (n: Int, elo: Int, rated: Int)] = [:]
    for h in hs where !h.isText { for (n, e) in [(h.white, h.whiteElo), (h.black, h.blackElo)] where !n.isEmpty { var x = count[n] ?? (0, 0, 0); x.n += 1; if e > 0 { x.elo += e; x.rated += 1 }; count[n] = x } }
    func elo(_ s: String) -> Int? { count[s].flatMap { $0.rated > 0 ? $0.elo / $0.rated : nil } }
    func close(_ a: String, _ b: String) -> Bool { guard let x = elo(a), let y = elo(b) else { return true }; return abs(x - y) <= 300 }
    /// A proper form has a comma, capitals, a space and the longest first name.
    func form(_ s: String) -> Int { (s.contains(", ") ? 4 : s.contains(",") ? 2 : 0) + (s.first?.isUppercase == true && s != s.uppercased() ? 4 : 0) + (s.contains { !$0.isASCII } ? 1 : 0) }
    var out: [String: NameFix] = [:]
    let people = Dictionary(grouping: count.keys.filter { !nameParts($0).first.isEmpty || $0.contains(" ") }) { nameParts($0).last }
    for (_, l) in people where l.count > 1 {
        // The same words in another form.
        let full = Dictionary(grouping: l) { nameParts($0).first.joined(separator: " ") }
        var best: [String: String] = [:]
        for (first, forms) in full {
            let to = forms.max { (form($0), count[$0]!.n, $1) < (form($1), count[$1]!.n, $0) }!
            best[first] = to
            for f in forms where f != to { out[f] = NameFix(from: f, to: to, games: count[f]!.n, sure: true, why: "Same name, written another way") }
        }
        // Initials, or fewer first names, when only one fuller name fits.
        for (first, to) in best {
            let w = first.split(separator: " ")
            let fits = best.keys.filter { k in
                let o = k.split(separator: " ")
                return k != first && k.count > first.count && w.count <= o.count && zip(w, o).allSatisfy { $1.hasPrefix($0) && ($0.count == 1 || $0 == $1) }
            }
            // "Magnus" and "Magnus O" lie on one line; "Mark" and "Magnus" do not.
            guard !w.isEmpty, let long = fits.max(by: { $0.count < $1.count }), fits.allSatisfy({ s in zip(s.split(separator: " "), long.split(separator: " ")).allSatisfy { $1.hasPrefix($0) } }), close(to, best[long]!) else { continue }
            for f in full[first]! { out[f] = NameFix(from: f, to: best[long]!, games: count[f]!.n, sure: true, why: w.allSatisfy { $0.count == 1 } ? "Initial of the only matching player" : "Shorter form of the name") }
        }
    }
    // One letter off in a long family name, with the same first name, and much rarer.
    let whole = count.keys.map { ($0, nameParts($0)) }.filter { $0.1.last.count >= 5 && ($0.1.first.first?.count ?? 0) > 1 }
    for (_, l) in Dictionary(grouping: whole, by: { $0.1.first.joined(separator: " ") }) where l.count > 1 && l.count < 400 {
        for (a, p) in l where out[a] == nil {
            if let (b, _) = l.filter({ $0.0 != a && count[$0.0]!.n >= 3 * count[a]!.n && $0.1.last.first == p.last.first && oneOff(p.last, $0.1.last) }).max(by: { count[$0.0]!.n < count[$1.0]!.n }), close(a, b) {
                out[a] = NameFix(from: a, to: out[b]?.to ?? b, games: count[a]!.n, sure: false, why: "One letter differs from a common name")
            }
        }
    }
    // One letter off in a long first name, with the same family name. "Daniel" and "Daniela" are two people.
    for (_, l) in people where l.count > 1 && l.count < 400 {
        for a in l where out[a] == nil {
            let x = nameParts(a).first.joined(separator: " ")
            guard x.count >= 5 else { continue }
            if let b = l.filter({ let y = nameParts($0).first.joined(separator: " "); return count[$0]!.n >= 3 * count[a]!.n && !x.hasPrefix(y) && !y.hasPrefix(x) && oneOff(x, y) }).max(by: { count[$0]!.n < count[$1]!.n }), close(a, b) {
                out[a] = NameFix(from: a, to: out[b]?.to ?? b, games: count[a]!.n, sure: false, why: "One letter differs from a common name")
            }
        }
    }
    return out.values.sorted { ($0.sure ? 0 : 1, $0.to, $0.from) < ($1.sure ? 0 : 1, $1.to, $1.from) }
}
/// One letter added, left out, changed, or two swapped.
func oneOff(_ x: String, _ y: String) -> Bool {
    let a = Array(x), b = Array(y)
    if abs(a.count - b.count) > 1 || a == b { return false }
    let n = zip(a, b).prefix { $0 == $1 }.count, m = zip(a.dropFirst(n).reversed(), b.dropFirst(n).reversed()).prefix { $0 == $1 }.count
    let da = a.count - n - m, db = b.count - n - m
    return max(da, db) == 1 || da == 2 && db == 2 && a[n] == b[n + 1] && a[n + 1] == b[n]
}

extension PGNDatabase {
    /// Keeps a copy of the file beside it before a change to many games: "Name (before clean-up).pgn".
    public func backup() throws -> URL {
        let base = url.deletingPathExtension().path + " (before clean-up)"
        var u = URL(fileURLWithPath: base + ".pgn"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = URL(fileURLWithPath: "\(base) \(n).pgn"); n += 1 }
        try FileManager.default.copyItem(at: url, to: u)
        return u
    }
}
