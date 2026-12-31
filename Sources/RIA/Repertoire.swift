import CBCore
import SwiftUI

/// The user's own openings: one ordinary PGN database per side, one game per opening.
@MainActor enum Repertoires {
    static func url(_ black: Bool) -> URL { Library.installed.appendingPathComponent("\(black ? "Black" : "White") Repertoire.pgn") }
    static func model(_ black: Bool) -> DatabaseModel? {
        let u = url(black)
        if !FileManager.default.fileExists(atPath: u.path) { try? Data().write(to: u); Library.shared.refresh() }
        return Library.shared.model(u)
    }
    /// Each game joins the chapter of its opening. `plies` leaves the rest of a game out.
    static func add(_ games: [Game], black: Bool, plies: Int = .max) {
        guard let m = model(black), let db = m.db as? PGNDatabase, !games.isEmpty else { return }
        var chapters: [String: (index: Int?, game: Game)] = [:]
        for i in 0..<db.count { if let g = try? db.game(i), chapters[g.header.white] == nil { chapters[g.header.white] = (i, g) } }
        var changed: Set<String> = []
        for g in games where g.nodes.count > 1 {
            var name = String((Openings.classify(g)?.name ?? "Other Lines").prefix { $0 != ":" && $0 != "," }), n = 1
            let first = name, note = plies < .max && !g.header.white.isEmpty ? g.header.title : nil
            while true {
                var c = chapters[name] ?? (nil, Game())
                if c.index == nil && c.game.nodes.count == 1 { c.game.start = g.start; c.game.header.white = name; c.game.header.event = "\(black ? "Black" : "White") Repertoire" }
                if c.game.merge(g, comment: note, plies: plies) { chapters[name] = c; changed.insert(name); break }
                n += 1; name = "\(first) \(n)"   // starts from another position
            }
        }
        do {
            for n in changed { if let i = chapters[n]!.index { try db.save(chapters[n]!.game, at: i) } }
            try db.add(changed.sorted().compactMap { chapters[$0]!.index == nil ? chapters[$0]!.game : nil })
            m.reload(); Go.report(.repertoire(black: black))
        } catch { Library.shared.error = error.localizedDescription }
    }

    private static let file = Library.folder.appendingPathComponent("Repertoire Training.json")
    static var memory: [String: Repertoire.Memory] = (try? JSONDecoder().decode([String: Repertoire.Memory].self, from: Data(contentsOf: file))) ?? [:] {
        didSet { do { try JSONEncoder().encode(memory).write(to: file, options: .atomic) } catch { Library.shared.error = "The training result could not be saved. \(error.localizedDescription)" } }
    }
}

/// Asks for the moves of a repertoire, one line after another.
@MainActor @Observable final class Trainer {
    enum Phase { case ask, wrong, right, done }
    let game: Game, black: Bool
    private let cards: [String: Repertoire.Card]
    private(set) var queue: [String]
    private(set) var position: Position
    private(set) var node = 0
    private(set) var phase = Phase.ask
    private(set) var last: Move?
    private(set) var said = ""
    private(set) var asked = 0
    private(set) var right = 0
    let total: Int
    @ObservationIgnored private var missed: Set<String> = []
    @ObservationIgnored private var run = 0
    init(_ g: Game, black: Bool, cards all: [Repertoire.Card], only: [Repertoire.Card]) {
        game = g; self.black = black; position = g.start; total = only.count
        cards = Dictionary(all.map { ($0.id, $0) }) { a, _ in a }; queue = only.map(\.id); next()
    }
    var card: Repertoire.Card? { queue.first.flatMap { cards[$0] } }
    private func next() {
        guard let c = card else { phase = .done; return }
        show(c.node, c.position); phase = .ask; said = ""
    }
    private func show(_ n: Int, _ p: Position) { node = n; position = p; last = n > 0 ? game.nodes[n].move : nil }
    func play(_ from: Int, _ to: Int) {
        guard phase == .ask || phase == .wrong, let c = card else { return }
        guard let m = c.answers.first(where: { Int($0.from) == from && Int($0.to) == to }) else {
            if let m = position.legalMoves(from: from).first(where: { Int($0.to) == to }), phase == .ask { miss("\(position.san(m)) is not your move here. ") }
            return
        }
        queue.removeFirst()
        if missed.remove(c.id) != nil { queue.append(c.id) }                  // asked again at the end
        else { asked += 1; if !again.contains(c.id) { right += 1; Repertoires.memory[c.id] = Repertoire.answer(Repertoires.memory[c.id], right: true) } }
        said = (phase == .wrong ? "" : "Right. ") + position.san(m)
        phase = .right
        let n = game.nodes[node].children.first { game.nodes[$0].move == m }
        position = position.after(m); last = m; if let n { node = n }
        // The reply that leads to the next question, or a new line
        var reply: (Int, Position)?
        if let n { for c in game.nodes[n].children { let q = position.after(game.nodes[c].move); if let i = queue.firstIndex(of: Repertoire.id(q)), !again.contains(queue[i]) { reply = (c, q); queue.insert(queue.remove(at: i), at: 0); break } } }
        run += 1; let mine = run
        Task { try? await Task.sleep(for: .milliseconds(!note.isEmpty ? 2500 : reply == nil ? 900 : 450)); guard mine == run else { return }
            if let reply { show(reply.0, reply.1); phase = .ask; said = "" } else { next() } }
    }
    @ObservationIgnored private var again: Set<String> = []
    func reveal() { if phase == .ask { miss("") } }
    private func miss(_ t: String) {
        guard let c = card else { return }
        missed.insert(c.id); phase = .wrong
        if again.insert(c.id).inserted { Repertoires.memory[c.id] = Repertoire.answer(Repertoires.memory[c.id], right: false) }
        said = t + "Play " + c.answers.map { position.san($0) }.joined(separator: " or ") + "."
    }
    var hints: [Move] { phase == .wrong ? card?.answers ?? [] : [] }
    var note: String { game.nodes[node].notes.compactMap { if case .text(let t, _, _) = $0 { t } else { nil } }.joined(separator: " ") }
}

private struct TrainerBoard: NSViewRepresentable {
    let t: Trainer
    @AppStorage("board") var theme = "Wood"
    @AppStorage("pieces") var pieces = "Classic"
    @AppStorage("coordinates") var coordinates = true
    func makeNSView(context: Context) -> BoardNSView { BoardNSView() }
    func updateNSView(_ v: BoardNSView, context: Context) {
        v.position = t.position; v.turned = t.black; v.last = t.last; v.coordinates = coordinates; v.hints = t.hints; v.canMove = t.phase == .ask || t.phase == .wrong
        v.onMove = { t.play($0, $1) }
        _ = (theme, pieces); v.update()
    }
}

struct RepertoireView: View {
    struct Chapter: Identifiable { let id: Int, game: Game, cards: [Repertoire.Card] }
    @State var black: Bool
    @State private var chapters: [Chapter] = []
    @State private var pick: Int?
    @State private var trainer: Trainer?
    @State private var gaps: [Repertoire.Gap]?
    @State private var deleting: Chapter?
    @AppStorage("reference") private var reference = ""
    private var model: DatabaseModel? { Repertoires.model(black) }
    private var name: String { black ? "Black Repertoire" : "White Repertoire" }
    private var chapter: Chapter? { chapters.first { $0.id == pick } }
    /// The chapter picked, or all that begin at the start of a game, as one tree.
    private var tree: Game {
        if let chapter { return chapter.game }
        var g = Game(); for c in chapters where c.game.start == g.start { g.merge(c.game) }; return g
    }
    var body: some View {
        let tree = tree, cards = Repertoire(tree, black: black).cards, due = due(cards)
        VStack(spacing: 0) {
            ReportHeader(title: name, detail: chapters.isEmpty ? "Your own opening lines" : "\(chapters.count) opening\(chapters.count == 1 ? "" : "s"), \(cards.count) positions to know") {
                Picker("Side", selection: $black) { Text("White").tag(false); Text("Black").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Ready-Made…", systemImage: "books.vertical") { Go.report(.ready) }
                Button("Print…", systemImage: "printer") { printGames((chapter.map { [$0] } ?? chapters).map(\.game), title: name) }.disabled(chapters.isEmpty)
            }
            Divider()
            if chapters.isEmpty {
                ContentUnavailableView { Label("No Lines Yet", systemImage: "book.pages") } description: {
                    Text("Play your line on a board and choose Repertoire › Add Line in the Analysis tab, or pick games in a database and add their openings with a right click.")
                } actions: { Button("Ready-Made Repertoires") { Go.report(.ready) }; Button("New Board") { Go.new() }.buttonStyle(.borderedProminent) }.frame(maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 270); Divider()
                    if let trainer { training(trainer) } else { overview(tree, cards, due) }
                }
            }
        }
        .task(id: "\(black)\(model?.busy == true)") { load() }
        .onChange(of: black) { pick = nil; trainer = nil; gaps = nil }
        .onChange(of: pick) { trainer = nil }
        .task(id: "\(black)\(pick ?? -1)\(reference)\(chapters.map(\.game.nodes.count))") { await findGaps(tree) }
        .confirmationDialog("Delete “\(deleting?.game.header.white ?? "")” from your repertoire?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { c in
            Button("Delete", role: .destructive) { do { try (model?.db as? PGNDatabase)?.delete(c.id); pick = nil; model?.reload() } catch { Library.shared.error = error.localizedDescription } }
        } message: { _ in Text("All its lines are removed.") }
    }
    private func load() {
        guard let db = model?.db, model?.busy == false else { return }
        chapters = (0..<db.count).compactMap { guard let g = try? db.game($0) else { return nil }; return Chapter(id: $0, game: g, cards: Repertoire(g, black: black).cards) }.sorted { $0.game.header.white < $1.game.header.white }
        if chapter == nil { pick = nil }
    }
    private func due(_ c: [Repertoire.Card]) -> [Repertoire.Card] { let now = Date.now; return c.filter { (Repertoires.memory[$0.id]?.due ?? .distantPast) <= now } }
    private func known(_ c: [Repertoire.Card]) -> Int { c.count { (Repertoires.memory[$0.id]?.box ?? 0) >= 3 } }

    private var list: some View {
        List(selection: $pick) {
            row("All Openings", due: nil, nil).tag(Int?.none)
            Section("Openings") {
                ForEach(chapters) { c in
                    row(c.game.header.white.isEmpty ? "Untitled" : c.game.header.white, due: due(c.cards).count, Double(known(c.cards)) / Double(max(1, c.cards.count))).tag(Int?.some(c.id))
                        .contextMenu { Button("Open on Board") { open(c) }; Button("Print…") { printGames([c.game], title: name) }; Divider(); Button("Delete…", role: .destructive) { deleting = c } }
                }
            }
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
    }
    private func row(_ t: String, due: Int?, _ part: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(t).lineLimit(1).help(t); Spacer(); if let due, due > 0 { Text("\(due)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).help("\(due) positions to train now") } }
            if let part { ProgressView(value: part).controlSize(.mini).help("\(Int(part * 100)) % known well") }
        }.padding(.vertical, 4)
    }
    private func open(_ c: Chapter, at n: Int = 0) { if let u = model?.id { Go.board(u, c.id, at: n) } }

    private func overview(_ tree: Game, _ cards: [Repertoire.Card], _ due: [Repertoire.Card]) -> some View {
        let m = cards.compactMap { Repertoires.memory[$0.id] }, right = m.reduce(0) { $0 + $1.right }, all = m.reduce(right) { $0 + $1.wrong }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Text(chapter?.game.header.white ?? "All Openings").font(.title2.bold()).lineLimit(1); Spacer()
                    if let chapter { Button("Open on Board") { open(chapter) } }
                    if due.count < cards.count { Button("Train All") { train(tree, cards, cards) } }
                    Button(due.isEmpty ? "Nothing Due" : "Train \(due.count) Due") { train(tree, cards, due) }.buttonStyle(.borderedProminent).disabled(due.isEmpty)
                }
                HStack { Fact(value: "\(cards.count)", name: "Positions"); Fact(value: "\(due.count)", name: "Due now"); Fact(value: "\(known(cards))", name: "Known well"); Fact(value: all == 0 ? "–" : "\(right * 100 / all) %", name: "Right answers") }
                    .padding(16).background(Color.cbPaper, in: .rect(cornerRadius: 14))
                Card(title: "Replies you have no answer to", note: reference.isEmpty ? "" : "At least 10 % of the games") {
                    Picker("Compare with", selection: $reference) {
                        Text("Choose a database").tag(""); Divider()
                        ForEach(Library.shared.databases.filter { $0 != Repertoires.url(true) && $0 != Repertoires.url(false) }, id: \.path) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) }
                    }.fixedSize()
                    if reference.isEmpty { Text("Compared with a database of games, this shows what opponents often play that you have not prepared for.").foregroundStyle(.secondary) }
                    else if let gaps {
                        if gaps.isEmpty { Text("None found. Every common reply is covered as far as your lines go.").foregroundStyle(.secondary) }
                        ForEach(gaps.prefix(30)) { g in
                            let path = tree.path(to: g.node).map { tree.nodes[$0].move } 
                            Button { show(path) } label: {
                                HStack { Text(sanLine(path + [g.move], from: tree.start)).lineLimit(1).truncationMode(.head); Spacer(); Text("\(g.games) games, \(Int((g.share * 100).rounded())) %").monospacedDigit().foregroundStyle(.secondary).fixedSize() }.padding(.vertical, 4).contentShape(.rect)
                            }.buttonStyle(.plain).help("Open this position to add an answer")
                        }
                    } else { ProgressView().controlSize(.small) }
                }
            }.padding(24)
        }
    }
    /// The chapter that holds these moves, at the last of them.
    private func show(_ path: [Move]) {
        for c in chapters where pick == nil || c.id == pick {
            var n = 0; for m in path { guard let x = c.game.nodes[n].children.first(where: { c.game.nodes[$0].move == m }) else { n = -1; break }; n = x }
            if n >= 0 { open(c, at: n); return }
        }
    }
    private func findGaps(_ g: Game) async {
        gaps = nil
        guard !reference.isEmpty, g.nodes.count > 1, let m = Library.shared.databases.first(where: { $0.path == reference }).flatMap({ Library.shared.model($0) }), let x = await m.positions(), !Task.isCancelled else { return }
        let b = black; if let r = await work({ Repertoire.gaps(g, black: b, in: x, cancelled: $0) }), !Task.isCancelled { gaps = r }
    }
    private func train(_ g: Game, _ all: [Repertoire.Card], _ only: [Repertoire.Card]) { trainer = Trainer(g, black: black, cards: all, only: only) }

    private func training(_ t: Trainer) -> some View {
        HStack(alignment: .top, spacing: 24) {
            TrainerBoard(t: t).aspectRatio(1, contentMode: .fit).frame(maxWidth: 560)
            VStack(alignment: .leading, spacing: 14) {
                if t.phase == .done {
                    Text("Finished").font(.title2.bold())
                    Text("\(t.right) of \(t.total) right the first time.").foregroundStyle(.secondary)
                    Button("Done") { trainer = nil }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    ProgressView(value: Double(t.asked), total: Double(max(1, t.total))) { Text("\(t.asked) of \(t.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    Text(t.phase == .ask ? "Your move" : t.said).font(.title3.weight(.semibold)).foregroundStyle(t.phase == .right ? Color.cbGreen : t.phase == .wrong ? .cbRed : .primary).fixedSize(horizontal: false, vertical: true)
                    let line = t.game.path(to: t.node).map { t.game.nodes[$0].move }
                    if !line.isEmpty { Text(sanLine(line, from: t.game.start)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    if t.phase == .right, !t.note.isEmpty { Text(t.note).lineLimit(6) }
                    HStack { Button("Show Answer") { t.reveal() }.disabled(t.phase != .ask).keyboardShortcut("a", modifiers: []); Button("Stop") { trainer = nil }.keyboardShortcut(.cancelAction) }
                }
                Spacer()
            }.frame(width: 210, alignment: .leading)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
