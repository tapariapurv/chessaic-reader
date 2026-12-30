import CBCore
import SwiftUI

extension Library {
    /// Writes a changed copy of a database that can only be read, and shows it.
    func cleanCopy(_ db: Database, without: Set<Int> = [], names: [String: String] = [:]) {
        let p = NSSavePanel(); p.message = "“\(db.name)” can only be read, so the result becomes a new database."; p.nameFieldStringValue = "\(db.name) (clean).pgn"; p.directoryURL = Self.installed
        guard p.runModal() == .OK, let u = p.url else { return }
        let j = Job("Writing “\(u.deletingPathExtension().lastPathComponent)”"); job = j
        Task {
            let problem: String? = await Task.detached {
                do {
                    FileManager.default.createFile(atPath: u.path, contents: nil)
                    let f = try FileHandle(forWritingTo: u); defer { try? f.close() }
                    for k in stride(from: 0, to: db.count, by: 2000) {
                        if await j.cancelled { return nil }
                        let part: [String] = parallel(min(2000, db.count - k)) { n in
                            guard !without.contains(k + n), !db.header(k + n).isText, var g = try? db.game(k + n) else { return nil }
                            g.header.white = names[g.header.white] ?? g.header.white; g.header.black = names[g.header.black] ?? g.header.black
                            return PGN.write(g) + "\n"
                        }
                        try f.write(contentsOf: Data(part.joined().utf8))
                        await MainActor.run { j.fraction = Double(k) / Double(max(1, db.count)) }
                    }
                    return nil
                } catch { return error.localizedDescription }
            }.value
            job = nil
            if j.cancelled { try? FileManager.default.removeItem(at: u) } else if let problem { error = problem } else { link(u); show = u }
        }
    }
    /// Copies the file, makes the change, and says where the copy is.
    func change(_ m: DatabaseModel, _ f: (PGNDatabase) throws -> Void) -> URL? {
        guard let p = m.db as? PGNDatabase else { return nil }
        do { let b = try p.backup(); try f(p); m.reload(); return b } catch { self.error = error.localizedDescription; return nil }
    }
}
private struct Done: View {
    let text: String, copy: URL
    var body: some View { HStack { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cbGreen); Text(text); Button("Show the Old Copy") { NSWorkspace.shared.activateFileViewerSelecting([copy]) }.buttonStyle(.link) }.padding(.bottom, 12) }
}

struct DuplicatesView: View {
    let model: DatabaseModel
    @State private var groups: [[Int]]?
    @State private var keep: [Int: Int] = [:]      // group → the game to keep, or -1 for all
    @State private var done: (String, URL)?
    private var going: Set<Int> { Set((groups ?? []).enumerated().flatMap { g, l in let k = keep[g] ?? l[0]; return k < 0 ? [] : l.filter { $0 != k } }) }
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: "Duplicate Games", detail: groups.map { $0.isEmpty ? "No game is in “\(model.title)” twice." : "\($0.count.formatted()) \($0.count == 1 ? "game" : "games") in “\(model.title)” \($0.count == 1 ? "is" : "are") there more than once" } ?? model.title) {
                Button(model.db is PGNDatabase ? "Delete \(going.count) Copies" : "Save a Clean Database…") {
                    let l = going
                    if model.db is PGNDatabase { if let u = Library.shared.change(model, { try $0.delete(l) }) { done = ("\(l.count) copies deleted.", u); groups = nil } } else { Library.shared.cleanCopy(model.db, without: l) }
                }.buttonStyle(.borderedProminent).disabled(going.isEmpty)
            }
            if let done { Done(text: done.0, copy: done.1) }
            if let groups {
                List(groups.indices, id: \.self) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(groups[g], id: \.self) { i in
                            let h = model.db.header(i), kept = (keep[g] ?? groups[g][0]) == i || keep[g] == -1
                            HStack(spacing: 10) {
                                Button { keep[g] = i } label: { Image(systemName: kept ? "checkmark.circle.fill" : "trash.circle").font(.system(size: 16)).foregroundStyle(kept ? Color.cbGreen : .cbRed) }.buttonStyle(.plain).help(kept ? "Stays" : "Keep this one instead").accessibilityLabel(kept ? "Stays" : "Keep this one instead")
                                Text(gameTitle(h)).fontWeight(kept ? .medium : .regular).foregroundStyle(kept ? .primary : .secondary); Text(h.event).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(); if !h.annotator.isEmpty { Text(h.annotator).foregroundStyle(.secondary) }; Text("\(h.moves) moves").monospacedDigit().foregroundStyle(.secondary); Text(h.dateText).monospacedDigit(); Text(h.result).frame(width: 34)
                                Button("Open") { Go.board(model.id, i) }.controlSize(.small)
                            }
                        }
                        if keep[g] == -1 { Button("Keep only the best copy") { keep[g] = nil }.buttonStyle(.link).controlSize(.small) } else { Button("Keep all of these") { keep[g] = -1 }.buttonStyle(.link).controlSize(.small) }
                    }.padding(.vertical, 6)
                }.scrollContentBackground(.hidden)
            } else { Waiting(text: "Comparing the games…") }
        }.task(id: groups == nil) { if groups == nil { let db = model.db; if let r = await work({ duplicates(db, cancelled: $0) }) { groups = r; keep = [:] } } }
    }
}

struct NamesView: View {
    let model: DatabaseModel
    @State private var fixes: [NameFix]?
    @State private var on: Set<String> = []
    @State private var done: (String, URL)?
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: "Player Names", detail: fixes.map { $0.isEmpty ? "All names in “\(model.title)” look right." : "\($0.count) names seem to be written in more than one way" } ?? model.title) {
                Button(model.db is PGNDatabase ? "Correct \(on.count) Names" : "Save a Corrected Database…") {
                    let m = Dictionary((fixes ?? []).filter { on.contains($0.from) }.map { ($0.from, $0.to) }) { a, _ in a }
                    if model.db is PGNDatabase { if let u = Library.shared.change(model, { try $0.rename(m) }) { done = ("\(m.count) names corrected.", u); fixes = nil } } else { Library.shared.cleanCopy(model.db, names: m) }
                }.buttonStyle(.borderedProminent).disabled(on.isEmpty)
            }
            if let done { Done(text: done.0, copy: done.1) }
            if let fixes {
                List(fixes) { f in
                    Toggle(isOn: Binding { on.contains(f.from) } set: { if $0 { on.insert(f.from) } else { on.remove(f.from) } }) {
                        HStack { Text(f.from).foregroundStyle(.secondary); Image(systemName: "arrow.right").font(.caption); Text(f.to).fontWeight(.medium); Spacer(); if !f.sure { Text("Please check").font(.caption).foregroundStyle(Color.cbGold) }; Text(f.why).foregroundStyle(.secondary); Text(f.games == 1 ? "1 game" : "\(f.games) games").monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing) }
                    }.padding(.vertical, 3)
                }.scrollContentBackground(.hidden)
            } else { Waiting(text: "Reading the names…") }
        }.task(id: fixes == nil) { if fixes == nil { let h = await model.headers(); if let r = await work({ _ in nameFixes(h) }) { fixes = r; on = Set(r.filter(\.sure).map(\.from)) } } }
    }
}
