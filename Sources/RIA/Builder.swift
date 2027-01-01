import SwiftUI
import CBCore
import UniformTypeIdentifiers

// Making databases: from chosen games, with own texts and films, up to a finished disc.

extension Library {
    /// A free place among the databases of this app.
    static func free(_ name: String) -> URL {
        var u = installed.appendingPathComponent(fileName(name) + ".pgn"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = installed.appendingPathComponent("\(fileName(name)) \(n).pgn"); n += 1 }
        return u
    }
    private func begin(_ title: String, _ work: @escaping (Job, (Double) -> Bool) throws -> Void, done: @escaping () -> Void) {
        guard job == nil else { error = "Wait until “\(job!.title)” is done."; return }
        let j = Job(title); job = j
        Task.detached(priority: .userInitiated) {
            var bad: String?
            do { try work(j) { f in DispatchQueue.main.async { j.fraction = f }; return !j.cancelled } } catch is CancellationError { bad = "" } catch { bad = error.localizedDescription }
            await MainActor.run { [bad] in self.job = nil; if let bad { if !bad.isEmpty { self.error = bad } } else { done() } }
        }
    }
    func build(_ r: Recipe) {
        let to = Self.free(r.title)
        begin("Building “\(r.title)”") { _, step in
            do { _ = try CBCore.build(r, to: to, step: step) } catch { try? FileManager.default.removeItem(at: to); throw error }
        } done: { self.refresh(); self.show = to; Go.list(to) }
    }
    /// A disc image that Finder can burn, or a plain folder.
    func disc(_ m: DatabaseModel, image: Bool) {
        let p = NSSavePanel(); p.message = image ? "Save the DVD as a disc image. To burn it, open Finder, select the image and choose File, Burn Disc Image." : "Save everything that belongs on the DVD in a folder"
        p.nameFieldStringValue = fileName(m.title) + (image ? ".iso" : " DVD"); if image, let t = UTType(filenameExtension: "iso") { p.allowedContentTypes = [t] }
        guard p.runModal() == .OK, let to = p.url else { return }
        let db = m.db, name = m.title, films = m.side
        begin("Making the DVD “\(name)”") { j, step in
            let fm = FileManager.default, tmp = to.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)"); defer { try? fm.removeItem(at: tmp) }
            try writeDisc(db, name: name, to: tmp) { step($0 * 0.5) }
            if fm.fileExists(atPath: films.path) { DispatchQueue.main.async { j.detail = "Videos and pictures" }; try fm.copyItem(at: films, to: tmp.appendingPathComponent(fileName(name) + ".html")) }
            guard step(0.7) else { throw CancellationError() }
            var made = tmp
            if image {
                made = to.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).iso")
                DispatchQueue.main.async { j.detail = "Disc image" }
                let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); t.arguments = ["makehybrid", "-iso", "-joliet", "-udf", "-default-volume-name", String(fileName(name).prefix(16)), "-o", made.path, tmp.path]
                t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice; try t.run(); t.waitUntilExit()
                guard t.terminationStatus == 0 else { try? fm.removeItem(at: made); throw CBError("The disc image could not be made. Is there enough free space?") }
            }
            if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: made) } else { try fm.moveItem(at: made, to: to) }
        } done: { NSWorkspace.shared.activateFileViewerSelecting([to]) }
    }
}

extension DatabaseModel {
    /// The folder beside the database that holds its films.
    var side: URL { id.deletingPathExtension().appendingPathExtension("html") }
    var writable: Bool { db is PGNDatabase }
    func save(_ t: GuidingText, at i: Int?) { do { try (db as? PGNDatabase)?.save(t, at: i); reload() } catch { Library.shared.error = error.localizedDescription } }
    private func pick(_ types: [String], _ say: String) -> [URL] {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.message = say; p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        return p.runModal() == .OK ? p.urls : []
    }
    func addPages() {
        do { for u in pick(GuidingText.kinds, "Choose text files or web pages") { try (db as? PGNDatabase)?.save(GuidingText(file: u), at: nil) } } catch { Library.shared.error = error.localizedDescription }
        reload()
    }
    func addFilms() {
        let l = pick(["mp4", "m4v", "mov"], "Choose videos. They are copied beside the database."), fm = FileManager.default; if l.isEmpty { return }
        let side = side
        Task.detached {
            var bad: String?
            do { try fm.createDirectory(at: side, withIntermediateDirectories: true); for u in l { let to = side.appendingPathComponent(u.lastPathComponent); if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: u, to: to) } } } catch { bad = error.localizedDescription }
            await MainActor.run { [bad] in self.findVideos(); if let bad { Library.shared.error = bad } }
        }
    }
}

/// Writes or edits one text of a database.
struct TextDraft: Identifiable { let id = UUID(); var at: Int?, text = GuidingText() }
struct DraftSheet: View {
    let model: DatabaseModel
    @State var draft: TextDraft
    @State private var look = false
    @Environment(\.dismiss) private var dismiss
    private func add(_ s: String) { let b = draft.text.body; draft.text.body = b + (b.isEmpty || b.hasSuffix("\n") ? "" : "\n") + s }
    private func link(_ t: String, _ to: String) {
        let file = to.hasPrefix("video:") ? String(to.dropFirst(6)).removingPercentEncoding : nil
        add(draft.text.isHTML ? "<p><a href=\"\(file.map(videoLink) ?? to)\">\(t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</a></p>" : "[\(t.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")"))](\(to))")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Title", text: $draft.text.title, prompt: Text("Title")).textFieldStyle(.plain).font(.system(size: 22, weight: .bold))
            HStack {
                Picker("View", selection: $look) { Text("Write").tag(false); Text("Preview").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("Format", selection: $draft.text.isHTML) { Text("Text").tag(false); Text("HTML").tag(true) }.labelsHidden().fixedSize()
                Spacer()
                if !look { ForEach([("Heading", "# Heading", "<h2>Heading</h2>"), ("List", "- First\n- Second", "<ul><li>First</li><li>Second</li></ul>"), ("Bold", "**bold**", "<b>bold</b>")], id: \.0) { b in Button(b.0) { add(draft.text.isHTML ? b.2 : b.1) } }
                    LinkButton(title: "Link to Video", items: { model.videos.map { ($0.deletingPathExtension().lastPathComponent, "video:" + ($0.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) } }, pick: link)
                    LinkButton(title: "Link to Game", items: { gameLinks(model.db) }, pick: link) }
            }
            Group {
                if look { GuideView(text: draft.text, folder: model.id.deletingLastPathComponent()) { _ in } }
                else { TextEditor(text: $draft.text.body).font(.system(size: 14, design: draft.text.isHTML ? .monospaced : .default)).scrollContentBackground(.hidden).padding(10) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.cbPaper, in: .rect(cornerRadius: 14)).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.cbLine).allowsHitTesting(false) }
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { model.save(draft.text, at: draft.at); dismiss() }.keyboardShortcut("s").buttonStyle(.borderedProminent).disabled(draft.text.title.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding(22).frame(minWidth: 640, idealWidth: 720, minHeight: 480, idealHeight: 560)
    }
}

/// A new database from the games of others.
struct BuilderSheet: View {
    @State private var r = Recipe()
    @State private var extra: [URL] = []
    @State private var player = ""
    @Environment(\.dismiss) private var dismiss
    private var files: [URL] { [Library.myGames] + Library.shared.databases + extra }
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Database") {
                    TextField("Name", text: $r.title, prompt: Text("My Best Games"))
                    TextField("Introduction", text: $r.about, prompt: Text("Shown on the cover page. # makes a heading, ** makes bold."), axis: .vertical).lineLimit(3...6)
                }
                Section("Games from") {
                    ForEach(files, id: \.self) { u in
                        Toggle(u.deletingPathExtension().lastPathComponent, isOn: Binding { r.sources.contains(u) } set: { on in if on { r.sources.append(u) } else { r.sources.removeAll { $0 == u } } })
                    }
                    Button("Add Files…") { let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = ["pgn", "cbh"].compactMap { UTType(filenameExtension: $0) }; if p.runModal() == .OK { let l = p.urls.filter { !files.contains($0) }; extra += l; r.sources += l } }
                }
                Section("Only these games") {
                    TextField("Player", text: $player, prompt: Text("Anyone"))
                    LabeledContent("Opening code") { HStack { TextField("From", text: $r.query.ecoFrom, prompt: Text("A00")); Text("to"); TextField("To", text: $r.query.ecoTo, prompt: Text("E99")) }.labelsHidden() }
                    LabeledContent("Years") { HStack { TextField("From", value: $r.query.yearFrom, format: .number.grouping(.never)); Text("to"); TextField("To", value: $r.query.yearTo, format: .number.grouping(.never)) }.labelsHidden() }
                    TextField("Rated at least", value: $r.query.eloMin, format: .number.grouping(.never))
                    TextField("Keep only the strongest (0 keeps all)", value: $r.best, format: .number.grouping(.never))
                    Toggle("Leave out doubles", isOn: $r.unique)
                }
                Section("Order") {
                    Picker("Sort by", selection: $r.order) { Text("Opening").tag("opening"); Text("Date").tag("date"); Text("Player").tag("player"); Text("Rating").tag("rating"); Text("As found").tag("") }
                    Toggle("Contents page with links to every game", isOn: $r.contents)
                }
            }.formStyle(.grouped)
            HStack {
                Text(r.sources.isEmpty ? "Without a source you get an empty database to fill yourself." : "").font(.system(size: 12)).foregroundStyle(.secondary); Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Build") { r.query.white = player.trimmingCharacters(in: .whitespaces); Library.shared.build(r); dismiss() }.keyboardShortcut(.defaultAction).disabled(r.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(16)
        }.frame(width: 560, height: 640)
    }
}
