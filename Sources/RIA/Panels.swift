import AVKit
import CBCore
import SwiftUI

func gameTitle(_ h: Header) -> String { h.white.isEmpty && h.black.isEmpty ? "New Game" : h.black.isEmpty ? h.white : "\(h.white) - \(h.black)" }

struct KibitzerPane: View {
    let session: Session, engine: Engine
    @AppStorage("multipv") private var lines = 1
    @Environment(\.openSettings) private var settings
    var body: some View {
        let e = engine
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "Kibitzer: \(e.name.isEmpty ? "No Engine" : e.name)", close: { session.removeKibitzer(e) }) {
                Button("Copy Lines to Notation") { if let l = e.lines.first { copyIn(l) } }.disabled(e.lines.isEmpty)
                Button("Engine Management…") { settings() }
            }
            if let p = e.problem {
                VStack(spacing: 10) { Text(p).multilineTextAlignment(.center).foregroundStyle(.secondary); if engine.missing { EngineRow(item: EngineItem.all[0]).frame(maxWidth: 420); Button("More Engines…") { session.owner?.dialog = .engines } } else { Button("Engine Management…") { settings() } } }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 6) {
                    Text(e.lines.first?.score ?? "0.00").font(.system(size: 15, weight: .bold).monospacedDigit()).padding(.horizontal, 8).frame(height: 24).background(Color.cbRibbon).border(Color.cbLine)
                    Text("Depth \(e.lines.first?.depth ?? 0)").monospacedDigit(); Text(e.speed).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    tool(e.running ? "Stop" : "Start", e.running ? "stop.fill" : "play.fill") { e.running ? e.stop() : e.start(session.position) }
                    tool("Fewer Lines", "minus") { session.moreLines(-1) }.disabled(lines <= 1); tool("More Lines", "plus") { session.moreLines(1) }.disabled(lines >= 8)
                    Toggle("Show Threat", systemImage: "exclamationmark.triangle", isOn: Bindable(e).threat).toggleStyle(.button).labelStyle(.iconOnly).controlSize(.small).help("Show what the other side threatens")
                    tool(e.locked ? "Unlock" : "Lock to This Position", e.locked ? "lock.fill" : "lock.open") { e.locked.toggle(); e.analyse(session.position) }
                }.font(.system(size: 12)).padding(6)
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(e.lines) { l in
                            Button { if e.position == session.position { session.playMoves(Array(l.pv.prefix(1))) } } label: {
                                (Text("\(l.id). ").foregroundStyle(.secondary) + Text(line(l.pv, from: e.position ?? session.position)) + Text(" \(l.score)/\(l.depth)").bold()).font(.system(size: 13)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.plain).help("Play the first move")
                        }
                    }.padding(.horizontal, 8).padding(.bottom, 8)
                }
            }
        }.background(Color.cbPaper)
        .onChange(of: EngineStore.shared.paths) { if e.missing, Engine.path != nil { e.start(session.position) } }
    }
    private func copyIn(_ l: Engine.Line) { guard engine.position == session.position else { return }; let n = session.node; session.playMoves(l.pv); session.go(n) }
    private func tool(_ t: String, _ i: String, _ a: @escaping () -> Void) -> some View { Button(t, systemImage: i, action: a).labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.small).help(t) }
}
func line(_ l: [Move], from p: Position) -> String {
    var q = p, s = ""
    for (i, m) in l.enumerated() { s += (q.black ? (i == 0 ? "\(q.fullmove)... " : "") : "\(q.fullmove).") + q.san(m, figurines: true) + " "; q.apply(m) }
    return s
}

struct MoveTable: View {
    let position: Position, moves: [BookMove]
    var play: (Move) -> Void
    struct Row: Identifiable { let id: Int; let san: String; let m: BookMove }
    var body: some View {
        let rows = moves.enumerated().map { Row(id: $0.offset, san: position.san($0.element.move, figurines: true) + $0.element.symbol, m: $0.element) }
        let all = max(1, moves.reduce(0) { $0 + $1.games })
        Table(rows) {
            TableColumn("Move") { r in Button(r.san) { play(r.m.move) }.buttonStyle(.plain).fontWeight(r.m.main ? .bold : .regular).foregroundStyle(r.m.avoid ? Color.red : r.m.main ? .green : .primary).help(r.m.avoid ? "Marked: avoid" : r.m.main ? "Marked: main move" : "Play this move") }.width(80)
            TableColumn("Games") { r in Text("\(r.m.games)").monospacedDigit() }.width(70)
            TableColumn("%") { r in Text("\(r.m.games * 100 / all)").monospacedDigit().foregroundStyle(.secondary) }.width(40)
            TableColumn("Score") { r in Text(r.m.total == 0 ? "" : String(format: "%.0f %%", r.m.score)).monospacedDigit() }.width(56)
            TableColumn("Result") { r in ResultBar(win: r.m.wins, draw: r.m.draws, loss: r.m.losses) }.width(min: 90, ideal: 140)
            TableColumn("Elo") { r in Text(r.m.elo == 0 ? "" : "\(r.m.elo)").monospacedDigit().foregroundStyle(.secondary) }.width(50)
        }
    }
}
/// Win, draw and loss of the side to move; the numbers are in the help tag and read out.
struct ResultBar: View {
    let win: Int, draw: Int, loss: Int
    var body: some View {
        let t = win + draw + loss
        if t > 0 {
            GeometryReader { g in
                HStack(spacing: 1) {
                    Color.green.opacity(0.75).frame(width: g.size.width * CGFloat(win) / CGFloat(t))
                    Color.secondary.opacity(0.35).frame(width: g.size.width * CGFloat(draw) / CGFloat(t))
                    Color.red.opacity(0.65)
                }.clipShape(.capsule)
            }.frame(height: 8).help("\(win) won, \(draw) drawn, \(loss) lost").accessibilityElement().accessibilityLabel("\(win) won, \(draw) drawn, \(loss) lost")
        }
    }
}

struct BookPanel: View {
    @Bindable var session: Session
    @AppStorage("book") private var path = ""
    @State private var book: CTGBook?
    @State private var problem: String?
    var body: some View {
        let books = Library.shared.books
        VStack(spacing: 0) {
            if books.isEmpty {
                ContentUnavailableView("No Opening Book", systemImage: "book.closed", description: Text("Drop a ChessBase book (.ctg with its .cto and .ctb files) on the window."))
            } else {
                Picker("Book", selection: $path) { ForEach(books, id: \.path) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) } }.frame(maxWidth: 320).padding(8)
                if let problem { Text(problem).foregroundStyle(.secondary).frame(maxHeight: .infinity) }
                else if let book {
                    let m = book.moves(session.position)
                    if m.isEmpty { Text("This position is not in the book.").foregroundStyle(.secondary).frame(maxHeight: .infinity) }
                    else { MoveTable(position: session.position, moves: m) { session.playMoves([$0]) } }
                }
            }
        }
        .task(id: path + "\(books.count)") {
            if !books.contains(where: { $0.path == path }) { path = books.first?.path ?? "" }
            guard !path.isEmpty else { return }
            do { book = try CTGBook(URL(fileURLWithPath: path)); problem = nil } catch { book = nil; problem = error.localizedDescription }
        }
    }
}

/// Moves and games from the open database that reached the position on the board.
struct ReferencePanel: View {
    @Bindable var session: Session
    let model: DatabaseModel
    var open: (Int) -> Void
    @State private var moves: [BookMove] = []
    @State private var games: [Int] = []
    @State private var shown = Position.start
    @State private var busy = false
    var body: some View {
        HSplitView {
            Group {
                if moves.isEmpty { Text(busy ? "Searching…" : "No game in “\(model.title)” went on from here.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { MoveTable(position: shown, moves: moves) { session.playMoves([$0]) } }
            }.frame(minWidth: 300)
            List(games.prefix(500), id: \.self) { i in
                let h = model.db.header(i)
                Button { open(i) } label: {
                    HStack { Text(gameTitle(h)).lineLimit(1); Spacer(); Text(cell(h, "Result")).monospacedDigit(); Text(h.year == 0 ? "" : "\(String(h.year))").foregroundStyle(.secondary).monospacedDigit() }.contentShape(.rect)
                }.buttonStyle(.plain)
            }.frame(minWidth: 220)
        }
        .task(id: "\(session.position.key)\(model.id)") {
            let p = session.position, db = model.db, t = DatabaseModel.Token()
            busy = true
            let r = await withTaskCancellationHandler { await Task.detached { reference(db, p) { t.stop } }.value } onCancel: { t.stop = true }
            if Task.isCancelled { return }
            moves = r.moves; games = r.games; shown = p; busy = false
        }
    }
}

struct Crosstable: View {
    let table: [Report.Row]
    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("#"); Text("Player"); ForEach(Array(table.prefix(30).enumerated()), id: \.offset) { Text("\($0.offset + 1)") }; Text("Points"); Text("SB") }.font(.caption).foregroundStyle(.secondary)
                ForEach(Array(table.prefix(200).enumerated()), id: \.element.id) { i, r in
                    GridRow {
                        Text("\(i + 1)").foregroundStyle(.secondary); Text(r.id)
                        ForEach(Array(table.prefix(30).enumerated()), id: \.offset) { j, c in Text(i == j ? "■" : r.cells[c.id] ?? "").foregroundStyle(i == j ? .tertiary : .primary) }
                        Text(r.points.formatted()).bold(); Text(String(format: "%.2f", r.tiebreak)).foregroundStyle(.secondary)
                    }.monospacedDigit()
                }
            }.padding(16)
        }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.controlsStyle = .none; v.allowsPictureInPicturePlayback = true; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}
/// The media window: the picture over ChessBase's dark control strip.
struct VideoPane: View {
    @Bindable var video: VideoModel
    var close: () -> Void
    @State private var drag: Double?
    @AppStorage("volume") private var volume = 1.0
    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: video.url.deletingPathExtension().lastPathComponent, close: close) { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([video.url]) } }
            ZStack {
                Color.black
                PlayerView(player: video.player)
                if let f = video.converting { note { ProgressView(value: f).frame(width: 200); Text("Converting this Windows Media video, once") } }
                else if let p = video.problem { note { Text(p).multilineTextAlignment(.center).frame(maxWidth: 340).textSelection(.enabled) } }
                else if !video.follows { note { Button("Resume Lesson", systemImage: "arrow.uturn.backward") { video.follows = true; video.player.play() }.help("Take the board back to the video") } }
            }
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in strip }
        }
        .onAppear { video.player.volume = Float(volume) }.onChange(of: volume) { video.player.volume = Float(volume) }
    }
    private func note<C: View>(@ViewBuilder _ c: () -> C) -> some View { VStack(spacing: 8) { c() }.padding(16).background(.regularMaterial, in: .rect(cornerRadius: 12)) }
    private var strip: some View {
        let p = video.player, all = p.currentItem?.duration.seconds ?? 0, length = max(all.finite, 0), now = drag ?? min(max(p.currentTime().seconds.finite, 0), length), going = p.timeControlStatus != .paused
        return HStack(spacing: 10) {
            round(going ? "Pause" : "Play", going ? "pause.fill" : "play.fill", 34) { if going { p.pause() } else { if !video.follows { video.follows = true }; p.play() } }.keyboardShortcut(.space, modifiers: [])
            Text("\(clock(now))-\(clock(length))").font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(Color(red: 0.36, green: 0.95, blue: 0.45)).padding(.horizontal, 8).frame(height: 24).background(.black, in: .rect(cornerRadius: 4)).fixedSize()
            round("Back 10 Seconds", "backward.fill", 26) { seek(now - 10) }; round("Forward 10 Seconds", "forward.fill", 26) { seek(now + 10) }
            Slider(value: Binding { now } set: { drag = $0 }, in: 0...max(length, 1)) { on in if !on, let d = drag { seek(d); drag = nil } }.controlSize(.small).accessibilityLabel("Position")
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 11))
            Slider(value: $volume, in: 0...1).controlSize(.small).frame(width: 70).accessibilityLabel("Volume")
        }.foregroundStyle(.white).padding(.horizontal, 10).frame(height: 46).background(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x4a4d52)), Color(nsColor: NSColor(hex: 0x24262a))], startPoint: .top, endPoint: .bottom)).environment(\.colorScheme, .dark)
    }
    private func seek(_ t: Double) { video.player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    private func clock(_ t: Double) -> String { let s = t.isFinite ? Int(t) : 0; return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
    private func round(_ t: String, _ i: String, _ d: CGFloat, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: i).font(.system(size: d * 0.4)).frame(width: d, height: d).background(.white.opacity(0.16), in: .circle).overlay { Circle().stroke(.white.opacity(0.35)) }.contentShape(.circle) }.buttonStyle(.plain).help(t).accessibilityLabel(t)
    }
}

/// AVFoundation gives NaN for times it does not know yet, and Int(NaN) crashes.
extension Double { var finite: Double { isFinite ? self : 0 } }
