import AVFoundation
import Charts
import CBCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// What grows out of the review: the coach's voice, finding the better move, puzzles, progress, opponents by level, endgame practice, sharing.

// MARK: Voice
@MainActor enum Voice {
    private static let synth = AVSpeechSynthesizer()
    private static var last = ""
    static func say(_ key: String, _ text: String) {
        guard UserDefaults.standard.bool(forKey: "voice"), key != last else { return }
        last = key; synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: spoken(text)); u.voice = AVSpeechSynthesisVoice(language: "en-US"); synth.speak(u)
    }
    static func stop() { last = ""; synth.stopSpeaking(at: .immediate) }
    /// "Nxe5+" becomes "knight takes E 5 check".
    nonisolated static func spoken(_ s: String) -> String {
        let s = s.replacingOccurrences(of: "O-O-O", with: "castles long").replacingOccurrences(of: "O-O", with: "castles")
        return s.replacing(#/\b([KQRBN])?([a-h]?[1-8]?)(x?)([a-h])([1-8])(=[QRBN])?([+#])?/#) { m in
            let names: [Substring: String] = ["K": "king", "Q": "queen", "R": "rook", "B": "bishop", "N": "knight"]
            return [m.1.flatMap { names[$0] } ?? "", String(m.2), m.3.isEmpty ? "" : "takes", "\(m.4.uppercased()) \(m.5)", m.6 == nil ? "" : "promotes", m.7 == "+" ? "check" : m.7 == "#" ? "mate" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

// MARK: What the coach remembers
@MainActor @Observable final class CoachStore {
    static let shared = CoachStore()
    struct Kept: Codable, Identifiable { let id: String, at: Date, date: String, white: String, black: String, result: String, side: Int, accuracy: Double?, rating: Int?, phases: [Double?], blunders: Int, habits: [Int] }
    struct Puzzle: Codable, Identifiable { let id: String, fen: String, best: String, chance: Double, played: String, from: String; var box: Int, due: Date }
    struct Memory: Codable { var games: [String: Kept] = [:], puzzles: [String: Puzzle] = [:] }
    private(set) var memory = Memory()
    private let file = Library.folder.appendingPathComponent("Coach.json")
    private init() {
        guard let d = try? Data(contentsOf: file) else { return }
        if let m = try? JSONDecoder().decode(Memory.self, from: d) { memory = m } else { try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date.now.timeIntervalSince1970)).json")) }
    }
    private func write() { do { try JSONEncoder().encode(memory).write(to: file, options: .atomic) } catch { Library.shared.error = error.localizedDescription } }

    static let days = [0, 1, 3, 7, 16]   // right five times in a row: solved for good
    static func due(_ p: Puzzle, _ now: Date = .now) -> Bool { p.box < days.count && p.due <= now }
    static func answered(_ p: Puzzle, right: Bool, _ now: Date = .now) -> Puzzle {
        var p = p; p.box = right ? p.box + 1 : 0
        p.due = now.addingTimeInterval(right && p.box < days.count ? Double(days[p.box]) * 86400 : 0); return p
    }
    func answer(_ p: Puzzle, right: Bool) { memory.puzzles[p.id] = Self.answered(p, right: right); write() }

    static var names: [String] { get { UserDefaults.standard.stringArray(forKey: "myNames") ?? [] } set { UserDefaults.standard.set(newValue, forKey: "myNames") } }
    static func mine(_ n: String) -> Bool { !n.isEmpty && (n == "You" || names.contains(n.lowercased())) }
    static func addName(_ n: String) { if !n.isEmpty, !mine(n) { names.append(n.lowercased()) } }
    static let habits: [(sign: String, text: String)] = [("Leaves the", "pieces left where they can be taken"), ("Allows mate", "mates allowed"), ("There was mate", "mates missed"), ("Passes up", "chances to win material missed")]

    /// Keeps a finished review of one of the reader's games, and makes puzzles of its mistakes.
    func keep(_ g: Game, _ r: Review, _ v: [MoveVerdict]) {
        let h = g.header, black = Self.mine(h.black) && !Self.mine(h.white)
        guard black || Self.mine(h.white), v.count == r.entries.count + 1 else { return }
        let own = r.entries.filter { $0.black == black }; guard own.count >= 5 else { return }
        let id = [h.white, h.black, r.entries.map(\.move.uci).joined()].joined(separator: "|")
        memory.games[id] = Kept(id: id, at: .now, date: h.dateText, white: h.white, black: h.black, result: h.result, side: black ? 1 : 0, accuracy: black ? r.black : r.white, rating: r.rating(black: black),
                                phases: Review.Phase.allCases.map { r.accuracy($0, black: black) }, blunders: r.count(.blunder, black: black), habits: Self.habits.map { h in own.count { $0.note.contains(h.sign) } })
        var p = r.start
        for (i, e) in r.entries.enumerated() {
            if e.black == black, [.mistake, .miss, .blunder].contains(e.kind), let best = v[i].best.first {
                let key = p.fen.split(separator: " ").prefix(4).joined(separator: " ")
                if memory.puzzles[key] == nil { memory.puzzles[key] = Puzzle(id: key, fen: p.fen, best: best.uci, chance: black ? 1 - v[i].chance : v[i].chance, played: p.san(e.move), from: [gameTitle(h), h.dateText].filter { !$0.isEmpty }.joined(separator: ", "), box: 0, due: .now) }
            }
            p.apply(e.move)
        }
        write()
    }

    /// What the numbers say, in words. Games are oldest first.
    nonisolated static func sentences(_ l: [Kept]) -> [String] {
        func n(_ d: Double) -> String { "\(Int(d.rounded()))" }
        var out: [String] = []
        let ph = ["the opening", "the middlegame", "endgames"].enumerated().compactMap { i, t -> (String, Double)? in
            let v = l.compactMap { $0.phases[i] }; return v.count >= min(3, l.count) ? mean(v).map { (t, $0) } : nil
        }.sorted { $0.1 < $1.1 }
        if ph.count > 1 { out.append("You lose most points in \(ph[0].0): \(n(ph[0].1)) accuracy, against \(n(ph.last!.1)) in \(ph.last!.0).") }
        for (t, k) in habits.indices.map({ i in (habits[i].text, l.reduce(0) { $0 + $1.habits[i] }) }).filter({ $0.1 > 0 }).sorted(by: { $0.1 > $1.1 }).prefix(2) {
            out.append("\(t.prefix(1).uppercased() + t.dropFirst()): \(k) in \(l.count) \(l.count == 1 ? "game" : "games").")
        }
        if let w = mean(l.filter { $0.side == 0 }.compactMap(\.accuracy)), let b = mean(l.filter { $0.side == 1 }.compactMap(\.accuracy)), abs(w - b) >= 3 { out.append("You play better with \(w > b ? "White" : "Black").") }
        if l.count >= 10, let a = mean(l.suffix(5).compactMap(\.accuracy)), let b = mean(l.dropLast(5).compactMap(\.accuracy)), abs(a - b) >= 2 { out.append("Your last five games were \(a > b ? "more" : "less") accurate than before, \(n(a)) against \(n(b)).") }
        return out
    }
    nonisolated static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
}

/// The best move, or one that keeps nearly all of its winning chances.
@MainActor func goodTry(_ p: Position, _ m: Move, best: Move?, chance: Double) async -> Bool {
    if m == best { return true }
    let q = p.after(m); var c = 0.5
    if q.legalMoves().isEmpty { if q.inCheck { return true } } else {
        let e = Engine(); defer { e.stop() }
        guard let l = await e.think(q, ms: 600).line else { return false }
        c = p.black ? 1 - l.white : l.white
    }
    return chance - c < 0.03
}

// MARK: Finding the better move, in the review
struct Finding { let index: Int, parent: Int, best: Move, chance: Double; var said = "", good: Bool?, over = false, busy = false }

extension Review.Class { var slip: Bool { [.inaccuracy, .mistake, .miss, .blunder].contains(self) } }
extension Session {
    /// The coach keeps the better move to itself until it is found or asked for.
    static func spoiler(_ s: String) -> String { s.replacing(#/\s?\S+ was best\.$/#, with: "").replacing(#/ with \S+\.?$/#, with: ".") }
    func findBetter(_ i: Int, show: Bool = false) {
        let line = game.mainline
        guard line.indices.contains(i), judged.indices.contains(i), let best = judged[i].best.first else { return }
        autoplay = false
        let parent = game.nodes[line[i]].parent; go(parent)
        let black = position.black; flipped = black
        finding = Finding(index: i, parent: parent, best: best, chance: black ? 1 - judged[i].chance : judged[i].chance, said: "\(position.san(game.nodes[line[i]].move)) is what was played. Look for something else.")
        if show { showBest() }
    }
    func showBest() { finding?.said = "The best move is \(finding.map { position.san($0.best) } ?? "")."; finding?.over = true; finding?.good = nil }
    func backToGame() { guard let f = finding else { return }; finding = nil; found.insert(f.index); go(game.mainline[f.index]) }
    func tryMove(_ m: Move) {
        guard let f = finding, !f.over, !f.busy else { return }
        let p = position, san = p.san(m)
        if m == game.nodes[game.mainline[f.index]].move { finding?.said = "\(san) is what was played. Look for something else."; finding?.good = false; return }
        finding?.busy = true; finding?.said = "Let me look at \(san)…"; finding?.good = nil
        Task {
            let ok = await goodTry(p, m, best: f.best, chance: f.chance)
            guard finding?.index == f.index else { return }
            finding?.busy = false; finding?.good = ok; finding?.over = ok
            finding?.said = ok ? "Yes, \(san)! \(m == f.best ? "That is the best move." : "That is just as good.")" : "\(san) is not it. Have another look."
        }
    }
}

// MARK: Opponents by level
struct Match { let level: Int, black: Bool; var over: String? }   // `black`: the reader has Black
let strengths: [(rating: Int, depth: Int, wild: Double)] = [(800, 2, 170), (1200, 5, 75), (1600, 8, 30)]

/// A move someone of that level could play: often the best, now and then a weaker one.
@MainActor func levelMove(_ e: Engine, _ p: Position, _ rating: Int) async -> Move? {
    let s = strengths.first { $0.rating == rating } ?? strengths[0]
    e.depthLimit = s.depth
    let r = await e.think(p, ms: 1000)
    let l = e.lines.compactMap { l in l.pv.first.map { (move: $0, score: Double((p.black ? -1 : 1) * (l.mate.map { $0 > 0 ? 10000 : -10000 } ?? l.cp))) } }
    guard let top = l.map(\.score).max() else { return r.move }
    let w = l.map { exp(($0.score - top) / s.wild) }; var x = Double.random(in: 0..<w.reduce(0, +))
    for (i, v) in w.enumerated() { x -= v; if x < 0 { return l[i].move } }
    return r.move
}
extension Session {
    func playLevel(_ rating: Int, black: Bool = .random()) {
        guard let path = EngineStore.shared.paths["Stockfish"] ?? Engine.path else { owner?.dialog = .engines; return }
        if owner?.tab == "Endgames" { owner?.tab = "Notation" }
        var h = Header(); let c = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        h.event = "Practice game"; h.date = Header.pack(date: "\(c.year!).\(c.month!).\(c.day!)"); h.white = black ? "Level \(rating)" : "You"; h.black = black ? "You" : "Level \(rating)"
        new(); setHeader(h); flipped = black; match = Match(level: rating, black: black)
        let e = Engine(path: path); e.multi = 8; opponent = e; engineBlack = !black; playedFrom = game.nodes.count; reply(first: true)
    }
    /// Ends the game when the position on the board does.
    func checkMatch() {
        guard let m = match, m.over == nil, opponent != nil, game.next(node) == nil else { return }
        let key = { (p: Position) in p.fen.split(separator: " ").prefix(4).joined(separator: " ") }
        if position.legalMoves().isEmpty { position.inCheck ? finish(position.black == m.black ? "Checkmate. Better luck next time." : "Checkmate. You won!", position.black ? "1-0" : "0-1") : finish("Stalemate. It is a draw.", "1/2-1/2") }
        else if (0..<64).count(where: { position.board[$0] != 0 }) == 2 { finish("Only the kings are left. It is a draw.", "1/2-1/2") }
        else if ([0] + game.path(to: node)).count(where: { key(game.position(at: $0)) == key(position) }) >= 3 { finish("The same position for the third time. It is a draw.", "1/2-1/2") }
    }
    func resign() { if let m = match { finish("You resigned.", m.black ? "1-0" : "0-1") } }
    private func finish(_ t: String, _ result: String) { stopPlaying(); match?.over = t; var h = game.header; h.result = result; setHeader(h) }
}
struct MatchBar: View {
    let session: Session
    var body: some View {
        if let m = session.match {
            VStack(alignment: .leading, spacing: 10) {
                Text(m.over ?? "You against Level \(m.level)").font(.system(size: 16, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if m.over == nil {
                        Button("Take Back") { session.takeBack() }.disabled(session.node < session.playedFrom + 1 || session.pondering)
                        Button("Resign") { session.resign() }
                        if session.pondering { ProgressView().controlSize(.small) }
                    } else {
                        Button("Review This Game") { session.match = nil; session.reviewGame() }.buttonStyle(ChunkyStyle(main: true)).disabled(session.game.mainline.isEmpty)
                        Button("Play Again") { if session.mayLeave() { session.playLevel(m.level, black: !m.black) } }.buttonStyle(ChunkyStyle())
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.cbIcon.opacity(0.1), in: .rect(cornerRadius: 12)).padding(10)
        }
    }
}

// MARK: Endgame practice
struct Ending { let name: String, fen: String, tip: String; var draw = false; var black: Bool { fen.hasSuffix("b") } }
let endings = [
    Ending(name: "Queen against king", fen: "8/8/8/4k3/8/8/8/3QK3 w", tip: "Push the king to the edge, then bring your own king closer."),
    Ending(name: "Rook against king", fen: "8/8/8/4k3/8/8/8/R3K3 w", tip: "Shrink the box around the king and use the opposition."),
    Ending(name: "Two bishops", fen: "8/8/8/4k3/8/8/8/2B1KB2 w", tip: "Drive the king into any corner."),
    Ending(name: "Bishop and knight", fen: "8/8/8/4k3/8/8/8/2B1K1N1 w", tip: "Mate only works in a corner of the bishop’s colour."),
    Ending(name: "King and pawn: win", fen: "4k3/8/4K3/4P3/8/8/8/8 w", tip: "Your king is ahead of the pawn. Win the key squares."),
    Ending(name: "King and pawn: hold", fen: "8/8/8/4k3/4P3/4K3/8/8 b", tip: "Keep the opposition and the pawn will not pass.", draw: true),
    Ending(name: "Lucena: build a bridge", fen: "1K1k4/1P6/8/8/8/8/r7/2R5 w", tip: "Give your king shelter with the rook on the fourth rank."),
    Ending(name: "Philidor: hold the draw", fen: "3k4/R7/8/3KP3/8/7r/8/8 b", tip: "Keep the king out with your rook on the sixth rank.", draw: true),
    Ending(name: "Queen against pawn", fen: "6K1/8/8/8/8/2k5/3p4/7Q w", tip: "Win time with checks and bring the king."),
    Ending(name: "Rook against pawn", fen: "8/8/8/2pk4/8/8/5K2/R7 w", tip: "Your king has to come back in time."),
    Ending(name: "Queen against rook", fen: "8/8/3k4/3r4/8/8/8/Q3K3 w", tip: "The hardest one: split the rook from its king."),
    Ending(name: "Réti’s draw", fen: "7K/8/k1P5/7p/8/8/8/8 w", tip: "Chase two things at once.", draw: true),
]
struct Drill { let index: Int; var moves = 0, said = "", good: Bool?, over = false, busy = false, slipped = false, hint: Move? }

/// Every move with its result for the side that plays it: 1, 0 or -1, from the tables on this Mac or those online.
@MainActor func tableMoves(_ p: Position) async -> [(move: Move, result: Int, distance: Int)] {
    if let l = Tablebase.moves(p) { return l.map { ($0.move, $0.result, $0.distance) } }
    guard let d = try? await Online.get("https://tablebase.lichess.ovh/standard", ["fen": p.fen]), let t = try? JSONDecoder().decode(Online.Table.self, from: d) else { return [] }
    // The category is for the side to move after it.
    return t.moves.compactMap { m in p.parseUCI(m.uci).map { ($0, m.category == "loss" ? 1 : m.category == "win" ? -1 : 0, abs(m.dtm ?? m.dtz ?? 0)) } }
}
func bestOf(_ l: [(move: Move, result: Int, distance: Int)]) -> Move? {
    l.min { a, b in a.result != b.result ? a.result > b.result : a.result > 0 ? a.distance < b.distance : a.distance > b.distance }?.move
}
extension Session {
    func startDrill(_ i: Int) {
        guard endings.indices.contains(i), let p = Position(fen: endings[i].fen + " - - 0 1"), drill != nil || mayLeave() else { return }
        new(p); flipped = endings[i].black; drill = Drill(index: i); owner?.tab = "Endgames"
    }
    func leaveDrill() { drill = nil; new() }
    private var myTurn: Bool { drill.map { position.black == endings[$0.index].black } ?? false }
    /// After a move of the reader's: judge it, then answer with the best defence.
    func drilled(_ m: Move, _ san: String) {
        guard let i = drill?.index else { return }
        clean(); drill?.moves += 1; drill?.hint = nil; drill?.said = ""; drill?.good = nil
        if drillOver() { return }
        drill?.busy = true; let p = position, goal = endings[i].draw ? 0 : 1
        Task {
            let l = await tableMoves(p)
            guard drill?.index == i, position == p else { return }
            defer { drill?.busy = false }
            if let r = l.map(\.result).max(), -r < goal { drill?.said = "\(san) lets \(goal == 1 ? "the win" : "the draw") slip."; drill?.good = false; drill?.over = true; drill?.slipped = true; return }
            var reply = bestOf(l)
            if reply == nil { let e = Engine(); reply = await e.think(p, ms: 600).move; if reply == nil, let s = e.problem { Library.shared.error = s }; e.stop() } else { try? await Task.sleep(for: .milliseconds(300)) }
            guard drill?.index == i, position == p, let reply else { return }
            defending = true; playMoves([reply]); defending = false; clean(); _ = drillOver()
        }
    }
    private func drillOver() -> Bool {
        guard let d = drill else { return true }
        let none = position.legalMoves().isEmpty, draw = endings[d.index].draw
        if none, position.inCheck { myTurn ? lost("Checkmate. Try it again.") : won("Checkmate. Well done!"); return true }
        if none || (0..<64).count(where: { position.board[$0] != 0 }) == 2 || d.moves >= 50 || draw && d.moves >= 25 { draw ? won("You held the draw. Well done!") : lost("It ended in a draw. Try it again."); return true }
        return false
    }
    private func lost(_ t: String) { drill?.said = t; drill?.good = false; drill?.over = true }
    private func won(_ t: String) {
        drill?.said = t; drill?.good = true; drill?.over = true
        var l = Set(UserDefaults.standard.array(forKey: "endings") as? [Int] ?? []); if let i = drill?.index { l.insert(i) }; UserDefaults.standard.set(l.sorted(), forKey: "endings")
    }
    func drillBack() { deleteMove(); clean(); drill?.moves -= 1; drill?.over = false; drill?.slipped = false; drill?.said = ""; drill?.good = nil }
    func drillHint() {
        guard myTurn, drill?.busy == false else { return }
        let p = position; drill?.busy = true
        Task {
            var m = bestOf(await tableMoves(p))
            if m == nil { let e = Engine(); m = await e.think(p, ms: 600).move; e.stop() }
            drill?.busy = false; if position == p { drill?.hint = m }
        }
    }
}
struct EndgamePanel: View {
    let session: Session
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let d = session.drill { active(d, endings[d.index]) } else { list }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var list: some View {
        let done = Set(UserDefaults.standard.array(forKey: "endings") as? [Int] ?? [])
        return VStack(alignment: .leading, spacing: 14) {
            Text("Endgame practice").font(.system(size: 22, weight: .bold))
            Text("Play the endings that decide games. The other side defends perfectly.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                ForEach(endings.indices, id: \.self) { i in
                    Button { session.startDrill(i) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: done.contains(i) ? "checkmark.circle.fill" : "target").font(.system(size: 20)).foregroundStyle(done.contains(i) ? Color.cbGreen : .cbIcon).frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) { Text(endings[i].name).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true); Text(endings[i].draw ? "Hold the draw" : "Win").font(.system(size: 12)).foregroundStyle(.secondary) }
                            Spacer(minLength: 0)
                        }.padding(12).frame(maxWidth: .infinity, minHeight: 60).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
                    }.buttonStyle(RibbonStyle(lit: false)).accessibilityLabel("\(endings[i].name), \(endings[i].draw ? "hold the draw" : "win")\(done.contains(i) ? ", done" : "")")
                }
            }
        }
    }
    @ViewBuilder private func active(_ d: Drill, _ e: Ending) -> some View {
        Text(d.said.isEmpty ? (e.draw ? "Hold the draw" : "Win this") : d.said).font(.system(size: 22, weight: .bold)).foregroundStyle(d.good.map { $0 ? Color.cbGreen : .cbRed } ?? .primary).fixedSize(horizontal: false, vertical: true)
        Text("\(Text(e.name + ".").bold()) \(e.tip)").font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 10) {
            if d.slipped { Button("Take It Back") { session.drillBack() }.buttonStyle(ChunkyStyle(main: true)) }
            if d.good == true, d.over, d.index + 1 < endings.count { Button("Next Endgame") { session.startDrill(d.index + 1) }.buttonStyle(ChunkyStyle(main: true)) }
            if !d.over { Button("Hint") { session.drillHint() }.buttonStyle(ChunkyStyle()).disabled(d.busy) }
            HStack(spacing: 10) { Button("Start Again") { session.startDrill(d.index) }.buttonStyle(ChunkyStyle()); Button("All Endgames") { session.leaveDrill() }.buttonStyle(ChunkyStyle()) }
        }.frame(maxWidth: 420)
    }
}

// MARK: Puzzles from your own games
private struct PuzzleBoard: NSViewRepresentable {
    let p: Position, last: Move?, hint: Move?, turned: Bool, on: Bool, play: (Int, Int) -> Void
    @AppStorage("board") var theme = "Wood"
    @AppStorage("pieces") var pieces = "Classic"
    @AppStorage("coordinates") var coordinates = true
    func makeNSView(context: Context) -> BoardNSView { BoardNSView() }
    func updateNSView(_ v: BoardNSView, context: Context) {
        v.position = p; v.last = last; v.turned = turned; v.coordinates = coordinates; v.hints = hint.map { [$0] } ?? []; v.canMove = on; v.onMove = play
        _ = (theme, pieces); v.update()
    }
}
struct PuzzlesView: View {
    @State private var queue: [CoachStore.Puzzle] = []
    @State private var now: CoachStore.Puzzle?
    @State private var board = Position.start
    @State private var last: Move?
    @State private var hint: Move?
    @State private var said = ""
    @State private var good: Bool?
    @State private var tried = false
    @State private var over = false
    @State private var busy = false
    @State private var right = 0
    @State private var finished = false
    private let store = CoachStore.shared
    private var all: [CoachStore.Puzzle] { Array(store.memory.puzzles.values) }
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: "My Puzzles", detail: "Mistakes from your reviewed games") { SearchPill() }
            if let now { solve(now) } else if all.isEmpty {
                ContentUnavailableView("No puzzles yet", systemImage: "target", description: Text("Review one of your own games. The moves you got wrong turn into puzzles here.")).frame(maxHeight: .infinity)
            } else { home }
        }
    }
    private var home: some View {
        let due = all.filter { CoachStore.due($0) }.sorted { $0.due < $1.due }
        return VStack(alignment: .leading, spacing: 18) {
            if finished { Text("\(right) right the first time").font(.system(size: 18, weight: .bold)) }
            Text("Each mistake comes back after 1, 3, 7 and 16 days, until you have solved it five times in a row.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 40) { Fact(value: "\(all.count)", name: "Puzzles"); Fact(value: "\(due.count)", name: "Due now"); Fact(value: "\(all.count { $0.box >= CoachStore.days.count })", name: "Solved for good") }
            Button(due.isEmpty ? "Nothing Due Today" : "Solve \(due.count)") { right = 0; queue = due; next() }.buttonStyle(ChunkyStyle(main: true)).frame(width: 260).disabled(due.isEmpty)
            Spacer()
        }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func solve(_ z: CoachStore.Puzzle) -> some View {
        let start = Position(fen: z.fen) ?? .start
        return HStack(alignment: .top, spacing: 24) {
            PuzzleBoard(p: board, last: last, hint: hint, turned: start.black, on: !over && !busy) { drop($0, $1) }.aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 14) {
                Text("\(start.black ? "Black" : "White") to move").font(.system(size: 22, weight: .bold))
                Text("You played \(z.played) here. Find something better.").font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                Text(z.from).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(said).font(.system(size: 16, weight: .semibold)).foregroundStyle(good.map { $0 ? Color.cbGreen : .cbRed } ?? .primary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 44, alignment: .topLeading)
                if over { Button(queue.isEmpty ? "Finish" : "Next") { next() }.buttonStyle(ChunkyStyle(main: true)).keyboardShortcut(.defaultAction) }
                else { Button("Show the Best Move") { mark(false); hint = start.parseUCI(z.best); said = "The best move is \(hint.map { start.san($0) } ?? z.best)."; good = nil; over = true }.buttonStyle(ChunkyStyle()).disabled(busy); Button("Stop") { now = nil; finished = false }.buttonStyle(.borderless) }
                Text("\(queue.count) more").font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(width: 260, alignment: .leading)
        }.padding(.horizontal, 28).padding(.bottom, 24)
    }
    private func next() {
        guard !queue.isEmpty else { now = nil; finished = true; return }
        let z = queue.removeFirst(); now = z; board = Position(fen: z.fen) ?? .start; last = nil; hint = nil; said = ""; good = nil; tried = false; over = false
    }
    private func mark(_ ok: Bool) { guard !tried, let now else { return }; tried = true; if ok { right += 1 }; store.answer(now, right: ok) }
    private func drop(_ f: Int, _ t: Int) {
        let fits = board.legalMoves(from: f).filter { Int($0.to) == t || $0.castle && board.board[t] == board.board[f] + 4 }
        guard let z = now, !fits.isEmpty else { return }
        let best = board.parseUCI(z.best), m = fits.first { $0 == best } ?? fits[0], p = board, san = p.san(m)
        busy = true; said = m == best ? "" : "Let me look at \(san)…"; good = nil
        Task {
            let ok = await goodTry(p, m, best: best, chance: z.chance)
            guard now?.id == z.id else { return }
            busy = false; good = ok; mark(ok); said = ok ? "Yes, \(san)!" : "\(san) is not it. Try again."
            if ok { board = p.after(m); last = m; over = true }
        }
    }
}

// MARK: Progress over time
struct ProgressPage: View {
    private var games: [CoachStore.Kept] { CoachStore.shared.memory.games.values.sorted { ($0.date, $0.at) < ($1.date, $1.at) } }
    var body: some View {
        let l = games, acc = CoachStore.mean(l.compactMap(\.accuracy)), rate = CoachStore.mean(l.compactMap { $0.rating.map(Double.init) })
        VStack(spacing: 0) {
            ReportHeader(title: "My Progress", detail: "From your reviewed games") { SearchPill() }
            if l.isEmpty { ContentUnavailableView("No reviewed games yet", systemImage: "chart.xyaxis.line", description: Text("Review your own games and your accuracy, rating and habits show up here.")).frame(maxHeight: .infinity) }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 40) {
                            Fact(value: "\(l.count)", name: "Reviewed games"); Fact(value: acc.map { String(format: "%.1f", $0) } ?? "–", name: "Accuracy")
                            Fact(value: rate.map { "\(Int($0.rounded()))" } ?? "–", name: "Game Rating"); Fact(value: String(format: "%.1f", Double(l.reduce(0) { $0 + $1.blunders }) / Double(l.count)), name: "Blunders a game")
                        }
                        let s = CoachStore.sentences(l)
                        if !s.isEmpty { Card(title: "Your habits") { ForEach(s, id: \.self) { Label($0, systemImage: "arrow.right.circle.fill").font(.system(size: 14)).symbolRenderingMode(.hierarchical).fixedSize(horizontal: false, vertical: true) } } }
                        if l.count > 1 {
                            chart("Accuracy", l.map(\.accuracy), .cbGreen, 0...100)
                            chart("Game Rating", l.map { $0.rating.map(Double.init) }, .cbIcon, nil)
                        }
                        Card(title: "Accuracy by phase") {
                            ForEach(Review.Phase.allCases.indices, id: \.self) { i in
                                if let v = CoachStore.mean(l.compactMap { $0.phases[i] }) {
                                    HStack(spacing: 12) { Text(Review.Phase.allCases[i].rawValue.capitalized).frame(width: 90, alignment: .leading); ProgressView(value: v, total: 100).tint(.cbGreen); Text("\(Int(v.rounded()))").monospacedDigit().frame(width: 30, alignment: .trailing) }
                                }
                            }
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 28)
                }
            }
        }
    }
    @ViewBuilder private func chart(_ t: String, _ v: [Double?], _ c: Color, _ range: ClosedRange<Double>?) -> some View {
        let pts = v.enumerated().compactMap { i, x in x.map { (i + 1, $0) } }
        if pts.count > 1 {
            let lo = pts.map(\.1).min()!, hi = pts.map(\.1).max()!
            Card(title: t, note: "Oldest to newest") {
                Chart(pts, id: \.0) { LineMark(x: .value("Game", $0.0), y: .value(t, $0.1)).foregroundStyle(c); PointMark(x: .value("Game", $0.0), y: .value(t, $0.1)).foregroundStyle(c).symbolSize(24) }
                    .chartYScale(domain: range ?? (lo - 100)...(hi + 100)).chartXAxis(.hidden).frame(height: 150)
            }
        }
    }
}

// MARK: Sharing
@MainActor enum Share {
    static func summary(_ s: Session) {
        guard let r = s.reviewed else { return }
        let v = ImageRenderer(content: ShareCard(session: s, r: r)); v.scale = 2
        if let c = v.cgImage { save([(c, 0)], name: gameTitle(s.game.header) + " review", type: .png) }
    }
    /// The position before a key move, the move, and for a slip what was better.
    static func moment(_ s: Session) {
        guard let r = s.reviewed, let i = s.reviewIndex else { return }
        let e = r.entries[i], p = s.game.position(at: s.game.nodes[s.node].parent), best = s.judged.indices.contains(i) ? s.judged[i].best.first : nil, san = p.san(e.move)
        // ponytail: the piece jumps from square to square, draw it in between if a slide is wanted
        var f: [(CGImage?, Double)] = [(frame(p, nil, nil, nil, s.flipped, "\(p.black ? "Black" : "White") to move"), 1.2), (frame(p.after(e.move), e.move, (e.kind, Int(e.move.to)), nil, s.flipped, Coach.title(e.kind, san), e.kind), 2)]
        if e.kind.slip, let best { f.append((frame(p, nil, nil, best, s.flipped, "Better was \(p.san(best))"), 2.6)) }
        save(f.compactMap { c, t in c.map { ($0, t) } }, name: "\(gameTitle(s.game.header)) \(san)", type: .gif)
    }
    private static func frame(_ p: Position, _ last: Move?, _ badge: (kind: Review.Class, square: Int)?, _ hint: Move?, _ turned: Bool, _ title: String, _ kind: Review.Class? = nil) -> CGImage? {
        let b = BoardNSView(frame: NSRect(x: 0, y: 0, width: 480, height: 480)); b.appearance = NSAppearance(named: .aqua)
        b.position = p; b.last = last; b.turned = turned; b.badge = badge; b.hints = hint.map { [$0] } ?? []
        guard let rep = b.bitmapImageRepForCachingDisplay(in: b.bounds) else { return nil }
        b.cacheDisplay(in: b.bounds, to: rep); let i = NSImage(size: b.bounds.size); i.addRepresentation(rep)
        let v = ImageRenderer(content: VStack(spacing: 0) {
            HStack(spacing: 10) { if let kind { Badge(kind: kind, size: 28) }; Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.6) }.padding(.horizontal, 16).frame(width: 480, height: 80)
            Image(nsImage: i).resizable().frame(width: 480, height: 480)
        }.background(.white)); v.scale = 1
        return v.cgImage
    }
    private static func save(_ l: [(CGImage, Double)], name: String, type: UTType) {
        let p = NSSavePanel(); p.allowedContentTypes = [type]; p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + (type.preferredFilenameExtension ?? "png")
        guard p.runModal() == .OK, let u = p.url else { return }
        guard let d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, l.count, nil) else { Library.shared.error = "The picture could not be saved."; return }
        if type == .gif { CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary) }
        for (c, t) in l { CGImageDestinationAddImage(d, c, type == .gif ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: t]] as CFDictionary : nil) }
        if CGImageDestinationFinalize(d) { NSWorkspace.shared.activateFileViewerSelecting([u]) } else { Library.shared.error = "The picture could not be saved." }
    }
}
private struct ShareCard: View {
    let session: Session, r: Review
    var body: some View {
        let h = session.game.header
        VStack(spacing: 14) {
            Text(gameTitle(h)).font(.system(size: 24, weight: .bold)).lineLimit(2).multilineTextAlignment(.center)
            Text([h.event, h.dateText, h.result == "1/2-1/2" ? "½–½" : h.result].filter { !$0.isEmpty && $0 != "*" }.joined(separator: "   ")).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            if session.game.profile.count > 1 { EvalGraph(session: session, review: r, height: 90) }
            line("Accuracy", r.white.map { String(format: "%.1f", $0) } ?? "–", r.black.map { String(format: "%.1f", $0) } ?? "–")
            line("Game Rating", r.rating(black: false).map(String.init) ?? "–", r.rating(black: true).map(String.init) ?? "–")
            Divider()
            ForEach([Review.Class.brilliant, .great, .best, .inaccuracy, .mistake, .miss, .blunder], id: \.self) { k in
                HStack { Text("\(r.count(k, black: false))").frame(width: 90); Spacer(); Badge(kind: k, size: 22); Text(k.name).frame(width: 90, alignment: .leading); Spacer(); Text("\(r.count(k, black: true))").frame(width: 90) }.font(.system(size: 16, weight: .semibold))
            }
            Text("ChessAic Reader").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
        }.padding(28).frame(width: 540).background(.white).environment(\.colorScheme, .light)
    }
    private func line(_ t: String, _ a: String, _ b: String) -> some View {
        HStack { Text(a).frame(width: 90, height: 34).background(Color(white: 0.94), in: .rect(cornerRadius: 9)); Spacer(); Text(t).font(.system(size: 15)); Spacer(); Text(b).foregroundStyle(.white).frame(width: 90, height: 34).background(Color(white: 0.2), in: .rect(cornerRadius: 9)) }.font(.system(size: 17, weight: .bold))
    }
}

// MARK: Online games that keep themselves up to date
struct OnlineSource: Identifiable {
    let url: URL, name: String, chessCom: Bool
    var id: URL { url }
    init?(_ u: URL) {
        guard let m = u.deletingPathExtension().lastPathComponent.wholeMatch(of: #/(.+) \((Lichess|Chess\.com)\)( \d+)?/#) else { return nil }
        url = u; name = String(m.1); chessCom = m.2 == "Chess.com"
    }
}
extension Library {
    var sources: [OnlineSource] { databases.compactMap(OnlineSource.init) }
    static var followed: [String] { get { UserDefaults.standard.stringArray(forKey: "follow") ?? [] } set { UserDefaults.standard.set(newValue, forKey: "follow") } }
    private func key(_ g: Game) -> String { ([g.header.white, g.header.black] + g.mainline.map { g.nodes[$0].move.uci }).joined(separator: "|") }

    /// Adds the games played since the newest one in the database; says how many there were.
    func fetchNew(_ s: OnlineSource) async throws -> Int {
        guard let m = model(s.url) else { return 0 }
        let newest = (0..<m.db.count).map { m.db.header($0).date }.max() ?? 0
        let c = DateComponents(year: newest >> 9 & 0xfff, month: max(newest >> 5 & 15, 1), day: max(newest & 31, 1)), since = (newest > 0 ? Calendar(identifier: .gregorian).date(from: c) : nil)?.addingTimeInterval(-2 * 86400) ?? .distantPast
        let s8 = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: since), from = since == .distantPast ? 0 : s8.year! << 9 | s8.month! << 5 | s8.day!
        let text = try await onlineGames(s.name, chessCom: s.chessCom, count: 5000, since: since == .distantPast ? nil : since) { _, _ in true }
        let known = Set((0..<m.db.count).filter { m.db.header($0).date >= from }.compactMap { try? m.db.game($0) }.map(key)), new = PGN.parse(text).filter { !known.contains(key($0)) }
        if !new.isEmpty { try m.append(new) }
        return new.count
    }
    func update(_ s: OnlineSource) {
        guard job == nil else { return }
        let j = Job("Looking for new games of “\(s.name)”"); job = j
        Task {
            do { let n = try await fetchNew(s); j.detail = n == 0 ? "No new games" : n == 1 ? "1 new game" : "\(n) new games"; j.fraction = 1; try? await Task.sleep(for: .seconds(1.6)) } catch { self.error = error.localizedDescription }
            job = nil
        }
    }
    /// Looks now and then for new games of the players that are followed. Quiet: the next round tries again.
    func follow() async {
        while !Task.isCancelled {
            for s in sources where Self.followed.contains(s.url.path) { _ = try? await fetchNew(s) }
            try? await Task.sleep(for: .seconds(1800))
        }
    }
    /// Public games as PGN, the newest first. `step` gets how many there are, and stops it with false.
    func onlineGames(_ name: String, chessCom: Bool, count: Int, since: Date? = nil, _ step: (Int, String) -> Bool) async throws -> String {
        guard let safe = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) else { throw CBError("“\(name)” is not a user name.") }
        guard chessCom else {
            _ = step(0, "Lichess sends about 20 games a second")
            return String(decoding: try await Online.get("https://lichess.org/api/games/user/\(safe)", ["max": "\(count)"].merging(since.map { ["since": "\(Int($0.timeIntervalSince1970 * 1000))"] } ?? [:]) { a, _ in a }), as: UTF8.self)
        }
        struct A: Decodable { let archives: [String] }
        let month = since.map { let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: $0); return String(format: "%04d/%02d", c.year!, c.month!) } ?? ""
        var out = "", n = 0
        for a in try JSONDecoder().decode(A.self, from: await Online.get("https://api.chess.com/pub/player/\(safe.lowercased())/games/archives")).archives.reversed() where n < count {
            guard a.hasPrefix("https://api.chess.com/"), String(a.suffix(7)) >= month else { continue }
            let t = PGN.parse(String(decoding: try await Online.get(a + "/pgn"), as: UTF8.self)).prefix(count - n)
            out += t.map(PGN.write).joined(separator: "\n") + "\n"; n += t.count
            if !step(n, "\(n) games") { break }
        }
        return out
    }
}
