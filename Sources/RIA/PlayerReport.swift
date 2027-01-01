import CBCore
import Charts
import SwiftUI

/// Everything about one player: results, openings, opponents, style, errors, and who hides behind an online name.
struct PlayerReportView: View {
    let model: DatabaseModel, name: String, id: Int?
    @State private var tab = "Overview"
    @State private var stats: PlayerStats?
    @State private var none = false
    @State private var style: StyleReport?
    @State private var styled = false
    @State private var errors: ErrorReport?
    @State private var progress: (done: Int, of: Int)?
    @State private var count = 20
    @State private var job: Task<Void, Never>?
    @State private var suspects: [Suspect]?
    @State private var searching = false
    @State private var person: FidePlayer?
    @AppStorage("reference") private var reference = ""
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: name, detail: stats.map { "\($0.games.count.formatted()) games in “\(model.title)”" } ?? model.title) {
                Menu("Prepare", systemImage: "target") {
                    Button("I Have White Against \(surname(name))") { prepare(color: 2) }; Button("I Have Black Against \(surname(name))") { prepare(color: 1) }
                }.fixedSize().help("Opens a board that shows what \(name) plays in every position")
            }
            Picker("", selection: $tab) { ForEach(["Overview", "Openings", "Opponents", "Style", "Errors", "Identify"], id: \.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.bottom, 14)
            if let s = stats { ScrollView { VStack(spacing: 14) { page(s) }.padding(.horizontal, 28).padding(.bottom, 28) } }
            else if none { Text("No games of \(name) here.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else { Waiting(text: "Reading the games…") }
        }
        .task { let hs = await model.headers(), n = name; if let r = await work({ _ in playerStats(hs, n) }) { stats = r; none = r == nil }; let d = model.db; if let l = await FideStore.shared.load() { person = await Task.detached { [id] in id.flatMap { l[$0] } ?? l.who(n, in: d, hs) }.value } }
        .task(id: tab) {
            guard tab == "Style", !styled else { return }
            if let all = await model.once("styles", { allStyles($0, cancelled: $1) }) { style = styleReport(all, name); styled = true }
        }
        .onDisappear { job?.cancel() }
    }
    private func prepare(color: Int) {
        var f = ReferenceFilter(); f.player = name; f.color = color
        reference = model.id.path; Go.board(BoardRequest(new: UUID(), prep: f))
    }
    private func pc(_ t: Tally) -> String { String(format: "%.0f %%", t.score) }
    private func games(_ opening: String, _ white: Bool) {
        // The newest game of that opening.
        let l = (stats?.games ?? []).filter { let h = model.db.header($0); return (white ? h.white : h.black) == name && CBCore.opening(h) == opening }
        if let i = l.max(by: { model.db.header($0).date < model.db.header($1).date }) { Go.board(model.id, i) }
    }
    @ViewBuilder private func page(_ s: PlayerStats) -> some View {
        switch tab {
        case "Overview":
            if let person { PersonCard(p: person) }
            Card(title: "Results") {
                HStack { Fact(value: pc(all(s)), name: "Score"); Fact(value: s.performance.map(String.init) ?? "–", name: "Performance"); Fact(value: s.peak == 0 ? "–" : "\(s.peak)", name: "Highest rating"); Fact(value: "\(s.streak)", name: "Wins in a row"); Fact(value: "\(s.unbeaten)", name: "Games without a loss"); Fact(value: "\(s.meanMoves)", name: "Moves a game") }
                TallyRows(rows: [s.white, s.black])
            }
            HStack(alignment: .top, spacing: 14) {
                if s.years.count > 1 { Card(title: "Year by year", note: "Score in %") { Chart(s.years) { LineMark(x: .value("Year", Int($0.id) ?? 0), y: .value("Score", $0.score)).foregroundStyle(Color.cbIcon); PointMark(x: .value("Year", Int($0.id) ?? 0), y: .value("Score", $0.score)).foregroundStyle(Color.cbIcon) }.chartYScale(domain: 0...100).chartXScale(domain: span(s.years)).chartXAxis { AxisMarks { AxisValueLabel(format: IntegerFormatStyle<Int>.number.grouping(.never)) } }.frame(height: 170) } }
                Card(title: "Against ratings") { TallyRows(rows: s.strength, limit: 12) }
                Card(title: "Time controls") { TallyRows(rows: s.speeds) }
            }
        case "Openings":
            two("With White", s.openingsWhite, s) { games($0, true) }; two("With Black", s.openingsBlack, s) { games($0, false) }
        case "Opponents":
            Card(title: "Most frequent") { TallyRows(rows: s.opponents, limit: 12, help: "Open this player’s report") { Go.report(.player(db: model.id, name: $0.id)) } }
            two("", s.opponents, s) { Go.report(.player(db: model.id, name: $0)) }
        case "Style": stylePage
        case "Errors": errorPage(s)
        default: identifyPage(s)
        }
    }
    private func all(_ s: PlayerStats) -> Tally { var t = s.white; t.games += s.black.games; t.points += s.black.points; t.white += s.black.white; t.draws += s.black.draws; t.black += s.black.black; return t }
    private func span(_ y: [Tally]) -> ClosedRange<Int> { let v = y.compactMap { Int($0.id) }; return (v.min() ?? 2000) - 1...(v.max() ?? 2000) + 1 }
    private func two(_ t: String, _ l: [Tally], _ s: PlayerStats, _ open: @escaping (String) -> Void) -> some View {
        let r = s.ranked(l, least: 3), b = t.isEmpty ? "" : t + ": "
        return HStack(alignment: .top, spacing: 14) {
            if !t.isEmpty { Card(title: b + "most played") { TallyRows(rows: l) { open($0.id) } } }
            Card(title: b.isEmpty ? "Best results" : b + "best", note: "At least 3 games") { TallyRows(rows: r) { open($0.id) } }
            Card(title: b.isEmpty ? "Worst results" : b + "worst", note: "At least 3 games") { TallyRows(rows: r.reversed()) { open($0.id) } }
        }
    }
    @ViewBuilder private var stylePage: some View {
        if let r = style {
            Card(title: r.summary, note: "\(r.games) games, compared with \(r.among) players") {
                ForEach(r.traits) { t in
                    HStack(spacing: 14) {
                        Text(t.name).frame(width: 190, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.18)).frame(height: 6); Circle().fill(Color.cbIcon).frame(width: 14, height: 14).offset(x: (g.size.width - 14) * t.rank) }.frame(maxHeight: .infinity)
                        }.frame(height: 18).accessibilityElement().accessibilityLabel("\(t.name): more than \(Int(t.rank * 100)) % of players")
                        Text(t.words).foregroundStyle(.secondary).frame(width: 220, alignment: .leading)
                    }.padding(.vertical, 3)
                }
                HStack { Text("Less than others"); Spacer(); Text("More than others") }.font(.caption).foregroundStyle(.secondary).padding(.leading, 204).padding(.trailing, 234)
            }
        } else if styled { Text("Too few games here to describe a style.").foregroundStyle(.secondary).padding(40) } else { Waiting(text: "Comparing with every player in “\(model.title)”…").frame(height: 300) }
    }

    // MARK: Errors
    @ViewBuilder private func errorPage(_ s: PlayerStats) -> some View {
        Card(title: errors == nil ? "Find out where games go wrong" : "Newest \(errors!.games) games") {
            HStack {
                if let p = progress { ProgressView(value: Double(p.done), total: Double(max(1, p.of))).frame(width: 220); Text("\(p.done) of \(p.of) games").monospacedDigit().foregroundStyle(.secondary); Button("Stop") { job?.cancel() } }
                else {
                    Text("Your engine goes through the newest games and sorts the mistakes.").foregroundStyle(.secondary); Spacer()
                    Picker("Games", selection: $count) { ForEach([10, 20, 50, 100], id: \.self) { Text("\($0) games").tag($0) } }.labelsHidden().fixedSize()
                    Button(errors == nil ? "Analyse" : "Analyse Again") { analyse(s) }.buttonStyle(.borderedProminent)
                }
            }
            if let e = errors, e.games > 0 {
                HStack { Fact(value: String(format: "%.0f %%", e.accuracy), name: "Accuracy"); Fact(value: "\(e.slips.count)", name: "Errors"); Fact(value: e.winning == 0 ? "–" : "\(e.won) of \(e.winning)", name: "Winning games won"); Fact(value: e.losing == 0 ? "–" : "\(e.saved) of \(e.losing)", name: "Lost games saved") }
                ForEach(e.advice, id: \.self) { Label($0, systemImage: "lightbulb").fixedSize(horizontal: false, vertical: true) }
            }
        }
        if let e = errors, e.games > 0 {
            HStack(alignment: .top, spacing: 14) { rows("By phase", e.phases); rows("By piece", e.pieces); rows("By situation", e.states) }
            HStack(alignment: .top, spacing: 14) { if !e.openings.isEmpty { rows("By opening", e.openings) }; rows("By colour", e.colors); if !e.clock.isEmpty { rows("By move number", e.clock) } }
            Card(title: "Biggest errors", note: "Click to see the position") {
                ForEach(e.slips.sorted { $0.lost > $1.lost }.prefix(20)) { x in
                    Button { Go.board(model.id, x.game, at: x.node) } label: { HStack { Text(x.san).fontWeight(.semibold).frame(width: 90, alignment: .leading); Text(x.note).foregroundStyle(.secondary).lineLimit(1); Spacer(); Text(x.title).lineLimit(1); Text(String(format: "−%.0f %%", x.lost * 100)).monospacedDigit().foregroundStyle(Color.cbRed).frame(width: 54, alignment: .trailing).help("Winning chances lost") }.padding(.vertical, 3).contentShape(.rect) }.buttonStyle(.plain)
                }
            }
        }
    }
    private func rows(_ t: String, _ l: [ErrorReport.Row]) -> some View {
        Card(title: t, note: "Accuracy, one error in") {
            ForEach(l.filter { $0.moves > 0 }.sorted { $0.moves > $1.moves }.prefix(8)) { r in
                HStack { Text(r.id).lineLimit(1); Spacer(); Text(String(format: "%.0f %%", r.mean)).monospacedDigit(); Text(r.slips == 0 ? "none" : "\(Int((Double(r.moves) / Double(r.slips)).rounded())) moves").monospacedDigit().foregroundStyle(.secondary).frame(width: 72, alignment: .trailing) }.font(.system(size: 12.5)).padding(.vertical, 2)
            }
        }
    }
    private func analyse(_ s: PlayerStats) {
        guard Engine.path != nil else { Library.shared.error = "No engine is set up yet. Open a board, choose Engines, and get Stockfish."; return }
        let l = s.games.sorted { let (a, b) = (model.db.header($0), model.db.header($1)); return (a.date, $0) > (b.date, $1) }.filter { model.db.header($0).moves != 1 }.prefix(count), db = model.db, name = name
        var left = Array(l.reversed()), report = ErrorReport()
        progress = (0, left.count)
        job = Task { @MainActor in
            // Several engines, one thread each, a game at a time.
            await withTaskGroup(of: Void.self) { t in
                for _ in 0..<max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)) {
                    t.addTask { @MainActor in
                        let e = Engine(); e.threads = 1; defer { e.stop() }
                        while !Task.isCancelled, let i = left.popLast() {
                            if let g = try? db.game(i), g.mainline.count > 1 {
                                do { guard let v = try await verdicts(g.start, g.mainline.map { g.nodes[$0].move }, e, ms: 50) else { return }; report.add(g, v, black: g.header.black == name, index: i); errors = report }
                                catch { if left.isEmpty == false { Library.shared.error = error.localizedDescription }; left = []; return }
                            }
                            progress?.done += 1
                        }
                    }
                }
            }
            progress = nil
        }
    }

    // MARK: Identify
    @ViewBuilder private func identifyPage(_ s: PlayerStats) -> some View {
        let dbs = Library.shared.databases.filter { $0 != model.id }
        Card(title: "Who plays like \(name)?") {
            Text("Compares the opening choices with every player of another database. It is a guess from habits, not a proof.").foregroundStyle(.secondary)
            HStack {
                Picker("Search in", selection: $reference) { Text(model.title).tag(model.id.path); Divider(); ForEach(dbs, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) } }.frame(maxWidth: 340)
                    .onAppear { if reference != model.id.path, !dbs.contains(where: { $0.path == reference }) { reference = model.id.path } }
                Spacer(); if searching { ProgressView().controlSize(.small) }
                Button("Identify") { identifyNow(s) }.buttonStyle(.borderedProminent).disabled(searching)
            }
        }
        if let l = suspects {
            let top = max(l.first?.score ?? 1, 0.1)
            Card(title: l.isEmpty ? "Nobody fits" : words(l), note: l.isEmpty ? "" : "Longer bars fit better") {
                ForEach(l.prefix(10)) { x in
                    DisclosureGroup {
                        ForEach(x.shared.prefix(6).indices, id: \.self) { i in let y = x.shared[i]
                            HStack(spacing: 12) { Diagram(position: y.position, flipped: y.position.black).frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 5)); VStack(alignment: .leading) { Text("Both play \(y.position.san(y.move, figurines: showFigurines))").fontWeight(.medium); Text(String(format: "%d times here; %.0f %% of others choose it", y.times, y.usual * 100)).foregroundStyle(.secondary) }; Spacer() }.padding(.vertical, 3)
                        }
                    } label: {
                        HStack { Text(x.name).fontWeight(.medium).frame(width: 220, alignment: .leading); GeometryReader { g in Capsule().fill(Color.cbIcon).frame(width: max(4, g.size.width * x.score / top), height: 8).frame(maxHeight: .infinity) }.frame(height: 18); Text("\(x.games) games").monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .trailing) }
                    }
                }
            }
        }
    }
    private func words(_ l: [Suspect]) -> String {
        let a = l[0].score, b = l.count > 1 ? max(l[1].score, 0) : 0
        return a > 15 && a > b * 2 ? "Very likely \(l[0].name)" : a > 6 && a > b * 1.3 ? "Perhaps \(l[0].name)" : "No clear answer"
    }
    private func identifyNow(_ s: PlayerStats) {
        guard let other = (reference.isEmpty ? nil : dbURL(reference)).flatMap({ Library.shared.model($0) }) ?? Optional(model) else { return }
        let db = model.db, l = Array(s.games.suffix(400)), name = name, there = other.db
        searching = true; suspects = nil
        Task { suspects = await work { stop in identify(l.compactMap { i in (try? db.game(i)).map { ($0, $0.header.black == name) } }, in: there, except: [name], cancelled: stop) }; searching = false }
    }
    private func dbURL(_ p: String) -> URL? { p == model.id.path ? model.id : Library.shared.databases.first { $0.path == p } }
}
