import SwiftUI
import CBCore

/// The Online Database: games of The Week in Chess, fetched issue by issue from the project's own site, and any PGN, ZIP or 7z the reader downloaded.
@MainActor @Observable final class OnlineDatabase {
    static let shared = OnlineDatabase()
    static let file = Library.installed.appendingPathComponent("Online Database.chessaic")
    nonisolated static let site = URL(string: "https://theweekinchess.com/")!
    private(set) var count = 0
    private(set) var newest = ""
    private(set) var bytes = 0
    private(set) var progress: Double?
    private(set) var said = ""
    private var issues: [Int] = []
    private var work: Task<Void, Never>?
    var auto = !UserDefaults.standard.bool(forKey: "onlineManual") { didSet { UserDefaults.standard.set(!auto, forKey: "onlineManual") } }

    func look() async {
        let u = Self.file
        guard let f = await Task.detached(operation: { try? GamesFile(u) }).value else { count = 0; return }
        let day = await Task.detached { f.newest }.value
        var h = Header(); h.date = day; count = f.count; newest = h.dateText; issues = f.issues; bytes = f.size
    }
    /// Once a day, quietly, for readers who have the database and did not turn this off.
    func daily() async {
        guard auto, FileManager.default.fileExists(atPath: Self.file.path), Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "onlineAt") > 86400 else { return }
        await look(); get(weeks: nil); await work?.value; said = ""
    }
    func stop() { work?.cancel() }

    /// The issues of the last `weeks`, or, without a number, only those that came out since the last time.
    func get(weeks: Int?) {
        let have = Set(issues)
        run { feed, step in
            let page = String(decoding: try await Self.data("twic"), as: UTF8.self)
            guard let last = page.matches(of: #/twic(\d+)g\.zip/#).compactMap({ Int($0.1) }).max() else { throw CBError("The Week in Chess has changed its page. Look for a new version of this app.") }
            let from = weeks.map { last - $0 + 1 } ?? (max(have.max() ?? 0, last - 26) + 1), list = stride(from: last, through: max(from, 920), by: -1).filter { !have.contains($0) }
            for (i, n) in list.enumerated() {   // one file at a time, so that the site is not pressed
                try Task.checkCancellation(); await step(Double(i) / Double(list.count))
                let zip = feed.dir.appendingPathComponent("\(n).zip")
                do { try await Self.data("zips/twic\(n)g.zip").write(to: zip) } catch let e as CBError where e.message == "404" { continue }
                try feed.read(zip, issue: n); try feed.writer.finish(issue: n); try? FileManager.default.removeItem(at: zip)
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "onlineAt")
        }
    }
    func add(_ file: URL) { run { feed, step in try feed.read(file) { p in Task { await step(p) } } } }

    private func run(_ f: @escaping @Sendable (Feed, @escaping @Sendable (Double) async -> Void) async throws -> Void) {
        guard progress == nil else { return }
        progress = 0; said = ""; let to = Self.file
        work = Task {
            let t = Task.detached { () -> (Int, String?) in
                do {
                    try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let feed = try Feed(to); defer { try? FileManager.default.removeItem(at: feed.dir) }
                    do { try await f(feed) { p in await MainActor.run { if OnlineDatabase.shared.progress != nil { OnlineDatabase.shared.progress = p } } } } catch is CancellationError { return (feed.new, "Stopped. The games that had arrived are kept.") } catch { return (feed.new, error.localizedDescription) }
                    return (feed.new, nil)
                } catch { return (0, error.localizedDescription) }
            }
            let (n, problem) = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
            said = problem ?? (n > 0 ? "\(n.formatted()) games were added." : "You already have the newest games.")
            progress = nil
            if n > 0 { Library.shared.forget(to); Library.shared.refresh() }
            await look()
        }
    }
    nonisolated private static func data(_ path: String) async throws -> Data {
        let (d, r): (Data, URLResponse)
        do { (d, r) = try await URLSession.shared.data(from: site.appendingPathComponent(path)) } catch { try Task.checkCancellation(); throw CBError("The Week in Chess does not answer. What has arrived is kept; try again later.") }
        let s = (r as? HTTPURLResponse)?.statusCode ?? 0
        if s == 404 { throw CBError("404") }
        guard s == 200 else { throw CBError("The Week in Chess does not answer. What has arrived is kept; try again later.") }
        return d
    }

    /// Cuts games into parts of about 8 MB, always between two games, and adds them. The system's own tar opens ZIP and 7z files.
    final class Feed: @unchecked Sendable {
        let writer: GamesWriter, dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); var new = 0
        init(_ to: URL) throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); writer = try GamesWriter(to) }
        func read(_ file: URL, issue: Int = 0, step: (Double) -> Void = { _ in }) throws {
            var from: FileHandle, tar: Process?
            let plain = file.pathExtension.lowercased() == "pgn", all = Double((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 1)
            if plain { from = try FileHandle(forReadingFrom: file) } else {
                let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); p.arguments = ["-xOf", file.path]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
                try p.run(); tar = p; from = out.fileHandleForReading
            }
            defer { if tar?.isRunning == true { tar?.terminate() }; try? from.close() }
            var held = Data(), got = 0.0, mark = Data("\n[Event ".utf8); mark.reserveCapacity(16)
            func put(_ d: Data) throws {
                guard !d.isEmpty else { return }; let f = dir.appendingPathComponent("part.pgn"); try d.write(to: f); new += try writer.add(f, issue: issue)
            }
            while true {
                try Task.checkCancellation()
                let more = try autoreleasepool { try from.read(upToCount: 1 << 20) ?? Data() }; if more.isEmpty { break }
                held.append(more); got += Double(more.count); guard held.count >= 8 << 20 else { continue }
                guard let cut = held.range(of: mark, options: .backwards)?.lowerBound else { if held.count > 64 << 20 { throw CBError("This file does not look like a list of games.") }; continue }
                try put(Data(held[held.startIndex...cut])); held = Data(held[(cut + 1)...]); if plain { step(got / all) }
            }
            try put(held)
            if let tar { tar.waitUntilExit(); if tar.terminationStatus != 0 { throw CBError("This file could not be unpacked. Open it in the Finder first, then add the PGN file.") } }
        }
    }
}

struct OnlineDatabaseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var db = OnlineDatabase.shared
    private let sizes = [("The last year", 52, "About 500,000 games, 350 MB"), ("The last 3 years", 156, "About 1.5 million games, 1 GB"), ("Everything since 2012", 800, "About 4 million games, 3 GB")]
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section { Text("Tournament games from all over the world, as your own database. The Reference tab, the opening reports and the search use it at once, also without the internet.").foregroundStyle(.secondary) }
                if db.count > 0 {
                    LabeledContent { if db.progress == nil { Button("Get New Games") { db.get(weeks: nil) } } } label: { Text("\(db.count.formatted()) games"); Text("\(Int64(db.bytes).formatted(.byteCount(style: .file))), newest game \(db.newest)") }
                    Toggle("Add the new games of each week by itself", isOn: $db.auto)
                }
                if let p = db.progress {
                    LabeledContent { Button("Stop") { db.stop() } } label: { Text("Adding games…"); Text("You can go on working, or stop at any time and continue later."); ProgressView(value: p) }
                } else {
                    ForEach(sizes, id: \.1) { s in LabeledContent { Button("Download") { db.get(weeks: s.1) } } label: { Text(s.0); Text(s.2) } }
                    LabeledContent { Link("Open the Website", destination: URL(string: "https://lumbrasgigabase.com/en/download-area-en/")!); Button("Add…") { choose() } } label: { Text("A file you downloaded"); Text("PGN, ZIP or 7z, for example from Lumbra’s Gigabase") }
                }
                if !db.said.isEmpty { Text(db.said) }
                Section { Text("The games come from [The Week in Chess](https://theweekinchess.com/) by Mark Crowther, free for everyone. Please support his work.").font(.callout).foregroundStyle(.secondary) }
            }.formStyle(.grouped)
            HStack { Link("Show me how", destination: Cloud.guide.deletingLastPathComponent().appendingPathComponent("online-database.html")); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(20)
        }.frame(width: 560).fixedSize(horizontal: false, vertical: true).task { await db.look() }
    }
    private func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = ["pgn", "zip", "7z"].compactMap { .init(filenameExtension: $0) }
        if p.runModal() == .OK, let u = p.url { db.add(u) }
    }
}
