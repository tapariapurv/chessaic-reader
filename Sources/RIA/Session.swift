import AppKit
import CBCore
import SwiftUI

/// One game on a board: what is shown, where the user is, and everything that acts on it.
@MainActor @Observable final class Session {
    private static let all = NSHashTable<Session>.weakObjects()
    init() { Self.all.add(self) }
    /// True while a game of this file is on some board: its number must stay right.
    static func open(_ u: URL) -> Bool { all.allObjects.contains { $0.index != nil && ($0.database?.db as? PGNDatabase)?.url == u } }
    private(set) var game = Game() { didSet { revision += 1 } }
    private(set) var revision = 0
    var node = 0 { didSet { if node != oldValue { moved() } } }
    private(set) var position = Position.start
    private(set) var database: DatabaseModel?
    private(set) var index: Int?
    private(set) var text: GuidingText?
    private(set) var video: VideoModel?
    private(set) var edited = false
    // The coach: verdicts behind the review, the slip being solved, those already solved, a game against a level, an endgame.
    @ObservationIgnored var judged: [MoveVerdict] = []
    var finding: Finding?
    var found: Set<Int> = []
    var match: Match?
    var drill: Drill?
    @ObservationIgnored var defending = false   // the move being played is the other side's
    func clean() { edited = false }             // practice positions need no saving
    private(set) var hasContent = false
    var flipped = false
    var choosing: (from: Int, to: Int)?          // waiting for the promotion piece
    private(set) var kibitzers: [Engine] = []
    // Full analysis and a game against the engine, see Analysis.swift.
    var analysis: Double?
    var review: Review?
    var remarks: [Int: String] = [:]             // the model's comments on the moves
    var remarker: Task<Void, Never>?
    var remarkProblem: String?
    var walking = false                          // the review shows the moves, not the summary
    var analyst: Task<Void, Never>?
    var graph = true
    private(set) var meter: Engine?              // feeds the evaluation bar and the best move arrows, a second for each position
    var bar = false { didSet { runMeter() } }
    var hints = false { didSet { runMeter() } }
    /// The best move here and the best answer to it, once the engine has looked at this position.
    var bestMoves: ArraySlice<Move> { if let f = finding { return f.over ? [f.best] : [] }; if let h = drill?.hint { return [h] }; return hints && frozen == nil && meter?.position == position ? meter?.lines.first?.pv.prefix(2) ?? [] : [] }
    var opponent: Engine?
    var engineBlack = true
    var playedFrom = 0  // moves from here on belong to the game against the engine
    var pondering = false
    weak var owner: WindowState?                 // the board window, for keys that open a dialog or tab
    var frozen: Position?                        // calculation training: the board stays as it was
    var training = false { didSet { quizMessage = "" } } // the moves to come are hidden and must be found
    private var player: Timer?
    var autoplay = false { didSet { player?.invalidate(); if autoplay { player = .scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } } } } }
    private func step() { if game.next(node) == nil { autoplay = false } else { forward(); if owner?.tab == "Review", let r = reviewed, let i = reviewIndex, r.entries[i].kind.slip, !found.contains(i) { autoplay = false } } }

    // Training: moves after `quiz` stay hidden until it is solved.
    private(set) var quiz: Training?
    private(set) var hintsShown = 0
    private(set) var quizMessage = ""
    private var solved: Set<Int> = []

    // MARK: Opening

    private func reset() {
        video?.close(); video = nil; text = nil; autoplay = false; choosing = nil; solved = []; edited = false; undo = []; redo = []; hasContent = true; frozen = nil; training = false
        stopAnalysis(); stopPlaying(); hush(); review = nil; judged = []; finding = nil; found = []; match = nil; drill = nil
    }
    func open(_ m: DatabaseModel, _ i: Int) {
        do {
            if m.db.header(i).isText { let t = try m.db.text(i); reset(); text = t; show(Game(), at: 0) }
            else { let g = try m.db.game(i); reset(); show(g, at: 0) }
            database = m; index = i
            UserDefaults.standard.set([m.id.path, "\(i)"], forKey: "last")
        } catch { Library.shared.error = error.localizedDescription }
    }
    func play(_ u: URL) {
        reset(); show(Game(), at: 0); index = nil
        video = VideoModel(u, session: self)
    }
    func new(_ start: Position = .start) { reset(); var g = Game(); g.start = start; index = nil; database = nil; show(g, at: 0) }
    func load(_ g: Game) { reset(); index = nil; database = nil; show(g, at: 0) }
    func closeVideo() { video?.close(); video = nil }
    /// Goes to the neighbouring entry of the list.
    func neighbour(_ d: Int) {
        guard let m = database, let index, let k = m.rows.firstIndex(of: index), m.rows.indices.contains(k + d) else { return }
        open(m, m.rows[k + d])
    }
    private func show(_ g: Game, at n: Int) { game = g; node = g.nodes.indices.contains(n) ? n : 0; moved() }

    private func moved() {
        position = game.position(at: node)
        kibitzers.forEach { $0.analyse(position) }; meter?.analyse(position)
        if let f = finding, node != f.parent { finding = nil }
        if match != nil { checkMatch() }
        if opponent != nil { reply() }
        quiz = nil; hintsShown = 0; quizMessage = ""
        if video == nil, !solved.contains(node) {
            for case .training(let t) in game.nodes[node].notes { quiz = t }
        }
    }

    // MARK: Moving about

    func forward() { if let n = game.next(node), quiz == nil { leaveVideo(); node = n; click() } }
    func back() { if node > 0 { leaveVideo(); node = game.nodes[node].parent } }
    func toStart() { leaveVideo(); node = 0 }
    func toEnd() { leaveVideo(); node = game.end(from: node) }
    func go(_ n: Int) { leaveVideo(); node = n }
    private func leaveVideo() { if let video, video.follows { video.follows = false; if owner?.away != true { video.player.pause() } } }
    private func click() { if UserDefaults.standard.bool(forKey: "sounds") { NSSound(named: "Tink")?.stop(); NSSound(named: "Tink")?.play() } }

    func apply(_ a: SyncEvent.Action) {
        switch a {
        case .load(let g, let n): show(g, at: n)
        case .goto(let n): if game.nodes.indices.contains(n) { node = n }
        case .play(let m): node = game.play(Sync.complete(m, position), at: node)
        case .notes(let l): game.nodes[node].notes = l
        }
    }

    /// The user moved a piece on the board.
    func drop(_ f: Int, _ t: Int, promo: Int? = nil) {
        let fits = position.legalMoves(from: f).filter { Int($0.to) == t || $0.castle && position.board[t] == position.board[f] + 4 }
        guard !fits.isEmpty else { return }
        if fits.count > 1, promo == nil { choosing = (f, t); return }
        let m = fits.first { Int($0.promo) == promo ?? 0 } ?? fits[0]
        choosing = nil
        if finding != nil { return tryMove(m) }
        if let d = drill, !defending {
            guard !d.over, !d.busy, game.next(node) == nil, position.black == endings[d.index].black else { return }
            let san = position.san(m); defer { drilled(m, san) }
        }
        if let q = quiz { return answer(m, q) }
        if training, game.next(node) != nil {
            if let c = game.nodes[node].children.first(where: { game.nodes[$0].move == m }) { let s = position.san(m); go(c); quizMessage = "\(s) is right."; click() }
            else { quizMessage = "\(position.san(m)) was not played. Try again."; NSSound.beep() }
            return
        }
        leaveVideo()
        let isNew = !game.nodes[node].children.contains { game.nodes[$0].move == m }
        if isNew { change { g in _ = g.play(m, at: self.node) }; node = game.nodes[node].children.last! } else { node = game.play(m, at: node) }
        click()
    }
    func playMoves(_ l: [Move]) { for m in l { drop(Int(m.from), Int(m.to), promo: m.promo == 0 ? nil : Int(m.promo)) } }

    private func answer(_ m: Move, _ q: Training) {
        let hit = q.solutions.first { $0.move.map { $0.from == m.from && $0.to == m.to } ?? false }
        let right = hit.map { $0.points > 0 } ?? (q.solutions.isEmpty && game.next(node).map { game.nodes[$0].move == m } ?? false)
        if right { quizMessage = hit?.feedback.isEmpty == false ? hit!.feedback : "Correct."; let s = quizMessage; reveal(); quizMessage = s }
        else { quizMessage = hit?.feedback.isEmpty == false ? hit!.feedback : "\(position.san(m)) is not the solution. Try again."; NSSound.beep() }
    }
    func hint() { if let q = quiz { hintsShown = min(hintsShown + 1, q.hints.count) } }
    func reveal() { solved.insert(node); quiz = nil }

    // MARK: Kibitzers

    func addKibitzer(_ path: String? = nil) { let e = Engine(path: path); kibitzers.append(e); e.start(position) }
    let monte = MonteCarlo()
    func removeKibitzer(_ e: Engine) { e.stop(); kibitzers.removeAll { $0 === e } }
    func removeKibitzers() { kibitzers.forEach { $0.stop() }; kibitzers = [] }
    func toggleKibitzer() { if let e = kibitzers.first { removeKibitzer(e) } else { addKibitzer() } }
    private func runMeter() {
        guard bar || hints else { meter?.stop(); meter = nil; return }
        guard meter == nil else { return }
        guard Engine.path != nil else { if bar { bar = false }; if hints { hints = false }; owner?.dialog = .engines; return }
        let e = Engine(ms: 1000); meter = e; e.start(position)
    }
    func moreLines(_ d: Int) {
        let n = min(max(UserDefaults.standard.integer(forKey: "multipv") + d, 1), 8); UserDefaults.standard.set(n, forKey: "multipv")
        for e in kibitzers where e.running { e.stop(); e.start(position) }
    }
    /// The window is gone.
    func end() { video?.close(); video = nil; autoplay = false; removeKibitzers(); monte.stop(); bar = false; hints = false; stopAnalysis(); stopPlaying(); hush() }

    // MARK: Editing

    private var undo: [(Game, Int)] = []
    private var redo: [(Game, Int)] = []
    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }
    func change(_ f: (inout Game) -> Void) {
        undo.append((game, node)); redo = []
        if undo.count > 200 { undo.removeFirst() }
        f(&game); edited = true; hasContent = true
        if node >= game.nodes.count { node = 0 }
    }
    func undoEdit() { if let (g, n) = undo.popLast() { redo.append((game, node)); show(g, at: n) } }
    func redoEdit() { if let (g, n) = redo.popLast() { undo.append((game, node)); show(g, at: n) } }

    func toggle(symbol n: Int) {
        change { g in
            // Move marks (1–9) and judgements each allow one at a time.
            var l = g.nodes[self.node].notes.flatMap { a -> [Int] in if case .symbols(let s) = a { return s }; return [] }
            let had = l.contains(n)
            l.removeAll { ($0 < 10) == (n < 10) }
            if !had { l.append(n); l.sort() }
            g.nodes[self.node].notes.removeAll { if case .symbols = $0 { return true }; return false }
            if !l.isEmpty { g.nodes[self.node].notes.insert(.symbols(l), at: 0) }
        }
    }
    func comment(before: Bool) -> String { texts(game.nodes[node].notes, before: before).joined(separator: " ") }
    func setComment(_ s: String, before: Bool) {
        guard s != comment(before: before) else { return }
        let shown = texts(game.nodes[node].notes, before: before)   // comments in other languages stay
        change { g in
            g.nodes[self.node].notes.removeAll { if case .text(let t, _, before) = $0 { return shown.contains(t) }; return false }
            if !s.isEmpty { g.nodes[self.node].notes.append(.text(s, lang: 7, before: before)) }
        }
    }
    func mark(_ from: Int, _ to: Int, color: Int) {
        change { g in
            var sq: [(color: Int, square: Int)] = [], ar: [(color: Int, from: Int, to: Int)] = []
            for a in g.nodes[self.node].notes { if case .squares(let l) = a { sq += l }; if case .arrows(let l) = a { ar += l } }
            if from == to { if sq.contains(where: { $0 == (color, from) }) { sq.removeAll { $0.square == from } } else { sq.removeAll { $0.square == from }; sq.append((color, from)) } }
            else if ar.contains(where: { $0 == (color, from, to) }) { ar.removeAll { $0 == (color, from, to) } } else { ar.removeAll { $0.from == from && $0.to == to }; ar.append((color, from, to)) }
            g.nodes[self.node].notes.removeAll { switch $0 { case .squares, .arrows: return true; default: return false } }
            if !sq.isEmpty { g.nodes[self.node].notes.append(.squares(sq)) }
            if !ar.isEmpty { g.nodes[self.node].notes.append(.arrows(ar)) }
        }
    }
    /// Deletes the variation that holds the current move.
    func deleteVariation() {
        var n = node
        while n > 0, game.nodes[game.nodes[n].parent].children.first == n { n = game.nodes[n].parent }
        if n == 0 { NSSound.beep() } else { node = n; deleteMove() }
    }
    func deleteRemaining() { let l = game.nodes[node].children; if !l.isEmpty { change { g in l.forEach { g.delete($0) } } } }
    func deletePrevious() {
        guard node > 0 else { return }
        let n = node
        change { g in
            var h = Game(); h.header = g.header; h.start = g.position(at: n); h.nodes[0].notes = g.nodes[n].notes
            var todo = [(n, 0)]
            while let (a, b) = todo.popLast() { for c in g.nodes[a].children { let k = h.play(g.nodes[c].move, at: b); h.nodes[k].notes = g.nodes[c].notes; todo.append((c, k)) } }
            g = h
        }
        node = 0; moved()
    }
    /// Back to the move where the current variation starts.
    func leaveVariation() {
        var n = node
        while n > 0, game.nodes[game.nodes[n].parent].children.first == n { n = game.nodes[n].parent }
        if n > 0, let main = game.nodes[game.nodes[n].parent].children.first { go(main) }
    }
    func go(move number: Int) {
        var p = game.start
        for n in game.mainline { if p.fullmove == number { return go(n) }; p.apply(game.nodes[n].move) }
        toEnd()
    }
    func deleteMove() { guard node > 0 else { return }; let n = node, p = game.nodes[n].parent; change { $0.delete(n) }; node = min(p, game.nodes.count - 1) }
    func promote() { guard node > 0 else { return }; let line = game.path(to: node).map { game.nodes[$0].move }; change { $0.promote(self.node) }; refind(line) }
    func clearNotes() { change { g in for i in g.nodes.indices { g.nodes[i].notes = [] } } }
    func clearVariations() {
        let line = game.path(to: node).map { game.nodes[$0].move }
        change { g in
            var h = Game(); h.header = g.header; h.start = g.start; h.nodes[0].notes = g.nodes[0].notes
            var at = 0
            for n in g.mainline { at = h.play(g.nodes[n].move, at: at); h.nodes[at].notes = g.nodes[n].notes }
            g = h
        }
        refind(line)
    }
    /// Leaves the bare moves, as one step for Undo.
    func clearAll() {
        let line = game.path(to: node).map { game.nodes[$0].move }
        change { g in
            var h = Game(); h.header = g.header; h.start = g.start
            var at = 0
            for n in g.mainline { at = h.play(g.nodes[n].move, at: at) }
            g = h
        }
        refind(line)
    }
    private func refind(_ line: [Move]) {
        var n = 0
        for m in line { guard let c = game.nodes[n].children.first(where: { game.nodes[$0].move == m }) else { break }; n = c }
        node = n; moved()
    }
    func setHeader(_ h: Header) { change { $0.header = h } }

    /// Saves in place for PGN games, otherwise adds the game to My Games.
    func save() {
        do {
            if let index, let p = database?.db as? PGNDatabase { try p.save(game, at: index); database?.reload() }
            else if let m = Library.shared.model(Library.myGames) {
                try m.append([game]); database = m; index = m.db.count - 1
            }
            edited = false
        } catch { Library.shared.error = error.localizedDescription }
    }
    /// True when it is fine to replace the game on the board.
    func mayLeave(cancel: Bool = true) -> Bool {
        guard edited else { return true }
        let a = NSAlert()
        a.messageText = "Save the changes to this game?"
        a.informativeText = database?.db is PGNDatabase ? "The game is saved in “\(database!.title)”." : "The game is saved in “My Games”."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Don’t Save"); if cancel { a.addButton(withTitle: "Cancel") }
        switch a.runModal() { case .alertFirstButtonReturn: save(); return !edited; case .alertSecondButtonReturn: edited = false; return true; default: return false }
    }
}

let languageNames = [(0, "English"), (1, "German"), (2, "French"), (3, "Spanish"), (4, "Italian"), (5, "Dutch"), (6, "Portuguese"), (12, "Polish"), (18, "Greek")]

/// Comments in the chosen language and those for any language; when there are none, the first language that has some.
func texts(_ notes: [Annotation], before: Bool) -> [String] {
    let all = notes.compactMap { a -> (Int, String)? in if case .text(let t, let l, before) = a { return (l, t) }; return nil }
    let wish = UserDefaults.standard.integer(forKey: "language")
    let l = all.contains { $0.0 == wish } ? wish : all.first { $0.0 != 7 }?.0
    return all.filter { $0.0 == 7 || $0.0 == l }.map(\.1)
}
