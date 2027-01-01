import Foundation

// Own texts, the database builder and discs.

private func escaped(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
/// A name that every file system on a disc accepts.
public func fileName(_ s: String) -> String {
    let t = String(s.map { "/\\:*?\"<>|\n\r\t".contains($0) ? " " : $0 }.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    return t.isEmpty ? "Database" : t
}

/// The link that opens a video of the database, and the links to its games, for texts.
public func videoLink(_ file: String) -> String { "cblink:" + ("tag_stream," + file).addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
public func gameLinks(_ db: Database, max: Int = 1000) -> [(title: String, link: String)] {
    (0..<db.count).lazy.map(db.header).filter { !$0.isText && !$0.isDeleted }.prefix(max).map { h in ("\(h.white) – \(h.black)" + (h.year > 0 ? " \(h.year)" : ""), link(h)) }
}
/// The file that a tag_stream link opens, without folders.
public func linkedVideo(_ link: String) -> String? {
    let l = link.removingPercentEncoding ?? link
    guard let r = l.range(of: "tag_stream,", options: .caseInsensitive) else { return nil }
    return String(l[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;)'\"")).split { $0 == "\\" || $0 == "/" }.last.map(String.init)
}

/// Plain writing with a little formatting: “# ” headings, “- ” lists, **bold**, [links](video:Name.mp4), blank lines between paragraphs.
public func richText(_ s: String) -> String {
    var out = "", para: [String] = [], list = false
    func links(_ s: String) -> String {
        var s = s
        while let r = s.range(of: "\\[[^\\]]+\\]\\((video:|cblink:|https?://)[^)]+\\)", options: .regularExpression) {
            let p = s[r].dropFirst().dropLast().components(separatedBy: "]("), to = p[1...].joined(separator: "](")
            s.replaceSubrange(r, with: "<a href=\"\(to.hasPrefix("video:") ? videoLink((to.dropFirst(6).removingPercentEncoding ?? String(to.dropFirst(6))).replacingOccurrences(of: "&amp;", with: "&")) : to)\">\(p[0])</a>")
        }
        return s
    }
    func bold(_ s: String) -> String {
        let p = links(escaped(s)).components(separatedBy: "**"); guard p.count > 2 else { return p.joined(separator: "**") }
        return p.enumerated().map { $0.offset % 2 == 1 && $0.offset < p.count - 1 ? "<b>\($0.element)</b>" : ($0.offset % 2 == 1 ? "**" : "") + $0.element }.joined()
    }
    func flush() { if !para.isEmpty { out += "<p>" + para.joined(separator: "<br>") + "</p>\n"; para = [] }; if list { out += "</ul>\n"; list = false } }
    for l in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
        let n = l.prefix { $0 == "#" }.count
        if (1...3).contains(n), l.dropFirst(n).first == " " { flush(); out += "<h\(n + 1)>\(bold(String(l.dropFirst(n + 1))))</h\(n + 1)>\n" }
        else if l.hasPrefix("- ") { if !list { flush(); out += "<ul>"; list = true }; out += "<li>\(bold(String(l.dropFirst(2))))</li>" }
        else if l.trimmingCharacters(in: .whitespaces).isEmpty { flush() }
        else { if list { flush() }; para.append(bold(l)) }
    }
    flush(); return out
}

public extension GuidingText {
    static let kinds = ["html", "htm", "txt", "md"]
    /// Reads a text or web page. Pictures from its own folder move into the text, so that it stays whole anywhere.
    init(file u: URL) throws {
        let s = cbText(try Bytes(file: u)), stem = u.deletingPathExtension().lastPathComponent
        guard ["html", "htm"].contains(u.pathExtension.lowercased()) else { self.init(title: stem, body: s, isHTML: false); return }
        let ns = NSMutableString(string: s), all = NSRange(location: 0, length: ns.length)
        let name = try NSRegularExpression(pattern: "<title[^>]*>([^<]*)</title>", options: .caseInsensitive).firstMatch(in: s, range: all).map { ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        for m in try NSRegularExpression(pattern: "src\\s*=\\s*[\"']([^\"']+)[\"']", options: .caseInsensitive).matches(in: s, range: all).reversed() {
            let p = ns.substring(with: m.range(at: 1)), path = p.removingPercentEncoding ?? p
            guard !p.contains(":"), !p.hasPrefix("/"), let f = try? safePath(path, in: u.deletingLastPathComponent()) else { continue }
            let type = ["jpg": "jpeg", "jpeg": "jpeg", "png": "png", "gif": "gif", "webp": "webp", "bmp": "bmp"][f.pathExtension.lowercased()]
            if let type, let d = try? Data(contentsOf: f) { ns.replaceCharacters(in: m.range(at: 1), with: "data:image/\(type);base64," + d.base64EncodedString()) }
        }
        self.init(title: name.isEmpty ? stem : name, body: ns as String, isHTML: true)
    }
    /// A page for any browser.
    var page: String {
        let b = isHTML ? body : richText(body)
        if b.range(of: "<html", options: .caseInsensitive) != nil { return b }
        return "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(escaped(title))</title><style>:root{color-scheme:light dark}body{font:16px/1.6 -apple-system,'Segoe UI',sans-serif;max-width:680px;margin:40px auto;padding:0 24px}a{color:#0a6cff}</style></head><body><h1>\(escaped(title))</h1>\n\(b)</body></html>"
    }
}

/// The game that a link in a text means: tag_game, last, first, last, first, event, round, year.
public func linkedGame(_ db: Database, _ a: [String]) -> Int? {
    guard a.count >= 8 else { return nil }
    func key(_ s: String) -> String { s.filter { $0 != " " && $0 != "," } }
    let w = key(a[2].isEmpty ? a[1] : a[1] + "," + a[2]), b = key(a[4].isEmpty ? a[3] : a[3] + "," + a[4])
    let hit = (0..<db.count).filter { let h = db.header($0); return !h.isText && key(h.white) == w && key(h.black) == b }
    let near = hit.filter { let h = db.header($0); return (a[5].isEmpty || key(h.event) == key(a[5])) && (Int(a[7]) ?? 0 == 0 || h.year == Int(a[7])) }
    return near.first { !a[6].isEmpty && db.header($0).roundText == a[6] } ?? near.first ?? hit.first
}
private func link(_ h: Header) -> String {
    func two(_ s: String) -> String { let p = s.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: " ") }; return (p.first ?? "") + "," + (p.count > 1 ? p[1] : "") }
    return "cblink:" + ("tag_game,\(two(h.white)),\(two(h.black)),\(h.event.replacingOccurrences(of: ",", with: " ")),\(h.roundText),\(h.year)".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
}

/// What a new database is made from.
public struct Recipe {
    public var title = "", about = "", sources: [URL] = [], query = Query()
    /// Keep only this many of the strongest games; 0 keeps all.
    public var best = 0
    /// "", date, player, opening or rating
    public var order = "opening"
    public var unique = true, contents = true
    public init() {}
}
/// Collects games into a new database, with a cover text and a page of contents. Returns the number of games.
// ponytail: holds the chosen games in memory; write in parts if someone builds from millions.
public func build(_ r: Recipe, to: URL, step: (Double) -> Bool = { _ in true }) throws -> Int {
    var games: [Game] = [], q = r.query; q.only = 2
    for (k, u) in r.sources.enumerated() {
        let db = try openDatabase(u), ids = search(db, q)
        for (n, i) in ids.enumerated() {
            if n % 200 == 0, !step((Double(k) + Double(n) / Double(ids.count)) / Double(r.sources.count) * 0.8) { throw CancellationError() }
            if !db.header(i).isDeleted, let g = try? db.game(i) { games.append(g) }
        }
    }
    if r.unique, games.count > 1 {
        let all = PGNDatabase(Data(games.map { PGN.write($0) + "\n" }.joined().utf8)), drop = Set(duplicates(all).flatMap { $0.dropFirst() })
        games = games.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }
    func rating(_ g: Game) -> Int { let h = g.header; return h.whiteElo > 0 && h.blackElo > 0 ? h.whiteElo + h.blackElo : max(h.whiteElo, h.blackElo) }
    func sorted(_ up: (Game, Game) -> Bool) -> [Game] { games.enumerated().sorted { up($0.element, $1.element) || !up($1.element, $0.element) && $0.offset < $1.offset }.map(\.element) }
    if r.best > 0, games.count > r.best { games = Array(sorted { rating($0) > rating($1) }.prefix(r.best)) }
    for i in games.indices where games[i].header.eco.isEmpty { if let e = Openings.classify(games[i]) { games[i].header.eco = e.eco } }
    switch r.order {
    case "date": games = sorted { $0.header.date < $1.header.date }
    case "player": games = sorted { ($0.header.white, $0.header.black) < ($1.header.white, $1.header.black) }
    case "opening": games = sorted { $0.header.eco < $1.header.eco }
    case "rating": games = sorted { rating($0) > rating($1) }
    default: break
    }
    if !step(0.9) { throw CancellationError() }
    try Data().write(to: to)
    let db = try PGNDatabase(to), title = r.title.isEmpty ? db.name : r.title
    if !r.about.isEmpty || r.contents && !games.isEmpty {
        var html = richText(r.about)
        if r.contents, !games.isEmpty {
            html += "<h2>Games</h2>\n"; var last = "", open = false
            for g in games.prefix(2000) {
                let h = g.header, head: String
                switch r.order {
                case "date": head = h.year > 0 ? String(h.year) : "Undated"
                case "player": head = h.white
                case "opening": head = h.eco.isEmpty ? "Other" : h.eco.prefix(3) + (Openings.classify(g).map { " " + $0.name.split(separator: ":")[0] } ?? "")
                default: head = "All games"
                }
                // One heading for each opening code, whatever its lines are called.
                let key = r.order == "opening" ? String(head.prefix(3)) : head
                if key != last || !open { if open { html += "</ul>\n" }; html += "<h3>\(escaped(head))</h3><ul>"; last = key; open = true }
                html += "<li><a href=\"\(link(h))\">\(escaped([h.white, h.black].filter { !$0.isEmpty }.joined(separator: " – ")))</a> \(escaped([h.event, h.year > 0 ? String(h.year) : "", h.result == "*" ? "" : h.result].filter { !$0.isEmpty }.joined(separator: ", ")))</li>"
            }
            html += "</ul>"
        }
        try db.save(GuidingText(title: title, body: html, isHTML: true), at: nil)
    }
    try db.add(games)
    return games.count
}

/// Fills a folder that can be burned: the database for this app, the bare games for ChessBase and other programs, the texts as web pages.
public func writeDisc(_ db: Database, name: String, to dir: URL, step: (Double) -> Bool = { _ in true }) throws {
    let fm = FileManager.default, stem = fileName(name)
    for d in ["", "For ChessBase", "Texts"] { let u = d.isEmpty ? dir : dir.appendingPathComponent(d); if !fm.fileExists(atPath: u.path) { try fm.createDirectory(at: u, withIntermediateDirectories: true) } }
    var all = Data(), games = Data(), list = "", n = 0, texts = 0
    func path(_ p: String...) -> String { p.map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }.joined(separator: "/") }
    let films = ((try? fm.contentsOfDirectory(atPath: db.url.deletingPathExtension().appendingPathExtension("html").path)) ?? []).filter { ["mp4", "m4v", "mov", "webm", "wmv"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    for i in 0..<db.count {
        if i % 200 == 0, !step(Double(i) / Double(db.count)) { throw CancellationError() }
        let h = db.header(i); if h.isDeleted { continue }
        if h.isText {
            guard let t = try? db.text(i) else { continue }
            texts += 1; all += Data(PGNDatabase.entry(t).utf8)
            let f = String(format: "%02d ", texts) + fileName(t.title) + ".html"
            // Links to games work only inside the app; links to videos play them in any browser.
            var plain = t.page
            while let r = plain.range(of: "href\\s*=\\s*[\"'](cblink|javascript):[^\"']*[\"']", options: [.regularExpression, .caseInsensitive]) {
                plain.replaceSubrange(r, with: linkedVideo(String(plain[r])).map { "href=\"../\(path(stem + ".html", $0))\"" } ?? "")
            }
            try Data(plain.utf8).write(to: dir.appendingPathComponent("Texts").appendingPathComponent(f))
            list += "<li><a href=\"Texts/\(path(f))\">\(escaped(t.title))</a></li>"
        } else if let g = try? db.game(i) { let d = Data((PGN.write(g) + "\n").utf8); all += d; games += d; n += 1 }
    }
    try all.write(to: dir.appendingPathComponent(stem + ".pgn"))
    try games.write(to: dir.appendingPathComponent("For ChessBase").appendingPathComponent(stem + ".pgn"))
    let start = "<p>\(n) games\(texts > 0 ? ", \(texts) texts" : "").</p><h2>How to open it</h2><ul><li><b>ChessAic Reader:</b> choose Install DVD or Download, then this disc.</li><li><b>ChessBase and other chess programs:</b> open the PGN file in the folder “For ChessBase”.\(films.isEmpty ? "" : " The videos are in the folder “\(escaped(stem)).html”; the text file beside a video moves the board with it, so keep the two together.")</li></ul>" + (films.isEmpty ? "" : "<h2>Videos</h2><ul>" + films.map { "<li><a href=\"\(path(stem + ".html", $0))\">\(escaped(($0 as NSString).deletingPathExtension))</a></li>" }.joined() + "</ul>") + (list.isEmpty ? "" : "<h2>Texts</h2><ul>\(list)</ul>")
    try Data(GuidingText(title: name, body: start, isHTML: true).page.utf8).write(to: dir.appendingPathComponent("Start.html"))
}
