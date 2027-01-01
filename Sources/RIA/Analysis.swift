import CBCore
import SwiftUI
import UniformTypeIdentifiers

/// Playing strengths; only Stockfish knows "Skill Level", others play at full strength.
let levels: [(name: String, skill: Int)] = [("Beginner", 0), ("Casual", 4), ("Club Player", 9), ("Master", 15), ("Full Strength", 20)]

/// The engine's view of every position of a line; nil when stopped.
@MainActor func verdicts(_ start: Position, _ moves: [Move], _ e: Engine, ms: Int, close: Bool = false, _ step: (Double) -> Bool = { _ in true }) async throws -> [MoveVerdict]? {
    var v: [MoveVerdict] = [], p = start, all = [start]
    if close { e.multi = 2 }
    func look(_ p: Position, _ ms: Int) async throws -> MoveVerdict? {
        if p.legalMoves().isEmpty { return MoveVerdict(over: p) }
        let r = await e.think(p, ms: ms)
        if Task.isCancelled { return nil }
        guard let m = r.move else { throw CBError(e.problem ?? "The engine gave no answer.") }
        // Without a score nothing can be said about this move.
        guard let l = r.line else { throw CBError("The engine gave no evaluation.") }
        return MoveVerdict(cp: l.cp, mate: l.mate, chance: l.white, depth: l.depth, best: l.pv.isEmpty ? [m] : l.pv, second: close && e.lines.count > 1 ? e.lines[1].white : nil)
    }
    let part = close ? 0.7 : 1
    for i in 0...moves.count {
        guard let x = try await look(p, ms), step(Double(i + 1) / Double(moves.count + 1) * part) else { return nil }
        v.append(x); if i < moves.count { p.apply(moves[i]); all.append(p) }
    }
    guard close else { return v }
    // A second, longer look wherever the game seemed to turn: a slip has to hold up before it is called one.
    let turns = moves.indices.filter { abs(v[$0].chance - v[$0 + 1].chance) >= 0.05 }, again = Set(turns + turns.map { $0 + 1 }).sorted()
    for (n, i) in again.enumerated() {
        guard let x = try await look(all[i], ms * 4), step(part + (1 - part) * Double(n + 1) / Double(again.count)) else { return nil }
        if x.depth >= v[i].depth || x.mate != nil { v[i] = x }
    }
    return v
}

extension Session {
    // MARK: Full analysis
    func reviewGame(ms: Int = 300) { owner?.tab = "Review"; analyseGame(ms: ms, review: true) }
    func analyseGame(ms: Int, review: Bool = false) {
        guard analysis == nil else { return }
        guard Engine.path != nil else { owner?.dialog = .engines; return }
        let moves = game.mainline.map { game.nodes[$0].move }, start = game.start, e = Engine()
        guard !moves.isEmpty else { return }
        analysis = 0
        analyst = Task { [weak self] in
            defer { e.stop(); self?.analysis = nil; self?.analyst = nil }
            let v: [MoveVerdict]
            do { guard let r = try await verdicts(start, moves, e, ms: ms, close: review, { self?.analysis = $0; return self != nil }) else { return }; v = r } catch { Library.shared.error = error.localizedDescription; return }
            guard let self, self.game.start == start, self.game.mainline.map({ self.game.nodes[$0].move }) == moves else { return }
            if review { var r: Review?; self.change { r = $0.review(v, book: bookLength(start, moves)) }; self.review = r; self.judged = v; self.found = []; self.finding = nil; self.walking = false; self.remarks = [:]; if let r { CoachStore.shared.keep(self.game, r, v); self.remark(r, v) } } else { self.change { $0.annotate(v) } }
            self.graph = true
        }
    }
    func stopAnalysis() { analyst?.cancel(); analyst = nil; analysis = nil }

    // MARK: Playing against the engine
    func play(black engineIsBlack: Bool, skill: Int) {
        let path = EngineStore.shared.paths["Stockfish"] ?? Engine.path
        guard let path else { owner?.dialog = .engines; return }
        stopPlaying(); training = false; flipped = !engineIsBlack
        opponent = Engine(path: path, skill: skill); engineBlack = engineIsBlack; playedFrom = game.nodes.count; reply(first: true)
    }
    func stopPlaying() { opponent?.stop(); opponent = nil; pondering = false }
    /// The engine answers at the end of the line; anywhere else the game is only looked at.
    func reply(first: Bool = false) {
        guard let e = opponent, !pondering, position.black == engineBlack, first || game.next(node) == nil, !position.legalMoves().isEmpty else { return }
        let p = position, n = node
        pondering = true
        Task { [weak self] in
            let m: Move?
            if let l = self?.match?.level { m = await levelMove(e, p, l); try? await Task.sleep(for: .milliseconds(500)) } else { m = await e.think(p, ms: 700).move }
            guard let self, self.opponent === e else { return }
            self.pondering = false
            if let m { if self.node == n, self.position == p { self.playMoves([m]) } else { self.reply() } }
            else if let s = e.problem { self.stopPlaying(); Library.shared.error = s }
        }
    }
    func takeBack() {
        guard node >= playedFrom else { return }  // never a move of the game that was loaded
        deleteMove(); if position.black == engineBlack, node >= playedFrom { deleteMove() }
        if position.black == engineBlack { reply(first: true) }
    }
}

/// White's share of the winning chances over the game. A click goes to the move.
struct EvalGraph: View {
    let session: Session
    var review: Review?   // marks the moves that mattered
    var height: CGFloat = 64
    var body: some View {
        let l = session.game.profile
        GeometryReader { g in
            let step = g.size.width / CGFloat(max(l.count - 1, 1)), h = g.size.height
            ZStack(alignment: .topLeading) {
                Color(white: 0.22)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h))
                    for (i, v) in l.enumerated() { p.addLine(to: CGPoint(x: CGFloat(i) * step, y: h * (1 - v.chance))) }
                    p.addLine(to: CGPoint(x: g.size.width, y: h)); p.closeSubpath()
                }.fill(Color(white: 0.93))
                Rectangle().fill(Color.gray).frame(height: 1).offset(y: h / 2)
                if let i = l.firstIndex(where: { $0.node == session.node }) { Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: min(CGFloat(i) * step, g.size.width - 2)) }
                if let review {
                    let kinds = Dictionary(zip(session.game.mainline, review.entries.map(\.kind)), uniquingKeysWith: { a, _ in a })
                    ForEach(Array(l.enumerated()), id: \.offset) { i, v in
                        if let k = kinds[v.node], k.key {
                            Circle().fill(Color(nsColor: k.hue)).stroke(.white.opacity(0.9), lineWidth: 1).frame(width: 8, height: 8)
                                .position(x: min(max(CGFloat(i) * step, 5), g.size.width - 5), y: min(max(h * (1 - v.chance), 5), h - 5))
                        }
                    }
                }
            }.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let i = min(max(Int((d.location.x / step).rounded()), 0), l.count - 1); if l.indices.contains(i) { session.go(l[i].node) }
            })
        }.frame(height: height).clipShape(.rect(cornerRadius: 8)).padding(8).help("White’s chances through the game")
            .accessibilityElement().accessibilityLabel("Evaluation graph")
    }
}

/// Who stands better right now: white's share of the bar is white's winning chance.
struct EvalBar: View {
    let session: Session, engine: Engine
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var held = (chance: 0.5, score: "")   // stays until the engine has something new
    private var now: (chance: Double, score: String)? {
        let p = session.position
        if p.legalMoves().isEmpty { return !p.inCheck ? (0.5, "½") : p.black ? (1, "1-0") : (0, "0-1") }
        guard engine.position == p, let l = engine.lines.first else { return nil }
        return (l.white, l.mate.map { "M\(abs($0))" } ?? String(format: "%.1f", abs(Double(l.cp) / 100)))
    }
    var body: some View {
        let white = held.chance >= 0.5, atBottom = white != session.flipped
        GeometryReader { g in
            ZStack(alignment: session.flipped ? .top : .bottom) {
                Color(white: 0.2)
                Rectangle().fill(Color(white: 0.95)).frame(height: g.size.height * held.chance)
            }.animation(still ? nil : .easeOut(duration: 0.3), value: held.chance)
        }
        .overlay(alignment: atBottom ? .bottom : .top) {
            Text(engine.problem == nil ? held.score : "!").font(.system(size: 9, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(Color(white: white ? 0.15 : 0.95)).padding(.vertical, 4).padding(.horizontal, 1)
        }
        .frame(width: 22).clipShape(.rect(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.35)) }
        .onChange(of: now?.chance, initial: true) { if let now { held = now } }.onChange(of: now?.score) { if let now { held = now } }
        .help(engine.problem ?? "Evaluation: \(white ? "White" : "Black") \(held.score)")
        .accessibilityElement().accessibilityLabel("Evaluation bar").accessibilityValue("\(white ? "White" : "Black") \(held.score)")
    }
}

// MARK: Online

/// Free services that need no account. They are sent the position, nothing else.
enum Online {
    static func get(_ url: String, _ query: [String: String] = [:]) async throws -> Data {
        var c = URLComponents(string: url)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var r = URLRequest(url: c.url!, timeoutInterval: 60); r.setValue("ChessAic-Reader", forHTTPHeaderField: "User-Agent")
        let (d, a) = try await URLSession.shared.data(for: r)
        switch (a as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return d
        case 404: throw CBError("Nothing was found under that name.")
        case 429: throw CBError("The service asks for a short pause. Try again in a minute.")
        default: throw CBError("The service is not available just now.")
        }
    }
    struct Opening: Decodable {
        struct Player: Decodable { let name: String, rating: Int? }
        struct Top: Decodable, Identifiable { let id: String, winner: String?, white: Player, black: Player, year: Int? }
        struct Name: Decodable { let eco, name: String }
        let topGames: [Top]?, opening: Name?
    }
    /// The evaluations known on this Mac, also those of one's own engines.
    @MainActor static let book = LiveBook(file: Library.folder.appendingPathComponent("Live Book.txt"))
    static func cloudDB(_ action: String, _ p: Position) async throws -> String {
        String(decoding: try await get("https://www.chessdb.cn/cdb.php", ["action": action, "board": p.fen]), as: UTF8.self)
    }
    struct Table: Decodable { struct M: Decodable { let uci: String, category: String?, dtz: Int?, dtm: Int? }; let category: String, dtz: Int?, dtm: Int?, moves: [M] }
}

struct OnlinePanel: View {
    let session: Session
    @State private var moves: [BookMove] = []
    @State private var info: Online.Opening?
    @State private var verdict = ""
    @State private var problem: String?
    @State private var shown = Position.start
    @State private var busy = true
    @State private var asked: Position?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info?.opening.map { "\($0.eco)  \($0.name)" } ?? "Master Games").font(.system(size: 13, weight: .semibold))
                    if !verdict.isEmpty { Text(verdict).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled) }
                }.lineLimit(1)
                Spacer()
                Button(asked == shown ? "Asked" : "Ask for Analysis") { ask(session.position) }.disabled(asked == shown).help("Asks the free Chess Cloud Database to analyse this position. It is sent the position, nothing else.")
            }.padding(10)
            HSplitView {
                Group {
                    if let problem { note(problem) } else if moves.isEmpty { note(busy ? "Loading…" : "Nothing is known about this position yet.") }
                    else { MoveTable(position: shown, moves: moves) { m in if shown == session.position { session.playMoves([m]) } } }
                }.frame(minWidth: 300)
                List(info?.topGames ?? []) { t in
                    Button { open(t.id) } label: {
                        HStack { Text("\(t.white.name) – \(t.black.name)").lineLimit(1); Spacer(); Text(t.winner == "white" ? "1-0" : t.winner == "black" ? "0-1" : "½-½").monospacedDigit(); Text(t.year.map { String($0) } ?? "").foregroundStyle(.secondary).monospacedDigit() }.contentShape(.rect)
                    }.buttonStyle(.plain)
                }.frame(minWidth: 220)
            }
        }
        .task(id: session.position.key) { await load(session.position) }
    }
    private func note(_ t: String) -> some View { Text(t).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity) }
    private func load(_ p: Position) async {
        try? await Task.sleep(for: .milliseconds(300))       // not for every move while leafing through a game
        if Task.isCancelled { return }
        busy = true
        async let table = evaluate(p)
        async let cloud = try? Online.get("https://lichess.org/api/cloud-eval", ["fen": p.fen, "multiPv": "5"])
        async let all = try? Online.cloudDB("queryall", p)
        async let pv = try? Online.cloudDB("querypv", p)
        var d: Data?, why: String?
        do { d = try await Online.get("https://explorer.lichess.org/masters", ["fen": p.fen, "moves": "20", "topGames": "15"]) } catch { why = error.localizedDescription }
        let c = await cloud, a = await all, v = await pv, t = await table
        if Task.isCancelled { return }
        let s = Online.book.sheet(p, explorer: d, cloud: c, all: a, pv: v, visit: p != shown || busy)
        moves = s.moves; info = d.flatMap { try? JSONDecoder().decode(Online.Opening.self, from: $0) }; problem = moves.isEmpty ? why : nil
        verdict = !t.isEmpty ? t : s.eval.map { e in
            var q = p, l: [Move] = []
            for u in e.line.prefix(8) { guard let m = q.parseUCI(u) else { break }; l.append(m); q.apply(m) }
            return "\(evalText(e.cp, e.mate))  \(line(l, from: p))  (depth \(e.depth), \(e.source))"
        } ?? ""
        shown = p; busy = false
    }
    private func ask(_ p: Position) {
        asked = p
        Task {
            do { _ = try await Online.cloudDB("queue", p); try await Task.sleep(for: .seconds(45)); if session.position == p { await load(p) } }
            catch { problem = error.localizedDescription }
            if asked == p { asked = nil }
        }
    }
    /// Endgame tables, for seven pieces or fewer.
    private func evaluate(_ p: Position) async -> String {
        if let t = Tablebase.moves(p)?.first {
            return "Endgame table: \(t.result == 0 ? "Draw" : (t.result > 0) == p.black ? "Black wins" : "White wins"), best is \(p.san(t.move, figurines: showFigurines))"
        }
        if (0..<64).filter({ p.board[$0] != 0 }).count <= 7 {
            guard let d = try? await Online.get("https://tablebase.lichess.ovh/standard", ["fen": p.fen]), let t = try? JSONDecoder().decode(Online.Table.self, from: d) else { return "" }
            let side = p.black ? "Black" : "White", other = p.black ? "White" : "Black"
            let s = t.category.contains("win") ? "\(side) wins" : t.category.contains("loss") ? "\(other) wins" : t.category == "draw" ? "Draw" : ""
            let best = t.moves.first.flatMap { p.parseUCI($0.uci) }.map { ", best is \(p.san($0, figurines: showFigurines))" } ?? ""
            return s.isEmpty ? "" : "Endgame table: \(s)\(t.dtm.map { $0 == 0 ? "" : " (mate in \((abs($0) + 1) / 2))" } ?? "")\(best)"
        }
        return ""
    }
    private func open(_ id: String) {
        Task { do { Go.board(BoardRequest(pgn: String(decoding: try await Online.get("https://explorer.lichess.org/masters/pgn/\(id)"), as: UTF8.self))) } catch { Library.shared.error = error.localizedDescription } }
    }
}

extension Library {
    /// Databases games can be added to.
    var writable: [URL] { [Self.myGames, Self.clip] + databases.filter { $0.pathExtension.lowercased() == "pgn" } }
    func copy(_ games: [Game], to u: URL) { do { try model(u)?.append(games) } catch { self.error = error.localizedDescription } }

    func newDatabase() {
        let p = NSSavePanel(); p.message = "Name the new database"; p.nameFieldStringValue = "New Database.pgn"; p.directoryURL = Self.installed
        if let t = UTType(filenameExtension: "pgn") { p.allowedContentTypes = [t] }
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try Data().write(to: u); link(u); show = u } catch { self.error = error.localizedDescription }
    }

    /// The newest public games of a player, as a database of their own.
    func download(player: String, chessCom: Bool, count: Int, follow: Bool = false) {
        let name = player.trimmingCharacters(in: .whitespacesAndNewlines)
        guard job == nil, !name.isEmpty, let safe = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) else { return }
        let base = "\(safe) (\(chessCom ? "Chess.com" : "Lichess"))", u = Self.installed.appendingPathComponent(base + ".pgn")
        if follow, !Self.followed.contains(u.path) { Self.followed.append(u.path) }
        if let s = sources.first(where: { $0.url.lastPathComponent == u.lastPathComponent }) { show = s.url; return update(s) }
        let j = Job("Getting the games of “\(name)”"); job = j
        Task {
            defer { job = nil }
            do {
                let out = try await onlineGames(name, chessCom: chessCom, count: count) { n, t in j.detail = t; if n > 0 { j.fraction = Double(n) / Double(count) }; return !j.cancelled }
                if j.cancelled { return }
                guard out.contains("[Event") else { throw CBError("“\(name)” has no public games there.") }
                try out.write(to: u, atomically: true, encoding: .utf8)
                refresh(); show = u
            } catch { if !j.cancelled { self.error = error.localizedDescription } }
        }
    }
}

struct OnlineGamesSheet: View {
    @AppStorage("onlineName") private var name = ""
    @AppStorage("onlineSite") private var site = "Lichess"
    @State private var count = 200
    @State private var regular = true
    @State private var mine = true
    @State private var followed = Library.followed
    @Environment(\.dismiss) private var dismiss
    private let library = Library.shared
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var known: OnlineSource? { library.sources.first { $0.name.lowercased() == clean.lowercased() && $0.chessCom == (site != "Lichess") } }
    var body: some View {
        VStack(spacing: 0) {
            Form {
                if !library.sources.isEmpty {
                    Section("Your databases") {
                        ForEach(library.sources) { s in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading) { Text(s.name).lineLimit(1); Text(s.chessCom ? "Chess.com" : "Lichess").font(.caption).foregroundStyle(.secondary) }; Spacer()
                                Toggle("Regularly", isOn: Binding { followed.contains(s.url.path) } set: { on in followed.removeAll { $0 == s.url.path }; if on { followed.append(s.url.path) }; Library.followed = followed }).toggleStyle(.checkbox).fixedSize().help("Check for new games by itself")
                                Button("Update") { library.update(s); dismiss() }.disabled(library.job != nil)
                            }
                        }
                    }
                }
                Section {
                    Picker("From", selection: $site) { Text("Lichess").tag("Lichess"); Text("Chess.com").tag("Chess.com") }.pickerStyle(.segmented)
                    TextField("Player’s user name", text: $name)
                    if known == nil { Picker("Newest games", selection: $count) { ForEach([50, 200, 500, 1000], id: \.self) { Text("\($0)").tag($0) } } }
                    Toggle("Check for new games regularly and add them", isOn: $regular)
                    Toggle("These are my games", isOn: $mine).help("Reviews of these games count towards your progress and make puzzles")
                }
            }.formStyle(.grouped)
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(known == nil ? "Get Games" : "Update Database") { if mine { CoachStore.addName(clean) }; library.download(player: known?.name ?? clean, chessCom: site != "Lichess", count: count, follow: regular); dismiss() }.keyboardShortcut(.defaultAction).disabled(clean.isEmpty || library.job != nil)
            }.padding()
        }.frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }
}
