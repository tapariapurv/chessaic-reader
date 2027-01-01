import CBCore
import SwiftUI

let layouts: [(String, String)] = [("Standard", "rectangle.split.2x1"), ("Big Notation", "text.justify.left"), ("Big Board", "checkerboard.rectangle"), ("Board Only", "square"), ("Big Engine", "cpu"), ("Video", "play.rectangle"), ("Three Columns", "rectangle.split.3x1")]

struct BoardWindow: View {
    @Binding var request: BoardRequest?
    @State private var w = WindowState()
    @Environment(\.controlActiveState) private var active
    var body: some View {
        BoardBody(w: w).frame(minWidth: 820, minHeight: 560).modifier(Chrome(w: w))
            .onAppear { w.begin(request); if request?.level != nil || request?.tour != nil || request?.review != nil || request?.record != nil { request?.record = nil; request?.level = nil; request?.tour = nil; request?.review = nil } }.onDisappear { w.recorder?.close(); _ = w.session.mayLeave(cancel: false); Floats.shared.drop(w); w.session.end() }
            .onChange(of: active) { if active == .key { Go.front = w; w.window = NSApp.keyWindow } }
            .onChange(of: w.shown) { if let s = w.shown { request = s } else if request?.index != nil || request?.video != nil { request = BoardRequest(new: UUID()) } }
            .focusedSceneValue(\.window, w)
    }
}
struct BoardBody: View {
    @Bindable var w: WindowState
    private let only: Pane?                      // the one pane a torn off window shows
    @Bindable var s: Session
    init(w: WindowState, only: Pane? = nil) { self.only = only; _w = Bindable(w); _s = Bindable(w.session) }
    @AppStorage("board") private var theme = "Wood"
    @AppStorage("pieces") private var pieces = "Classic"
    @AppStorage("coordinates") private var coordinates = true
    @AppStorage("showLast") private var showLast = true
    @AppStorage("figurines") private var figurines = true
    @AppStorage("sounds") private var sounds = false
    @AppStorage("language") private var language = 0
    @AppStorage("textSize") private var textSize = 14.0
    @AppStorage("appearance") private var appearance = ""
    @Environment(\.openSettings) private var settings
    @Environment(\.accessibilityReduceMotion) private var still

    private var title: String {
        if let t = s.text { return t.title.isEmpty ? "Text" : t.title }
        let h = s.game.header; if h.white.isEmpty && h.black.isEmpty { return s.video?.url.deletingPathExtension().lastPathComponent ?? "New Game" }
        return gameTitle(h) + [h.event.isEmpty ? "" : ", \(h.event)", h.year > 0 && !h.event.contains("\(h.year)") ? " \(h.year)" : "", h.eco.isEmpty ? "" : "  \(h.eco)", "  " + cell(h, "Result")].joined()
    }
    var body: some View {
        if let only { pane(only).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.cbPaper) } else { whole }
    }
    private var whole: some View {
        VStack(spacing: 0) {
            Ribbon(title: title, tabs: ["Home", "Analysis", "Board", "Training", "View"], tab: $w.ribbon, folded: $w.folded, board: w) {
                Quick(Act("Database Window", "cylinder.split.1x2") { Go.database() }); Quick(Act("Save", "square.and.arrow.down", on: s.hasContent) { s.save() })
                Quick(Act("Undo", "arrow.uturn.backward", on: s.canUndo) { s.undoEdit() }); Quick(Act("Redo", "arrow.uturn.forward", on: s.canRedo) { s.redoEdit() }); Quick(Act("Assistant", "sparkles", lit: w.chatting) { w.toggleChat() }).tour("Assistant")
            } file: {
                Button("Welcome Tour") { Tour.start() }; Divider()
                Button("New Game") { w.new() }; Button("Open Database…") { choose(install: false) }; Button("Save") { s.save() }; Button("Game Data…") { w.dialog = .header }; Divider()
                Button("Export PGN…") { savePanel(PGN.write(s.game), name: gameTitle(s.game.header) + ".pgn") }; Button("Export Web Page…") { w.exportHTML() }; Button("Send by E-mail…") { email([s.game], gameTitle(s.game.header)) }; Divider()
                Button("Print Game…") { w.printGame() }; Button("Print Diagram…") { w.printBoard() }; Divider(); SettingsLink { Text("Options…") }
            } content: {
                switch w.ribbon { case "Analysis": analysis; case "Board": board; case "Training": training; case "View": view; default: home }
            }
            HStack(spacing: 0) { Group {
                if let t = s.text { GuideView(text: t, folder: (s.database ?? w.model)?.id.deletingLastPathComponent() ?? .homeDirectory) { w.follow($0) }.pane() }
                else if w.column(.left).isEmpty { middle } else { Split(across: true, at: $w.leftAt) { column(.left).padding(.trailing, 2) } b: { middle.padding(.leading, 2) } }
            }; if w.chatting { ChatSide(w: w).transition(still ? .opacity : .move(edge: .trailing)) } }.padding(.horizontal, 8).clipped().overlay { snapping }
            if w.small, let v = s.video { VideoPane(video: v, w: w, small: true) { s.closeVideo() }.pane().padding(.horizontal, 8).padding(.top, 4).transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
            if let r = w.recorder { RecordBar(r: r, w: w).transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
            StatusBar {
                let h = s.game.header
                Text(s.text != nil ? "Text" : h.eco.isEmpty ? (s.position.black ? "Black to move" : "White to move") : "\(h.eco)  \(openingName(h.eco))"); Spacer()
                if s.edited { Text("Edited") }
                if let i = s.index, let m = s.database { Text("\(m.title), \(i + 1) of \(m.db.count.formatted())") }
            }
        }
        .onChange(of: s.video?.url) { w.tidy() }.onChange(of: s.kibitzers.isEmpty) { w.tidy() }.onChange(of: w.notes) { w.tidy() }
        .sheet(item: $w.dialog) { d in
            switch d {
            case .header: HeaderSheet(h: s.game.header) { s.setHeader($0) }
            case .setup: SetupSheet(p: s.position) { w.new($0) }
            case .engines: EnginesSheet()
            case .goto: GotoSheet { s.go(move: $0) }
            case .before, .after: TextSheet(before: d == .before, text: s.comment(before: d == .before)) { s.setComment($0, before: d == .before) }
            }
        }
    }

    // MARK: Ribbon
    @ViewBuilder private var home: some View {
        Group_("Clipboard") {
            Big(Act("Paste Game", "doc.on.clipboard.fill", .cbGold) { w.paste() })
            Small(Act("Paste Position", "square.grid.3x3.fill") { w.paste() }, Act("Copy Game", "doc.on.doc") { copyText(PGN.write(s.game)) }, Act("Copy Position", "square.on.square") { copyText(s.position.fen) })
        }
        Group_("Game") {
            BigMenu(title: "New Game", icon: "plus.square.fill", tint: .cbGreen) { Button("New Game") { w.new() }; Button("Position Setup…") { w.dialog = .setup }; Button("In a New Window") { Go.new() } }
            Small(Act("Undo", "arrow.uturn.backward", on: s.canUndo) { s.undoEdit() }, Act("Redo", "arrow.uturn.forward", on: s.canRedo) { s.redoEdit() }, Act("Game Data", "pencil.and.list.clipboard") { w.dialog = .header })
        }
        Group_("Engines") {
            Big(Act("Default Kibitzer", "cpu.fill", lit: !s.kibitzers.isEmpty) { s.toggleKibitzer() }).tour("Default Kibitzer"); BigMenu(title: "Add Kibitzer", icon: "plus.circle.fill", tint: .cbGreen) {
                Button("Default Engine") { s.addKibitzer() }
                ForEach(EngineStore.shared.installed, id: \.path) { e in Button(e.name) { s.addKibitzer(e.path) } }
                Divider(); Button("Get Engines…") { w.dialog = .engines }
            }
            Big(Act("Remove Kibitzer", "minus.circle.fill", .cbRed, on: !s.kibitzers.isEmpty) { if let e = s.kibitzers.last { s.removeKibitzer(e) } })
            Small(Act("Remove All Kibitzers", "xmark.circle", .cbRed, on: !s.kibitzers.isEmpty) { s.removeKibitzers() }, Act("Engine Management", "gearshape") { settings() })
            Small(Act("Get Engines", "arrow.down.circle", .cbGreen) { w.dialog = .engines }, Act("Create UCI Engine", "wrench.and.screwdriver") { engine() })
        }
        Group_("Video") { Big(Act("Record Video", "video.fill", .cbRed, lit: w.recorder != nil) { withAnimation(.smooth(duration: 0.25)) { w.record() } }) }
        Group_("Database") {
            Big(Act("Load Previous Game", "chevron.left.square.fill", on: s.index != nil) { w.neighbour(-1) }); Big(Act("Load Next Game", "chevron.right.square.fill", on: s.index != nil) { w.neighbour(1) })
            Big(Act("Games List", "list.bullet.rectangle.fill", .cbGold, on: w.model != nil) { if let m = w.model { Go.list(m.id) } })
        }
    }
    @ViewBuilder private var analysis: some View {
        Group_("Whole Game") {
            if let p = s.analysis {
                Big(Act("Stop", "stop.fill", .cbRed, lit: true) { s.stopAnalysis() })
                VStack(alignment: .leading) { Text("Analysing the game").font(.system(size: 11)); ProgressView(value: p).frame(width: 130) }.padding(8)
            } else {
                Big(Act("Game Review", "checkmark.seal.fill", .cbGreen) { s.reviewGame() }).tour("Game Review")
                BigMenu(title: "Full Analysis", icon: "chart.xyaxis.line", tint: .cbRed) { Button("Quick, ¼ second a move") { s.analyseGame(ms: 250) }; Button("Normal, 1 second a move") { s.analyseGame(ms: 1000) }; Button("Deep, 5 seconds a move") { s.analyseGame(ms: 5000) } }
            }
            Big(Act("Assistant", "sparkles", .cbGold, lit: w.chatting) { w.toggleChat() }).tour("Assistant")
            Switches { Toggle("Evaluation Graph", isOn: $s.graph); Toggle("Evaluation Bar", isOn: $s.bar); Toggle("Best Move Arrows", isOn: $s.hints).help("Blue: the best move now. Orange: the other side’s best answer.") }
        }
        Group_("Position") {
            Big(Act("Kibitzer", "cpu.fill", lit: !s.kibitzers.isEmpty) { s.toggleKibitzer() })
            Big(Act("Show Threat", "exclamationmark.triangle.fill", .cbGold, on: !s.kibitzers.isEmpty, lit: s.kibitzers.first?.threat == true) { s.kibitzers.first?.threat.toggle() })
            Big(Act("Plans", "lightbulb.fill", .cbGold, lit: w.tab == "Plans") { w.tab = "Plans" })
            Big(Act("Monte Carlo", "dice.fill", .cbGreen, lit: w.tab == "Monte Carlo") { w.tab = "Monte Carlo" })
        }
        Group_("Openings") {
            Big(Act("Online Database", "globe", lit: w.tab == "Online") { w.tab = "Online" }); Big(Act("Openings Book", "book.closed.fill", .cbGold, lit: w.tab == "Openings Book") { w.tab = "Openings Book" })
            BigMenu(title: "Repertoire", icon: "book.pages.fill", tint: .cbGreen) {
                ForEach([false, true], id: \.self) { b in
                    Section(b ? "Black Repertoire" : "White Repertoire") {
                        Button("Add Line up to Here") { w.addToRepertoire(black: b, line: true) }.disabled(s.node == 0)
                        Button("Add Whole Game") { w.addToRepertoire(black: b, line: false) }.disabled(s.game.nodes.count < 2)
                        Button("Open and Train") { Go.report(.repertoire(black: b)) }
                    }
                }
            }
        }
        Group_("Play Against the Engine") {
            if s.opponent == nil {
                ForEach([true, false], id: \.self) { white in
                    BigMenu(title: white ? "Play White" : "Play Black", icon: white ? "circle" : "circle.fill", tint: .cbGrey) { ForEach(levels, id: \.skill) { l in Button(l.name) { s.play(black: white, skill: l.skill) } } }
                }
            } else {
                Big(Act("End Game", "stop.fill", .cbRed, lit: true) { s.stopPlaying() }); Big(Act("Take Back", "arrow.uturn.backward", on: s.node >= s.playedFrom) { s.takeBack() })
            }
        }
        Group_("Engines") { Big(Act("Get Engines", "arrow.down.circle.fill", .cbGreen) { w.dialog = .engines }) }
    }
    @ViewBuilder private var board: some View {
        Group_("Board") {
            Big(Act("Flip Board", "arrow.up.arrow.down.square.fill", lit: s.flipped) { s.flipped.toggle() }); Big(Act(w.three ? "Board 2D" : "3D Board", "cube.fill", .cbGold) { w.three.toggle() })
            VStack(alignment: .leading, spacing: 6) {
                Picker("Board", selection: $theme) { ForEach(boardThemes, id: \.name) { Text($0.name).tag($0.name) } }
                Picker("Pieces", selection: $pieces) { ForEach(PieceArt.styles, id: \.name) { Text($0.name).tag($0.name) } }
            }.controlSize(.small).font(.system(size: 11)).frame(width: 150).padding(.horizontal, 6).padding(.top, 10)
        }
        Group_("Options") { Switches { Toggle("Coordinates", isOn: $coordinates); Toggle("Show Arrows", isOn: $showLast); Toggle("Board Sounds", isOn: $sounds) } }
        Group_("Position") { Big(Act("Position Setup", "square.and.pencil", .cbGreen) { w.dialog = .setup }); Big(Act("Print Diagram", "printer.fill", .cbGrey) { w.printBoard() }) }
    }
    @ViewBuilder private var training: some View {
        Group_("Practice") {
            BigMenu(title: "Practice Opponents", icon: "person.2.fill", tint: .cbGreen) { ForEach(strengths, id: \.rating) { l in Button("Around \(l.rating)") { if s.mayLeave() { s.playLevel(l.rating) } } } }
            Big(Act("Endgame Practice", "target", .cbRed, lit: w.tab == "Endgames") { w.tab = "Endgames" }); Big(Act("My Puzzles", "puzzlepiece.fill", .cbGold) { Go.report(.puzzles) })
        }
        Group_("Training") { Switches { Toggle("Enable Training", isOn: $s.training); Toggle("Calculation Training", isOn: Binding { s.frozen != nil } set: { s.frozen = $0 ? s.position : nil }) } }
        Group_("Question") {
            Big(Act("Hint", "lightbulb.fill", .cbGold, on: s.quiz != nil) { s.hint() }); Big(Act("Show Solution", "key.fill", .cbGreen, on: s.quiz != nil) { s.reveal() }); Big(Act("Show Next Move", "chevron.right.square.fill") { s.forward() })
        }
        Group_("Replay") { Big(Act(s.autoplay ? "Stop Replay" : "Replay", s.autoplay ? "stop.fill" : "play.fill", .cbRed, lit: s.autoplay) { s.autoplay.toggle() }) }
    }
    @ViewBuilder private var view: some View {
        Group_("Standard Layouts") { ForEach(layouts, id: \.0) { n in Big(Act(n.0, n.1) { w.layout(n.0) }) } }
        Group_("Panes") {
            BigMenu(title: "Arrange", icon: "rectangle.3.group.fill", tint: .cbGreen) { ArrangeMenu(w: w) }
        }
        Group_("Notation") {
            Switches { Toggle("Notation Pane", isOn: $w.notes); Toggle("Figurines", isOn: $figurines) }
            Small(Act("Larger Text", "textformat.size.larger") { textSize = min(textSize + 1, 28) }, Act("Smaller Text", "textformat.size.smaller") { textSize = max(textSize - 1, 10) })
            VStack(alignment: .leading, spacing: 6) {
                Picker("Language", selection: $language) { ForEach(languageNames, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Appearance", selection: $appearance) { Text("Automatic").tag(""); Text("Light").tag("light"); Text("Dark").tag("dark") }
            }.controlSize(.small).font(.system(size: 11)).frame(width: 180).padding(.horizontal, 6).padding(.top, 10)
        }
        Group_("Window") { Big(Act("Full Screen", "arrow.up.left.and.arrow.down.right") { NSApp.keyWindow?.toggleFullScreen(nil) }) }
    }
    private func engine() {
        let p = NSOpenPanel(); p.message = "Choose a UCI chess engine"; p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { UserDefaults.standard.set(u.path, forKey: "engine"); s.addKibitzer(u.path) }
    }

    // MARK: Panes
    private var table: some View {
        ZStack {
            Wood.table
            if w.three { Board3D(session: s).overlay(alignment: .leading) { if s.bar, let e = s.meter { EvalBar(session: s, engine: e).padding(.leading, 10).padding(.vertical, 44) } } } else { BoardView(session: s).aspectRatio(1, contentMode: .fit).overlay(alignment: .leading) { if s.bar, let e = s.meter { EvalBar(session: s, engine: e).offset(x: -28) } }.padding(.leading, s.meter == nil ? 0 : 28).padding([.horizontal, .top], 10).padding(.bottom, 44) }
            if s.choosing != nil { promotion }
        }.tour("Board")
        .overlay(alignment: .bottom) {
            HStack(spacing: 2) {
                Quick(Act("Game Start", "backward.end.fill", on: s.node > 0) { s.toStart() }); Quick(Act("Back", "chevron.left", on: s.node > 0) { s.back() })
                Quick(Act(s.autoplay ? "Stop Replay" : "Replay", s.autoplay ? "stop.fill" : "play.fill") { s.autoplay.toggle() })
                Quick(Act("Forward", "chevron.right") { s.forward() }); Quick(Act("Game End", "forward.end.fill") { s.toEnd() }); Quick(Act("Flip Board", "arrow.up.arrow.down") { s.flipped.toggle() })
            }.padding(.horizontal, 6).frame(height: 32).glassEffect(.regular, in: .capsule).padding(.bottom, 6)
        }
    }
    private var promotion: some View {
        HStack(spacing: 8) {
            ForEach([2, 5, 4, 3], id: \.self) { k in
                Button { if let c = s.choosing { s.drop(c.from, c.to, promo: k) } } label: { Image(nsImage: Pieces.image(k + (s.position.black ? 8 : 0), 48)) }.buttonStyle(.plain).accessibilityLabel(["", "", "Queen", "Knight", "Bishop", "Rook"][k])
            }
            Button("Cancel", systemImage: "xmark") { s.choosing = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).keyboardShortcut(.cancelAction)
        }.padding(12).glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
    @ViewBuilder private var middle: some View {
        if w.column(.right).isEmpty { table.pane() } else { Split(across: true, at: $w.side) { table.pane().padding(.trailing, 2) } b: { column(.right).padding(.leading, 2) } }
    }
    /// The panes on one side of the board: the video, then the notation, then the engines.
    @ViewBuilder private func column(_ at: PaneSpot) -> some View {
        let l = w.column(at), rest = l.filter { $0 != .video }
        if l.first == .video, !rest.isEmpty { Split(across: false, at: $w.videoAt) { pane(.video).padding(.bottom, 2) } b: { stack(rest).padding(.top, 2) } } else { stack(l) }
    }
    @ViewBuilder private func stack(_ l: [Pane]) -> some View {
        if l.count > 1 { Split(across: false, at: $w.kibitzerAt) { pane(l[0]).padding(.bottom, 2) } b: { pane(l[1]).padding(.top, 2) } } else if let p = l.first { pane(p) }
    }
    @ViewBuilder private func pane(_ p: Pane) -> some View {
        switch p {
        case .video: if let v = s.video { VideoPane(video: v, w: w) { s.closeVideo() }.pane() }
        case .moves: notation.pane().tour("Moves")
        case .engines: VStack(spacing: 4) { ForEach(s.kibitzers, id: \.key) { KibitzerPane(session: s, engine: $0).pane() } }
        }
    }
    /// Where the pane being dragged will land.
    @ViewBuilder private var snapping: some View {
        if let t = w.target {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.22)).strokeBorder(Color.accentColor, lineWidth: 2).frame(width: g.size.width * (t == .window ? 0.4 : 0.34), height: t == .window ? g.size.height * 0.4 : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: t == .left ? .leading : t == .right ? .trailing : .center).padding(6)
            }.allowsHitTesting(false)
        }
    }
    private var notation: some View {
        VStack(spacing: 0) {
            MatchBar(session: s)
            HStack(spacing: 0) { TabRow(tabs: WindowState.tabs, tab: $w.tab); PaneHandle(w: w, pane: .moves).padding(.trailing, 4) }.background(Color.cbRibbon)
            switch w.tab {
            case "Openings Book": BookPanel(session: s)
            case "Online": OnlinePanel(session: s)
            case "Reference": if let m = w.model ?? s.database { ReferencePanel(w: w, own: m) } else { ReferencePanel(w: w, own: nil) }
            case "Review": ReviewPanel(session: s)
            case "Plans": PlansPanel(session: s)
            case "Monte Carlo": MonteCarloPanel(session: s)
            case "Endgames": EndgamePanel(session: s)
            case "Table": heading; Sheet(s: s, written: false)
            case "Score sheet": heading; Sheet(s: s, written: true)
            default:
                heading
                if let q = s.quiz { quiz(q) } else if w.tab == "Training" { empty(s.training ? "Find the next move on the board." : "Switch on Enable Training to hide the moves and guess them, or open a game with training questions.").frame(maxHeight: 90) }
                NotationView(session: s) { w.medium($0) }
                if w.tab == "Notation", s.graph, s.game.profile.count > 1 { EvalGraph(session: s) }
                if w.tab == "Notation" { symbols }
            }
        }
    }
    private func empty(_ t: String) -> some View { Text(t).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity) }
    @ViewBuilder private var heading: some View {
        let h = s.game.header
        if !h.white.isEmpty || !h.black.isEmpty {
            VStack(spacing: 2) {
                Text([h.white, h.whiteElo > 0 ? "\(h.whiteElo)" : "", h.black.isEmpty ? "" : "–", h.black, h.blackElo > 0 ? "\(h.blackElo)" : "", "  " + cell(h, "Result")].filter { !$0.isEmpty }.joined(separator: " ")).font(.system(size: 15, weight: .bold))
                Text("\(Text(h.eco).bold()) \(h.event)\(h.roundText.isEmpty ? "" : " (\(h.roundText))") \(cell(h, "Date"))\(h.annotator.isEmpty ? "" : "  [\(h.annotator)]")").font(.system(size: 12)).foregroundStyle(.secondary)
            }.lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4).contentShape(.rect).onTapGesture(count: 2) { w.dialog = .header }.help("Double-click to edit the game data")
        }
    }
    private func quiz(_ q: Training) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(q.question.isEmpty ? "What would you play?" : q.question, systemImage: "questionmark.circle.fill").font(.headline)
            ForEach(q.hints.prefix(s.hintsShown), id: \.self) { Text($0) }
            if !s.quizMessage.isEmpty { Text(s.quizMessage).foregroundStyle(.red) }
            HStack { Button("Hint") { s.hint() }.disabled(s.hintsShown >= q.hints.count); Button("Show Solution") { s.reveal() }; if q.points > 0 { Text("\(q.points) points").foregroundStyle(.secondary) } }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)).padding(12)
    }
    private var symbols: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 1) {
                tool("Promote Variation", "arrow.up") { s.promote() }; tool("Delete Variation", "xmark") { s.deleteVariation() }; tool("End Variation", "arrow.turn.up.left") { s.leaveVariation() }
                Divider().frame(height: 16)
                ForEach(symbolNames.filter { ($0.0 <= 6 || [11, 13, 14, 15, 16, 17, 18, 19].contains($0.0)) && symbolText[$0.0] != nil }, id: \.0) { n in
                    Button { s.toggle(symbol: n.0) } label: { Text(symbolText[n.0]!).font(.system(size: 13, weight: .semibold)).frame(minWidth: 24, minHeight: 24).contentShape(.rect) }.buttonStyle(RibbonStyle(lit: false)).help(n.1).accessibilityLabel(n.1)
                }
                Menu { ForEach(symbolNames, id: \.0) { n in Button("\(symbolText[n.0] ?? "")  \(n.1)") { s.toggle(symbol: n.0) } } } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(RibbonStyle(lit: false)).menuIndicator(.hidden).fixedSize().help("All symbols")
                Divider().frame(height: 16)
                tool("Text After Move", "text.bubble") { w.dialog = .after }; tool("Delete Commentary", "eraser") { s.clearNotes() }
            }.padding(.horizontal, 6)
        }.scrollIndicators(.never).frame(height: 32).background(Color.cbRibbon).overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
    }
    private func tool(_ t: String, _ i: String, _ a: @escaping () -> Void) -> some View { Quick(Act(t, i) { a() }) }
}

/// The main line in two columns, printed or as written at the board.
private struct Sheet: View {
    @Bindable var s: Session
    let written: Bool
    @AppStorage("textSize") private var size = 14.0
    @AppStorage("figurines") private var figurines = true
    private struct Cell: Identifiable { let id: Int; let san: String }
    private struct Row: Identifiable { let id: Int; var white: Cell?, black: Cell? }
    private var rows: [Row] {
        var out: [Row] = [], p = s.game.start, n = 0, number = p.fullmove
        while let c = s.game.nodes[n].children.first {
            let m = s.game.nodes[c].move, x = Cell(id: c, san: p.san(m, figurines: figurines && !written))
            if p.black { if out.isEmpty { out.append(Row(id: number)) }; out[out.count - 1].black = x; number += 1 } else { out.append(Row(id: number, white: x)) }
            p = p.after(m); n = c
        }
        return out
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { r in
                    HStack(spacing: 0) { Text("\(r.id)").foregroundStyle(.secondary).frame(width: 44); cell(r.white); cell(r.black) }.frame(height: size + 12).overlay(alignment: .bottom) { Color.cbLine.frame(height: 1) }
                }
            }.font(written ? .custom("Bradley Hand", size: size + 4) : .system(size: size)).padding(.horizontal, 12)
        }
    }
    private func cell(_ c: Cell?) -> some View {
        Text(c?.san ?? "").padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(c != nil && c!.id == s.node ? Color.accentColor.opacity(0.25) : .clear).contentShape(.rect).onTapGesture { if let c { s.go(c.id) } }
    }
}
private struct GotoSheet: View {
    var go: (Int) -> Void
    @State private var n = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Go to Move").font(.headline); TextField("Move number", text: $n).frame(width: 220)
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Go") { if let k = Int(n) { go(k) }; dismiss() }.keyboardShortcut(.defaultAction).disabled(Int(n) == nil) }
        }.padding(20)
    }
}
private struct TextSheet: View {
    let before: Bool
    @State var text: String
    var save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(before ? "Text Before Move" : "Text After Move").font(.headline); TextEditor(text: $text).font(.system(size: 14)).frame(width: 440, height: 160).clipShape(.rect(cornerRadius: 8))
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("OK") { save(text); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(20)
    }
}
