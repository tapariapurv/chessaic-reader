import AppKit
import CBCore
import SwiftUI

/// Everything the user has installed or opened, and the jobs that bring it in.
@MainActor @Observable final class Library {
    static let shared = Library()
    /// Named after the app, so a renamed test copy keeps its own library.
    static let folder = URL.applicationSupportDirectory.appendingPathComponent(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "ChessAic Reader")
    static let installed = folder.appendingPathComponent("Library")
    static let myGames = installed.appendingPathComponent("My Games.pgn")
    static let clip = installed.appendingPathComponent("Clip Database.pgn")

    private(set) var databases: [URL] = []
    private(set) var books: [URL] = []
    var job: Job?
    /// Shown once, over whichever window is in front.
    var error: String? { didSet { if let e = error { error = nil; DispatchQueue.main.async { let a = NSAlert(); a.messageText = "Something Went Wrong"; a.informativeText = e; a.runModal() } } } }
    var passwordFor: URL?
    var sheet: HomeSheet?
    var show: URL?
    private var opened: [URL: DatabaseModel] = [:]
    private(set) var links: [String] = UserDefaults.standard.stringArray(forKey: "links") ?? []

    @Observable final class Job {
        var title: String
        var detail = ""
        var fraction: Double?
        var cancelled = false
        init(_ t: String) { title = t }
    }

    init() {
        try? FileManager.default.createDirectory(at: Self.installed, withIntermediateDirectories: true)
        for f in [Self.myGames, Self.clip] where !FileManager.default.fileExists(atPath: f.path) { try? Data().write(to: f) }
        refresh()
    }

    // MARK: Folders

    /// Folders of the user's own: names and the databases in them. The files stay where they are.
    private(set) var groups = UserDefaults.standard.dictionary(forKey: "groups") as? [String: [String]] ?? [:] { didSet { UserDefaults.standard.set(groups, forKey: "groups") } }
    var groupNames: [String] { groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func group(of u: URL) -> String? { groups.first { $0.value.contains(u.standardizedFileURL.path) }?.key }
    /// A database is in one folder at most; nil takes it out.
    func move(_ u: URL, to name: String?) {
        let p = u.standardizedFileURL.path; var g = groups.mapValues { $0.filter { $0 != p } }
        if let name { g[name, default: []].append(p) }
        groups = g
    }
    func removeGroup(_ n: String) { groups[n] = nil }
    /// Asks for a name; makes a folder, or renames one. Returns the name when it was done.
    @discardableResult func nameGroup(_ old: String? = nil, adding u: URL? = nil) -> String? {
        let a = NSAlert(), f = NSTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        a.messageText = old == nil ? "New Folder" : "Rename Folder"; a.informativeText = "Folders group your databases. The files stay where they are."
        f.stringValue = old ?? ""; f.placeholderString = "Name"; f.setAccessibilityLabel("Name"); a.accessoryView = f; a.addButton(withTitle: old == nil ? "Create" : "Rename"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty || n == old { return nil }
        if groups[n] != nil { error = "There is already a folder named “\(n)”."; return nil }
        var g = groups; g[n] = old.flatMap { g.removeValue(forKey: $0) } ?? []; groups = g
        if let u { move(u, to: n) }
        return n
    }

    func refresh() {
        var found = Self.scan(Self.installed)
        found += links.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        let own = [Self.myGames, Self.clip].map(\.standardizedFileURL)
        databases = found.filter { ["cbh", "pgn", "chessaic"].contains($0.pathExtension.lowercased()) && !own.contains($0.standardizedFileURL) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        books = found.filter { $0.pathExtension.lowercased() == "ctg" }
    }

    /// Databases and books below a folder. Side folders of trainers hold no databases of their own.
    nonisolated static func scan(_ dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { return [] }
        return e.compactMap { $0 as? URL }.filter {
            ["cbh", "pgn", "chessaic", "ctg"].contains($0.pathExtension.lowercased()) && !$0.path.contains("/Original videos/") && !$0.path.contains("/For ChessBase/")
        }
    }

    /// The file has grown: the next look at it reads it afresh.
    func forget(_ url: URL) { opened[url]?.reload(); opened[url] = nil }
    func model(_ url: URL) -> DatabaseModel? {
        if let m = opened[url] { return m }
        do { let m = DatabaseModel(try openDatabase(url)); opened[url] = m; return m }
        catch { self.error = error.localizedDescription; return nil }
    }
    func reread(_ u: URL) { if let m = opened[u], let p = m.db as? PGNDatabase { try? p.reread(); m.reload() } }
    func isInstalled(_ u: URL) -> Bool { u.path.hasPrefix(Self.installed.path) }

    /// Opens a file where it is, without copying it.
    func link(_ url: URL) {
        if !isInstalled(url), !links.contains(url.path) { links.append(url.path); UserDefaults.standard.set(links, forKey: "links") }
        refresh()
    }

    /// Linked databases only leave the list; installed ones go to the Trash with their folder.
    func remove(_ url: URL) {
        opened[url] = nil
        if isInstalled(url) {
            let parent = url.deletingLastPathComponent()
            let alone = parent.standardizedFileURL != Self.installed.standardizedFileURL && Self.scan(parent).count == 1
            for f in alone ? [parent] : Self.family(url) { try? FileManager.default.trashItem(at: f, resultingItemURL: nil) }
        } else {
            links.removeAll { $0 == url.path }; UserDefaults.standard.set(links, forKey: "links")
        }
        refresh()
    }

    /// All files and folders that belong to one database: they share its name.
    nonisolated static func family(_ url: URL) -> [URL] {
        let stem = url.deletingPathExtension().lastPathComponent
        let all = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        let ext = url.pathExtension.lowercased()
        if ext == "pgn" || ext == "chessaic" {
            let side = url.deletingPathExtension().appendingPathExtension("html"); var dir: ObjCBool = false
            return FileManager.default.fileExists(atPath: side.path, isDirectory: &dir) && dir.boolValue ? [url, side] : [url]
        }
        return all.filter { f in
            guard f.deletingPathExtension().lastPathComponent == stem, f.pathExtension.lowercased() != "pgn" else { return false }
            return (ext == "ctg") == ["ctg", "cto", "ctb"].contains(f.pathExtension.lowercased())
        }
    }

    // MARK: Install

    func install(_ urls: [URL], password: String? = nil) {
        guard job == nil, let first = urls.first else { return }
        let job = Job("Installing “\(first.deletingPathExtension().lastPathComponent)”")
        self.job = job
        Task.detached(priority: .userInitiated) {
            var problem: String?, needsPassword: URL?, foreign: [URL] = [], count = 0
            for u in urls {
                do { count += try Installer(job: job, password: password).install(u, foreign: &foreign) }
                catch is CancellationError {}
                catch is CBVArchive.WrongPassword { needsPassword = u }
                catch { problem = error.localizedDescription }
            }
            await MainActor.run { [count, problem, needsPassword, foreign] in
                self.job = nil
                self.refresh()
                if let needsPassword { self.passwordFor = needsPassword }
                else if !foreign.isEmpty { self.runInWhisky(foreign[0]) }
                else if let problem { self.error = problem }
                else if count == 0, !job.cancelled { self.error = "No ChessBase database, book or installer was found there." }
            }
        }
    }

    /// Windows programs that are not ChessBase media installers run in Whisky.
    func runInWhisky(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.franke.Whisky") else {
            error = "“\(url.lastPathComponent)” is a Windows program, not a ChessBase media installer. Install Whisky to run it on this Mac."
            return
        }
        let a = NSAlert()
        a.messageText = "Run “\(url.lastPathComponent)” in Whisky?"
        a.informativeText = "It is a Windows program and holds no files this app can unpack. Run it only if you trust where it came from. When it has finished, choose Purchased Data."
        a.addButton(withTitle: "Run in Whisky"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    }

    /// Lists databases that ChessBase programs installed inside Whisky bottles.
    func addFromWhisky() {
        let bottles = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/com.franke.Whisky/Bottles")
        Task.detached {
            var found: [URL] = []
            for b in (try? FileManager.default.contentsOfDirectory(at: bottles, includingPropertiesForKeys: nil)) ?? [] {
                let users = b.appendingPathComponent("drive_c/users")
                for u in (try? FileManager.default.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
                    found += Self.scan(u.appendingPathComponent("Documents/ChessBase"))
                }
            }
            await MainActor.run { [found] in
                if found.isEmpty { self.error = "No ChessBase databases were found in Whisky." }
                found.forEach(self.link)
            }
        }
    }
}

/// Brings a DVD, disc image, installer, archive or loose database into the library.
struct Installer {
    let job: Library.Job, password: String?
    private var fm: FileManager { .default }

    /// Returns how many databases or books were added. Windows programs it cannot unpack go to `foreign`.
    func install(_ url: URL, foreign: inout [URL]) throws -> Int {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { throw CBError("“\(url.lastPathComponent)” is not there any more.") }
        if isDir.boolValue { return try folder(url, foreign: &foreign) }
        switch url.pathExtension.lowercased() {
        case "iso", "img", "dmg", "cdr", "udf": return try image(url, foreign: &foreign)
        case "exe":
            guard let x = NSISInstaller(url) else { foreign.append(url); return 0 }
            return try staged(url) { dir in _ = try x.extract(to: dir) { step($0, $1) } }
        case "msi": foreign.append(url); return 0
        case "cbv", "cbz": return try staged(url) { dir in _ = try CBVArchive.extract(url, to: dir, password: password) { _ = step($0, "") } }
        case "cbh", "pgn", "chessaic", "ctg": return try copy(url)
        case "cbf", "cbone", "cbcloud": throw CBError("The “.\(url.pathExtension)” format is not supported yet.")
        default: throw CBError("“\(url.lastPathComponent)” is not a ChessBase file.")
        }
    }

    private func step(_ f: Double, _ name: String) -> Bool {
        DispatchQueue.main.async { job.fraction = f; job.detail = name }
        return !job.cancelled
    }

    private func target(_ name: String) -> URL {
        var u = Library.installed.appendingPathComponent(name), n = 2
        while fm.fileExists(atPath: u.path) { u = Library.installed.appendingPathComponent("\(name) \(n)"); n += 1 }
        return u
    }

    /// Unpacks next to the library first, so that a failed or cancelled job leaves nothing behind.
    private func staged(_ url: URL, _ unpack: (URL) throws -> Void) throws -> Int {
        let tmp = Library.folder.appendingPathComponent("Installing-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try unpack(tmp)
        let found = Library.scan(tmp)
        guard let first = found.first else { throw CBError("“\(url.lastPathComponent)” holds no ChessBase database.") }
        try fm.moveItem(at: tmp, to: target(first.deletingPathExtension().lastPathComponent))
        return found.count
    }

    private func copy(_ db: URL) throws -> Int {
        let files = Library.family(db)
        if files.count == 1, ["pgn", "chessaic"].contains(db.pathExtension.lowercased()) {
            var to = Library.installed.appendingPathComponent(db.lastPathComponent)
            if fm.fileExists(atPath: to.path) { to = target(db.deletingPathExtension().lastPathComponent).appendingPathExtension("pgn") }
            try fm.copyItem(at: db, to: to)
            return 1
        }
        return try staged(db) { tmp in
            for (i, f) in files.enumerated() {
                guard step(Double(i) / Double(files.count), f.lastPathComponent) else { throw CancellationError() }
                try copyTree(f, tmp.appendingPathComponent(f.lastPathComponent), Double(i) / Double(files.count), 1 / Double(files.count))
            }
        }
    }
    private func copyTree(_ f: URL, _ to: URL, _ base: Double, _ share: Double) throws {
        guard let kids = try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil) else { try fm.copyItem(at: f, to: to); return }
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        for (i, k) in kids.enumerated() {
            guard step(base + share * Double(i) / Double(kids.count), k.lastPathComponent) else { throw CancellationError() }
            try copyTree(k, to.appendingPathComponent(k.lastPathComponent), base + share * Double(i) / Double(kids.count), share / Double(kids.count))
        }
    }

    private func folder(_ dir: URL, foreign: inout [URL]) throws -> Int {
        let dbs = Library.scan(dir)
        var n = 0
        if !dbs.isEmpty { for d in dbs { n += try copy(d) }; return n }
        // No loose databases: look for archives and installers.
        let all = (fm.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }) ?? []
        for u in all where ["cbv", "cbz"].contains(u.pathExtension.lowercased()) { n += try install(u, foreign: &foreign) }
        for u in all where n == 0 && u.pathExtension.lowercased() == "exe" {
            if NSISInstaller(u) != nil { n += try install(u, foreign: &foreign) } else if u.lastPathComponent.lowercased().contains("setup") { foreign.append(u) }
        }
        return n
    }

    private func image(_ url: URL, foreign: inout [URL]) throws -> Int {
        let mount = fm.temporaryDirectory.appendingPathComponent("ria-dvd-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, url.path]) else {
            try? fm.removeItem(at: mount)
            throw CBError("The disc image “\(url.lastPathComponent)” could not be opened.")
        }
        var inside: [URL] = []
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]); try? fm.removeItem(at: mount) }
        let n = try folder(mount, foreign: &inside)
        // The image is closed again when this returns, so its programs cannot run from there.
        if n == 0, let f = inside.first { throw CBError("The disc holds only the Windows program “\(f.lastPathComponent)”. Open the disc image in Finder and drop that file here to run it in Whisky.") }
        return n
    }
    private func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

/// One open database: the visible rows, their order and the filter.
/// Runs slow work off the main thread; stops with the task that asked for it and then gives nil.
@MainActor func work<T>(_ f: @escaping (@escaping () -> Bool) -> T) async -> T? {
    let t = DatabaseModel.Token()
    let r = await withTaskCancellationHandler { await Task.detached(priority: .userInitiated) { f { t.stop } }.value } onCancel: { t.stop = true }
    return Task.isCancelled ? nil : r
}

@MainActor @Observable final class DatabaseModel: Identifiable {
    let db: Database
    nonisolated let id: URL
    private(set) var rows: [Int] = []
    private(set) var busy = false
    var query = Query() { didSet { if query != oldValue { subset = nil; reload() } } }
    /// Only these games, each at the move that made it a hit; used by the indexes and reports.
    var subset: [(game: Int, node: Int)]? { didSet { if subset != nil || oldValue != nil { reload() } } }
    /// Games with a position like this one come first, the most alike on top.
    var like: Position? { didSet { if like != oldValue { reload() } } }
    @ObservationIgnored private var found: [Int: Int] = [:]
    @ObservationIgnored private var kept: [String: Any] = [:]
    var sort: (column: String, ascending: Bool) = ("", true) { didSet { reload() } }
    private var run = 0
    private(set) var videos: [URL] = []

    init(_ d: Database) {
        db = d; id = d.url
        findVideos(); reload()
    }
    func findVideos() {
        let media = id.deletingPathExtension().appendingPathExtension("html")
        let files = (try? FileManager.default.contentsOfDirectory(at: media, includingPropertiesForKeys: nil)) ?? []
        let mp4 = Set(files.filter { $0.pathExtension.lowercased() == "mp4" }.map { $0.deletingPathExtension().lastPathComponent })
        videos = files.filter { f in
            let e = f.pathExtension.lowercased()
            return ["mp4", "m4v", "mov"].contains(e) || e == "wmv" && !mp4.contains(f.deletingPathExtension().lastPathComponent)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    var title: String { db.name }
    var games: Int { rows.count }

    func reload() {
        run += 1
        let mine = run, q = query, db = db, (col, up) = sort, only = subset, like = like
        kept = [:]
        let token = Token(); current?.stop = true; current = token
        busy = true
        Task.detached(priority: .userInitiated) {
            var r = only.map { $0.map(\.game) } ?? (q.isEmpty ? Array(0..<db.count) : search(db, q) { token.stop })
            var at = Dictionary((only ?? []).map { ($0.game, $0.node) }) { a, _ in a }
            if let like {
                let fit = Set(r), s = similar(db, like, limit: 1000) { token.stop }.filter { fit.contains($0.game) }
                r = s.map(\.game); at = Dictionary(s.map { ($0.game, $0.node) }) { a, _ in a }
            }
            if !col.isEmpty {
                let keyed: [(Int, String, Int)] = parallel(r.count, cancelled: { token.stop }) { [r] k in
                    let h = db.header(r[k])
                    switch col {
                    case "Date": return (r[k], "", h.date)
                    case "White Elo": return (r[k], "", h.whiteElo)
                    case "Black Elo": return (r[k], "", h.blackElo)
                    case "Moves": return (r[k], "", h.moves)
                    case "Number": return (r[k], "", r[k])
                    case "Round": return (r[k], "", h.round * 100 + h.subround)
                    default: return (r[k], cell(h, col).lowercased(), 0)
                    }
                }
                r = keyed.sorted { a, b in
                    if (a.1, a.2) == (b.1, b.2) { return a.0 < b.0 }
                    return ((a.1, a.2) < (b.1, b.2)) == up
                }.map(\.0)
            }
            await MainActor.run { [r, at] in if self.run == mine { self.rows = r; self.found = at; self.busy = false } }
        }
    }
    /// Where the search hit: the move to show when the game opens.
    func node(_ i: Int) -> Int {
        if let n = found[i] { return n }
        guard query.needsGame, let g = try? db.game(i) else { return 0 }
        return query.find(g) ?? 0
    }
    /// Slow facts about the whole database, worked out once until it changes.
    func once<T>(_ name: String, _ f: @escaping (Database, @escaping () -> Bool) -> T) async -> T? {
        if let v = kept[name] as? T { return v }
        let db = db, mine = run
        guard let v = await work({ f(db, $0) }) else { return nil }
        if mine == run { kept[name] = v }
        return v
    }
    /// The index behind the Reference tab. It goes on being built when the board moves on.
    func positions() async -> Positions? {
        if let t = kept["positions"] as? Task<Positions?, Never> { return await t.value }
        let db = db, t = Task.detached(priority: .userInitiated) { Positions(db) }
        kept["positions"] = t
        return await t.value
    }
    final class Token: @unchecked Sendable { var stop = false }
    private var current: Token?

    func headers() async -> [Header] { let db = db, rows = rows; return await Task.detached { parallel(rows.count) { db.header(rows[$0]) } }.value }

    /// Appends games to a PGN database; other formats are read only.
    func append(_ games: [Game]) throws {
        guard let p = db as? PGNDatabase else { throw CBError("“\(title)” can only be read.") }
        try p.add(games)
        reload()
    }
}

func cell(_ h: Header, _ column: String) -> String {
    switch column {
    case "Number": return "\(h.id + 1)"
    case "White": return h.white
    case "Black": return h.black
    case "White Elo": return h.whiteElo == 0 ? "" : "\(h.whiteElo)"
    case "Black Elo": return h.blackElo == 0 ? "" : "\(h.blackElo)"
    case "Result": return h.isText ? "Text" : h.result == "1/2-1/2" ? "½-½" : h.result == "*" ? "" : h.result
    case "Moves": return h.moves == 0 ? "" : "\(h.moves)"
    case "ECO": return h.eco
    case "Event": return h.event
    case "Date": return h.dateText.split(separator: ".").reversed().joined(separator: ".")
    case "VCS": return (h.flags & 2 != 0 ? "V" : "") + (h.flags & 4 != 0 ? "C" : "") + (h.flags & 8 != 0 ? "S" : "")
    case "Round": return h.roundText
    case "Annotator": return h.annotator
    case "Medals": return String(repeating: "▌", count: min(medalList(h.medals).count, 8))
    default: return ""
    }
}
