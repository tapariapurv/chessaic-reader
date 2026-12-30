import CBCore
import SwiftUI

/// Many quick engine games from one position. How they end shows which side is easier to play, which one number does not.
@MainActor @Observable final class MonteCarlo {
    private(set) var position: Position?
    private(set) var games: [Playout] = []
    private(set) var running = false
    private(set) var problem: String?
    /// Thinking time for each move, in milliseconds.
    var pace = 30
    private var engines: [Engine] = []
    private var tasks: [Task<Void, Never>] = []
    static let most = 2000

    var white: Int { games.count { $0.result == 1 } }
    var draws: Int { games.count { $0.result == 0 } }
    var black: Int { games.count { $0.result == -1 } }
    /// White's score, from 0 to 1, and how far off it may well be (95 of 100 times it is closer).
    var score: (Double, Double) {
        let n = Double(max(1, games.count)), s = (Double(white) + Double(draws) / 2) / n
        return (s, 1.96 * (max(0.0025, (Double(white) + Double(draws) / 4) / n - s * s) / n).squareRoot())
    }
    /// The first moves the games began with, for the side to move.
    var moves: [BookMove] {
        var d: [Move: BookMove] = [:]
        for g in games {
            guard let m = g.moves.first, let r = g.result else { continue }
            let mine = position?.black == true ? -r : r
            d[m, default: BookMove(move: m)].games += 1
            if mine > 0 { d[m]!.wins += 1 } else if mine < 0 { d[m]!.losses += 1 } else { d[m]!.draws += 1 }
        }
        return d.values.sorted { $0.games > $1.games }
    }
    /// The line the games followed most often.
    var common: [Move] {
        var l = games[...].map { $0.moves }, out: [Move] = []
        while out.count < 16 {
            let i = out.count, g = Dictionary(grouping: l.filter { $0.count > i }, by: { $0[i] })
            guard let best = g.max(by: { $0.value.count < $1.value.count }), best.value.count >= 3 else { break }
            out.append(best.key); l = best.value
        }
        return out
    }

    func start(_ p: Position) {
        stop(); games = []; position = p; problem = nil
        if Playout(p).result != nil { problem = "This position is already decided."; return }
        guard Engine.path != nil else { problem = "No engine is set up. Choose Engine Management in the Analysis ribbon and get Stockfish."; return }
        running = true
        engines = (0..<max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 3))).map { _ in let e = Engine(); e.threads = 1; e.multi = 4; e.depthOfLine = 1; return e }
        tasks = engines.map { e in Task { await self.play(p, e) } }
    }
    private func play(_ p: Position, _ e: Engine) async {
        while !Task.isCancelled && games.count < Self.most {
            var g = Playout(p)
            while g.result == nil {
                e.multi = g.moves.count < 12 ? 4 : 1
                guard await e.think(g.position, ms: pace).move != nil, !Task.isCancelled else { if !Task.isCancelled { problem = e.problem; stop() }; return }
                let s = g.position.black ? -1 : 1
                let l = e.lines.compactMap { x in x.pv.first.map { (move: $0, cp: x.mate.map { ($0 * s > 0 ? 1 : -1) * (10000 - min(99, abs($0))) } ?? x.cp * s) } }
                if l.isEmpty { return }
                g.play(l, roll: .random(in: 0..<1))
            }
            if !Task.isCancelled { games.append(g) }
        }
        if !Task.isCancelled { stop() }
    }
    func stop() { running = false; tasks.forEach { $0.cancel() }; engines.forEach { $0.stop() }; tasks = []; engines = [] }
}

struct MonteCarloPanel: View {
    let session: Session
    var body: some View {
        @Bindable var m = session.monte
        let here = m.position == session.position, p = m.position ?? session.position
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if m.running { Button("Stop", systemImage: "stop.fill") { m.stop() } }
                else { Button(m.games.isEmpty || !here ? "Play Games from Here" : "Start Again", systemImage: "play.fill") { m.start(session.position) }.buttonStyle(.borderedProminent) }
                Picker("Speed", selection: $m.pace) { Text("Fast").tag(30); Text("Better play").tag(80); Text("Best play").tag(200) }.fixedSize().disabled(m.running)
                Spacer()
                if m.running && !here { Button("Use This Position") { m.start(session.position) } }
                Text(m.games.isEmpty ? "" : "\(m.games.count) games").foregroundStyle(.secondary).monospacedDigit()
            }.padding(10)
            Divider()
            if let t = m.problem { note(t) }
            else if m.games.isEmpty { m.running ? AnyView(Waiting(text: "The first games are being played…")) : AnyView(note("The engine plays hundreds of quick games against itself from this position. You see how often each side wins, and which first moves do best.")) }
            else { results(m, p, here) }
        }
    }
    private func note(_ t: String) -> some View { Text(t).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity) }
    @ViewBuilder private func results(_ m: MonteCarlo, _ p: Position, _ here: Bool) -> some View {
        let n = Double(m.games.count), (s, off) = m.score, line = m.common
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Fact(value: "\(Int((Double(m.white) * 100 / n).rounded())) %", name: "White wins").frame(maxWidth: .infinity, alignment: .leading)
                Fact(value: "\(Int((Double(m.draws) * 100 / n).rounded())) %", name: "Draws").frame(maxWidth: .infinity, alignment: .leading)
                Fact(value: "\(Int((Double(m.black) * 100 / n).rounded())) %", name: "Black wins").frame(maxWidth: .infinity, alignment: .leading)
                Fact(value: String(format: "%.0f ± %.0f %%", s * 100, off * 100), name: "White's score").frame(maxWidth: .infinity, alignment: .leading)
            }
            ResultBar(win: m.white, draw: m.draws, loss: m.black).frame(height: 12)
            if !line.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(CBCoreLine(line, p)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Add to Notation") { session.playMoves(line) }.disabled(!here).help(here ? "Add the most common line to the game" : "Go back to the position the games began from")
                }
            }
        }.padding(16)
        Divider()
        MoveTable(position: p, moves: m.moves) { x in if here { session.playMoves([x]) } }
    }
    private func CBCoreLine(_ l: [Move], _ p: Position) -> String { "Most common line: " + line(l, from: p) }
}
