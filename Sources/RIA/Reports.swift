import CBCore
import Charts
import SwiftUI

/// What a report window shows.
enum ReportRequest: Codable, Hashable {
    case opening(db: URL, fen: String, filter: ReferenceFilter), player(db: URL, name: String, id: Int? = nil), players, duplicates(db: URL), names(db: URL), repertoire(black: Bool), puzzles, progress, ready
}

struct ReportWindow: View {
    let r: ReportRequest
    var body: some View {
        Group {
            switch r {
            case .opening(let u, let fen, let f): with(u) { m in if let p = Position(fen: fen) { OpeningReportView(model: m, position: p, filter: f) } }
            case .player(let u, let n, let id): with(u) { PlayerReportView(model: $0, name: n, id: id) }
            case .players: EncyclopediaView()
            case .duplicates(let u): with(u) { DuplicatesView(model: $0) }
            case .repertoire(let b): RepertoireView(black: b)
            case .puzzles: PuzzlesView()
            case .progress: ProgressPage()
            case .ready: ReadyPage()
            case .names(let u): with(u) { NamesView(model: $0) }
            }
        }.frame(minWidth: 780, minHeight: 520).modifier(Chrome())
    }
    @ViewBuilder private func with<V: View>(_ u: URL, @ViewBuilder _ v: (DatabaseModel) -> V) -> some View {
        if let m = Library.shared.model(u) { v(m) } else { Text("“\(u.lastPathComponent)” is no longer there.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

/// The top of a report: clear of the window buttons, title and line below it, actions on the right.
struct ReportHeader<A: View>: View {
    let title: String, detail: String
    @ViewBuilder var actions: A
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 24, weight: .bold)).lineLimit(1).textSelection(.enabled); Text(detail).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(); actions
        }.padding(.horizontal, 28).padding(.top, 48).padding(.bottom, 16)
    }
}
/// One titled block of a report.
struct Card<C: View>: View {
    let title: String; var note = ""; @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) { Text(title).font(.headline); Spacer(); Text(note).font(.caption).foregroundStyle(.secondary) }
            content
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.cbPaper, in: .rect(cornerRadius: 14))
    }
}
struct Fact: View {
    let value: String, name: String
    var body: some View { VStack(alignment: .leading, spacing: 2) { Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6); Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading) }
}
/// Name, games, score and a bar; the rows of every small table in a report.
struct TallyRows: View {
    let rows: [Tally]; var limit = 8; var help = ""; var pick: ((Tally) -> Void)?
    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.prefix(limit)) { t in
                let row = HStack(spacing: 6) {
                    Text(t.id).lineLimit(1).truncationMode(.tail).help(t.id); Spacer(minLength: 4)
                    Text("\(t.games)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                    Text(String(format: "%.0f %%", t.score)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    ResultBar(win: t.white, draw: t.draws, loss: t.black).frame(width: 54)
                }.padding(.vertical, 5).contentShape(.rect)
                if let pick { Button { pick(t) } label: { row }.buttonStyle(.plain).help(help) } else { row }
            }
            if rows.isEmpty { Text("Not enough games.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }.font(.system(size: 12.5))
    }
}
struct Waiting: View {
    let text: String
    var body: some View { VStack(spacing: 12) { ProgressView(); Text(text).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
}
/// A still picture of a position.
struct Diagram: NSViewRepresentable {
    let position: Position; var flipped = false
    func makeNSView(context: Context) -> BoardNSView { BoardNSView(frame: .zero) }
    func updateNSView(_ v: BoardNSView, context: Context) { v.position = position; v.turned = flipped }
}
/// Moves as they are written, from any position.
func sanLine(_ moves: [Move], from p: Position) -> String {
    var q = p, s = ""
    for (i, m) in moves.enumerated() {
        if !q.black { s += "\(q.fullmove)." } else if i == 0 { s += "\(q.fullmove)…" }
        s += q.san(m, figurines: showFigurines) + " "; q.apply(m)
    }
    return s
}

// MARK: Opening report

struct OpeningReportView: View {
    let model: DatabaseModel, position: Position, filter: ReferenceFilter
    @State private var r: OpeningReport?
    @State private var none = false
    var body: some View {
        if let r { report(r) } else if none { Text("No game in “\(model.title)” reaches this position.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else { Waiting(text: "Reading the games of “\(model.title)”…").task { let (db, p, f) = (model.db, position, filter); let known = await model.positions(), x = await work { openingReport(db, p, f, in: known, cancelled: $0) }; if !Task.isCancelled { r = x ?? nil; none = r == nil } } }
    }
    private func report(_ r: OpeningReport) -> some View {
        VStack(spacing: 0) {
            ReportHeader(title: r.name.isEmpty ? "Opening Report" : r.name, detail: "\(r.all.games.formatted())\(r.sampledFrom.map { " studied of \($0.formatted())" } ?? "") games in “\(model.title)”" + (filter.isEmpty ? "" : ", filtered")) {
                Button("Show on Board", systemImage: "checkerboard.rectangle") { var g = Game(); g.start = position; Go.board(line([], g)) }
                Button("All Lines as One Game", systemImage: "arrow.triangle.merge") { var g = Game(); g.start = position; for l in r.lines { var n = 0; for m in l.moves { n = g.play(m, at: n) } }; g.header.white = r.name; g.header.event = "Opening report"; Go.board(g) }
            }
            ScrollView {
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 14) {
                        Diagram(position: position, flipped: position.black).frame(width: 250, height: 250).clipShape(.rect(cornerRadius: 10))
                        Card(title: "At a glance") {
                            HStack { Fact(value: pct(r.all.white, r.all), name: "White wins"); Fact(value: pct(r.all.draws, r.all), name: "Draws"); Fact(value: pct(r.all.black, r.all), name: "Black wins") }
                            ResultBar(win: r.all.white, draw: r.all.draws, loss: r.all.black).frame(height: 14)
                            HStack { Fact(value: "\(r.length)", name: "Moves on average"); Fact(value: String(format: "%.0f %%", r.shortDraws * 100), name: "Short draws"); Fact(value: r.first.map { "\($0.year)" } ?? "–", name: r.first.map { "First seen, " + gameTitle($0) } ?? "First seen") }
                            Text(verdict(r)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.frame(height: 250)
                    }
                    Card(title: "Main lines", note: "Click a line to open it") {
                        ForEach(r.lines) { l in
                            Button { var g = Game(); g.start = position; Go.board(line(l.moves, g)) } label: {
                                HStack(spacing: 12) { Text(sanLine(l.moves, from: position)).font(.system(size: 13)).lineLimit(1); Spacer(); Text("\(l.tally.games)").monospacedDigit().foregroundStyle(.secondary); Text(String(format: "%.0f %%", l.tally.score)).monospacedDigit().frame(width: 44, alignment: .trailing); ResultBar(win: l.tally.white, draw: l.tally.draws, loss: l.tally.black).frame(width: 110) }.padding(.vertical, 4).contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack(alignment: .top, spacing: 14) { plans("What White plays for", r.white, r.all.games); plans("What Black plays for", r.black, r.all.games) }
                    HStack(alignment: .top, spacing: 14) {
                        Card(title: "Popularity", note: "Games a year") {
                            Chart(r.years) { BarMark(x: .value("Year", Int($0.id) ?? 0), y: .value("Games", $0.games)).foregroundStyle(Color.cbIcon) }.chartXScale(domain: span(r.years)).chartXAxis { AxisMarks { AxisValueLabel(format: IntegerFormatStyle<Int>.number.grouping(.never)) } }.frame(height: 170)
                        }
                        Card(title: "Results by rating", note: "Average of both players") { TallyRows(rows: r.ratings) }
                    }
                    Card(title: "Model games", note: "Strong players, clear results") {
                        ForEach(r.models) { m in
                            Button { Go.board(model.id, m.id, at: m.node) } label: {
                                HStack { Text(gameTitle(m.header)).fontWeight(.medium); Text(elo(m.header)).foregroundStyle(.secondary).monospacedDigit(); Spacer(); Text(m.header.event).foregroundStyle(.secondary).lineLimit(1); Text(m.header.year > 0 ? "\(String(m.header.year))" : "").monospacedDigit().foregroundStyle(.secondary); Text(m.header.result).monospacedDigit().frame(width: 34, alignment: .trailing) }.padding(.vertical, 4).contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        Card(title: "Who plays it") { ForEach(r.players.prefix(10)) { t in Button { Go.report(.player(db: model.id, name: t.id)) } label: { HStack { Text(t.id).lineLimit(1); Spacer(); Text(t.detail == "0" ? "" : t.detail).foregroundStyle(.secondary); Text("\(t.games)").frame(width: 36, alignment: .trailing); Text(String(format: "%.0f %%", t.games == 0 ? 0 : t.points / Double(t.games) * 100)).frame(width: 48, alignment: .trailing) }.monospacedDigit().contentShape(.rect) }.buttonStyle(.plain).padding(.vertical, 2) } }
                        Card(title: "Typical themes") { TallyRows(rows: r.themes) }
                        Card(title: "Endgames that follow") { TallyRows(rows: r.endgames) }
                    }
                }.padding(.horizontal, 28).padding(.bottom, 28)
            }
        }
    }
    private func plans(_ t: String, _ l: [OpeningReport.Plan], _ all: Int) -> some View {
        Card(title: t, note: "Click for an example") {
            ForEach(l.prefix(8)) { p in
                Button { Go.board(model.id, p.example.game, at: p.example.node) } label: { HStack { Text(p.text).fontWeight(.medium); Spacer(); Text("\(p.games * 100 / max(1, all)) % of games").foregroundStyle(.secondary); Text(String(format: "%.0f %%", p.score)).monospacedDigit().frame(width: 48, alignment: .trailing).help("Score of the side when it plays this") }.padding(.vertical, 3).contentShape(.rect) }.buttonStyle(.plain)
            }
            if l.isEmpty { Text("No manoeuvre comes up often enough.").foregroundStyle(.secondary) }
        }
    }
    private func pct(_ n: Int, _ t: Tally) -> String { String(format: "%.0f %%", 100 * Double(n) / Double(max(1, t.white + t.draws + t.black))) }
    private func elo(_ h: Header) -> String { h.whiteElo + h.blackElo == 0 ? "" : "\(h.whiteElo) – \(h.blackElo)" }
    private func span(_ y: [Tally]) -> ClosedRange<Int> { let v = y.compactMap { Int($0.id) }; return (v.min() ?? 2000) - 1...(v.max() ?? 2000) + 1 }
    private func verdict(_ r: OpeningReport) -> String {
        let s = r.all.score, best = r.moves.filter { $0.games >= max(5, r.all.games / 20) }.max { $0.score < $1.score }
        var t = s > 57 ? "White does better than usual here." : s < 50 ? "Black does well here: White usually scores about 54 %." : "White scores about as much as in other openings."
        if let b = r.moves.first { t += " The most common move is \(position.san(b.move, figurines: showFigurines))" + (best != nil && best!.move != b.move ? ", but \(position.san(best!.move, figurines: showFigurines)) scores better." : ", which also scores best.") }
        return t
    }
    private func line(_ m: [Move], _ g: Game) -> Game { var g = g, n = 0; for x in m { n = g.play(x, at: n) }; return g }
}

// MARK: Reference

/// The games of a database that reached the position on the board, with a filter, the report and the first new move.
struct ReferencePanel: View {
    @Bindable var w: WindowState
    let own: DatabaseModel?
    @AppStorage("reference") private var chosen = ""
    @State private var moves: [BookMove] = []
    @State private var games: [Int] = []
    @State private var alike: [Similar] = []
    @State private var similarOnly = false
    @State private var filtering = false
    @State private var busy = false
    @State private var new: Novelty?
    @State private var newFor = ""
    private var s: Session { w.session }
    private var model: DatabaseModel? { chosen.isEmpty ? own : Library.shared.databases.first { $0.path == chosen }.flatMap { Library.shared.model($0) } ?? own }
    var body: some View {
        VStack(spacing: 0) {
            bar
            if let model {
                content(model)
                newMove(model)
            } else {
                VStack(spacing: 10) { Text("Choose a database to compare this position with.").foregroundStyle(.secondary); choice.fixedSize() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(s.position.key)\(model?.id.path ?? "")\(w.filter.hashValue)\(similarOnly)") {
            guard let db = model?.db else { return }
            let p = s.position, f = w.filter
            busy = true; defer { if !Task.isCancelled { busy = false } }
            if similarOnly { if let r = await work({ Array(similar(db, p, limit: 5000, cancelled: $0).filter { $0.position.board != p.board }.prefix(200)) }) { alike = r } }
            else if let x = await model?.positions(), !Task.isCancelled, let r = await work({ reference(db, p, f, in: x, cancelled: $0) }) { (moves, games) = (r.moves, r.games) }
        }
        .onChange(of: s.game.mainline.count) { new = nil }
    }
    private var choice: some View {
        Picker("Reference database", selection: $chosen) {
            if let own { Text("This database (\(own.title))").tag("") } else { Text("None").tag("") }
            Divider(); ForEach(Library.shared.databases, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) }
        }
    }
    private var bar: some View {
        HStack(spacing: 8) {
            Picker("", selection: $similarOnly) { Text("Same Position").tag(false); Text("Similar").tag(true) }.pickerStyle(.segmented).fixedSize().help("Similar finds games with the same pawn structure and pieces")
            Button { filtering.toggle() } label: { Label(w.filter.isEmpty ? "Filter" : "Filtered", systemImage: w.filter.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") }.disabled(similarOnly)
                .popover(isPresented: $filtering, arrowEdge: .bottom) { FilterForm(f: $w.filter) }
            if busy { ProgressView().controlSize(.mini) }
            Spacer()
            choice.labelsHidden().frame(maxWidth: 190)
            Button("Report", systemImage: "doc.text.magnifyingglass") { if let m = model { Go.report(.opening(db: m.id, fen: s.position.fen, filter: w.filter)) } }.disabled(model == nil || games.isEmpty).help("Main lines, plans, model games and more")
        }.controlSize(.small).padding(8)
    }
    @ViewBuilder private func content(_ m: DatabaseModel) -> some View {
        if similarOnly {
            List(alike) { x in
                Button { Go.board(m.id, x.game, at: x.node) } label: {
                    let h = m.db.header(x.game)
                    HStack { Text(gameTitle(h)).fontWeight(.medium).lineLimit(1); Spacer(); Text(x.flipped ? "colours reversed" : "").font(.caption).foregroundStyle(.secondary); Text("move \(x.position.fullmove)").foregroundStyle(.secondary); Text(h.result).frame(width: 50); Text(String(format: "%.0f %% alike", x.score * 100)).monospacedDigit().frame(width: 76, alignment: .trailing) }.contentShape(.rect)
                }.buttonStyle(.plain)
            }.overlay { if alike.isEmpty, !busy { Text("No similar position found.").foregroundStyle(.secondary) } }
        } else {
            VSplitView {
                Group { if moves.isEmpty { Text(busy ? "Searching…" : "No game reaches this position.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else { MoveTable(position: s.position, moves: moves) { s.playMoves([$0]) } } }.frame(minHeight: 110)
                List(games.prefix(500), id: \.self) { i in
                    Button { let g = try? m.db.game(i); Go.board(m.id, i, at: g?.reaches(s.position) ?? 0) } label: {
                        let h = m.db.header(i)
                        HStack { Text(gameTitle(h)).lineLimit(1); Spacer(); Text(h.result).monospacedDigit(); Text(h.year > 0 ? String(h.year) : "").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing) }.contentShape(.rect)
                    }.buttonStyle(.plain)
                }.frame(minHeight: 110)
            }
        }
    }
    /// Where this game left the known games.
    private func newMove(_ m: DatabaseModel) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Color.cbGold)
            if let new {
                if let n = new.node {
                    let at = s.game.nodes[n].parent, p = s.game.position(at: at)
                    Text("First new move: \(p.fullmove)\(p.black ? "…" : ".")\(p.san(s.game.nodes[n].move, figurines: showFigurines))").fontWeight(.medium)
                    Text(new.before.isEmpty ? "" : "after \(new.before.count.formatted()) earlier game\(new.before.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                    Spacer()
                    Button("Go There") { s.go(n) }
                    if let b = new.before.first { Button("Last Game Before") { Go.board(m.id, b, at: (try? m.db.game(b))?.reaches(p) ?? 0) }.help(gameTitle(m.db.header(b))) }
                    Button("Mark It") { mark(n, new, m) }.help("Adds the N sign and the earlier game to the notation")
                } else { Text("Every move of this game was played before.").foregroundStyle(.secondary); Spacer() }
            } else {
                Text("Where did this game leave known games?").foregroundStyle(.secondary); Spacer()
                Button("Find New Move") { find(m) }.disabled(s.game.mainline.isEmpty || busy)
            }
        }.controlSize(.small).font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7).background(Color.cbPaper)
    }
    private func find(_ m: DatabaseModel) {
        let g = s.game, db = m.db; busy = true
        Task { let x = await model?.positions(), r = await work { novelty(g, in: db, index: x, cancelled: $0) }; busy = false; if let r, s.game.mainline.count == g.mainline.count { new = r } }
    }
    private func mark(_ n: Int, _ x: Novelty, _ m: DatabaseModel) {
        s.change { g in
            g.nodes[n].notes.append(.symbols([146]))
            if let b = x.before.first, let h = Optional(m.db.header(b)) { g.nodes[n].notes.append(.text("New. Before: \(h.title)", lang: 0, before: false)) }
        }
    }
}

struct FilterForm: View {
    @Binding var f: ReferenceFilter
    @State private var player = ""
    var body: some View {
        Form {
            TextField("Player", text: $player, prompt: Text("Name")).onSubmit { f.player = player }
            Picker("Plays", selection: $f.color) { Text("Either").tag(0); Text("White").tag(1); Text("Black").tag(2) }.pickerStyle(.segmented).disabled(player.isEmpty)
            LabeledContent("Years") { HStack { TextField("From", value: Binding<Int?> { f.yearFrom > 0 ? f.yearFrom : nil } set: { f.yearFrom = $0 ?? 0 }, format: .number.grouping(.never)); Text("to"); TextField("To", value: Binding<Int?> { f.yearTo > 0 ? f.yearTo : nil } set: { f.yearTo = $0 ?? 0 }, format: .number.grouping(.never)) }.labelsHidden() }
            Picker("Both rated at least", selection: $f.eloMin) { Text("Any").tag(0); ForEach([1600, 2000, 2200, 2400, 2600], id: \.self) { Text(String($0)).tag($0) } }
            LabeledContent("Time control") { VStack(alignment: .leading) { ForEach(Speed.allCases, id: \.self) { v in Toggle(v.name, isOn: Binding { f.speeds.contains(v) } set: { if $0 { f.speeds.insert(v) } else { f.speeds.remove(v) } }) } } }
            HStack { Button("Clear") { f = ReferenceFilter(); player = "" }.disabled(f.isEmpty); Spacer() }
        }.padding(16).frame(width: 300).onAppear { player = f.player }.onDisappear { f.player = player }
    }
}
