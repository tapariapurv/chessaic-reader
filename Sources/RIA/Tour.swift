import AppKit
import CBCore
import SwiftUI

// Simple mode, the search for any command, and the guided tour: a cursor that goes round the real window, clicks things and says what they are for.

enum HomeSheet: String, Identifiable { case online, cloud, games, build; var id: String { rawValue } }
struct Command: Identifiable { let id = UUID(); var title: String, icon: String, tint = Color.cbIcon, group = "", on = true; let run: () -> Void }

// MARK: Simple mode
struct Simple { let title: String, icon: String, tint: Color, note: String, items: [Command]; var run: (() -> Void)? }
@MainActor func simple(_ w: WindowState?) -> [Simple] {
    let last = UserDefaults.standard.stringArray(forKey: "last"), board = w?.session.text == nil ? w : nil
    let review = [
        board.map { b in Command(title: "This game", icon: "checkmark.seal.fill", tint: .cbGreen, on: b.session.game.nodes.count > 1 && b.session.analysis == nil) { b.session.reviewGame() } },
        last.flatMap { l in l.count == 2 && FileManager.default.fileExists(atPath: l[0]) ? Int(l[1]).map { i in Command(title: "My last game", icon: "clock.arrow.circlepath") { Go.board(BoardRequest(db: URL(fileURLWithPath: l[0]), index: i, review: true)) } } : nil },
        Command(title: "Paste a game", icon: "doc.on.clipboard.fill", tint: .cbGold) {
            if let s = NSPasteboard.general.string(forType: .string), let g = PGN.parse(s).first, g.nodes.count > 1 { Go.board(BoardRequest(pgn: PGN.write(g), new: UUID(), review: true)) } else { Library.shared.error = "Copy a game first, then choose this."; Go.database() }
        },
        Command(title: "Get my online games…", icon: "globe") { Go.sheet(.online) },
        Command(title: "My progress", icon: "chart.line.uptrend.xyaxis", tint: .cbGreen) { Go.report(.progress) }
    ].compactMap { $0 }
    return [
        Simple(title: "Play", icon: "figure.fencing", tint: .cbGreen, note: "Pick an opponent, then see how you did", items: strengths.map { l in Command(title: "Play someone around \(l.rating)", icon: "person.fill") { Go.board(BoardRequest(new: UUID(), level: l.rating)) } } + [
            Command(title: "Endgame practice", icon: "target", tint: .cbRed) { Go.board(BoardRequest(new: UUID(), panel: "Endgames")) }, Command(title: "Puzzles from my games", icon: "puzzlepiece.fill", tint: .cbGold) { Go.report(.puzzles) }]),
        Simple(title: "Review", icon: "star.fill", tint: .cbGold, note: "Go through a game with the coach", items: review),
        Simple(title: "Openings", icon: "book.fill", tint: Color(light: 0xc8641b, dark: 0xf0a066), note: "See what is played and train your lines", items: [
            Command(title: "Explore openings", icon: "book.closed.fill", tint: .cbGold) { if let board { board.tab = "Openings Book" } else { Go.board(BoardRequest(new: UUID(), panel: "Openings Book")) } },
            Command(title: "My lines with White", icon: "circle") { Go.report(.repertoire(black: false)) }, Command(title: "My lines with Black", icon: "circle.fill") { Go.report(.repertoire(black: true)) },
            Command(title: "Ready-made repertoires", icon: "books.vertical.fill", tint: .cbGreen) { Go.report(.ready) }]),
        Simple(title: "My Games", icon: "cylinder.split.1x2.fill", tint: .cbIcon, note: "Every game you have kept", items: []) { Go.list(Library.myGames) }
    ]
}
private struct SimpleButton<L: View>: View {
    let q: Simple; @ViewBuilder var label: L
    var body: some View {
        if let run = q.run { Button(action: run) { label }.buttonStyle(RibbonStyle(lit: false)) }
        else { Menu { ForEach(q.items) { c in Button(c.title, systemImage: c.icon, action: c.run).disabled(!c.on) } } label: { label }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RibbonStyle(lit: false)) }
    }
}
/// Replaces the ribbon.
struct SimpleBar: View {
    let board: WindowState?
    @AppStorage("simple") private var on = false
    var body: some View {
        HStack(spacing: 6) {
            ForEach(simple(board), id: \.title) { q in
                SimpleButton(q: q) { HStack(spacing: 8) { Image(systemName: q.icon).font(.system(size: 17)).foregroundStyle(q.tint); Text(q.title).font(.system(size: 16, weight: .semibold)).lineLimit(1).fixedSize() }.padding(.horizontal, 11).frame(height: 38) }.fixedSize().tour(q.title)
            }
            Spacer(minLength: 8)
            SearchPill()
            Button { Tour.start() } label: { Image(systemName: "questionmark.circle").font(.system(size: 17)).frame(width: 36, height: 38) }.buttonStyle(RibbonStyle(lit: false)).help("See the welcome tour again").accessibilityLabel("Tour").tour("Tour")
            Button { on = false } label: { Text("All Tools").font(.system(size: 15)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 38) }.buttonStyle(RibbonStyle(lit: false)).help("Show the full ribbon").tour("All Tools")
        }.padding(.horizontal, 10).padding(.bottom, 10)
    }
}
struct SimpleHome: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Text("What would you like to do?").font(.system(size: 30, weight: .bold)).multilineTextAlignment(.center)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16)], spacing: 16) {
                    ForEach(simple(nil), id: \.title) { q in
                        SimpleButton(q: q) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: q.icon).font(.system(size: 34)).foregroundStyle(q.tint).frame(height: 44)
                                Text(q.title).font(.system(size: 22, weight: .bold)); Text(q.note).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }.padding(22).frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
                        }.background(Color.cbPaper, in: .rect(cornerRadius: 20)).overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.cbLine).allowsHitTesting(false) }
                    }
                }
            }.padding(32).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
    }
}

// MARK: Search
struct SearchPill: View {
    var body: some View {
        Button { Tour.front?.searching = true } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { Image(systemName: "magnifyingglass"); Text("Search (Cmd + K)").lineLimit(1).fixedSize(); Spacer(minLength: 0) }.padding(.horizontal, 14).frame(width: 220, height: 34)
                Image(systemName: "magnifyingglass").frame(width: 38, height: 34)
            }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).contentShape(.capsule)
        }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).help("Search for any command").accessibilityLabel("Search for any command").tour("Search")
    }
}
/// Everything the menus and the simple view offer, and the tools that are only in a ribbon.
@MainActor private func commands(_ w: WindowState?) -> [Command] {
    var all = simple(w).flatMap { q in q.run.map { [Command(title: q.title, icon: q.icon, tint: q.tint, run: $0)] } ?? q.items.map { var c = $0; c.group = q.title; return c } }
    let l = Library.shared
    all += [("Online Games", "globe", { Go.sheet(.online) }), ("Online Database", "globe.europe.africa.fill", { Go.sheet(.games) }), ("Shared Databases", "cloud.fill", { Go.sheet(.cloud) }), ("New Database", "plus.square.fill", { l.newDatabase() }), ("Database Builder", "hammer.fill", { Go.sheet(.build) }), ("Player Encyclopedia", "person.text.rectangle.fill", { Go.report(.players) })].map { Command(title: $0.0, icon: $0.1, group: "Database", run: $0.2) }
    if let w {
        let s = w.session
        all += WindowState.tabs.map { t in Command(title: t, icon: "sidebar.right", group: "Show") { w.tab = t; w.notes = true } }
        all += [("Evaluation Graph", { s.graph.toggle() }), ("Evaluation Bar", { s.bar.toggle() }), ("Enable Training", { s.training.toggle() }), ("Export Web Page", { w.exportHTML() })].map { Command(title: $0.0, icon: "switch.2", group: "Board", run: $0.1) }
    }
    let simple = UserDefaults.standard.bool(forKey: "simple")
    all.append(Command(title: simple ? "Show all tools" : "Simple mode", icon: "square.grid.2x2", group: "View") { UserDefaults.standard.set(!simple, forKey: "simple") })
    func walk(_ m: NSMenu, _ group: String) {
        m.update()
        for (i, x) in m.items.enumerated() where !x.isHidden && !x.isSeparatorItem {
            if let sub = x.submenu { if !["Services", "Open Recent"].contains(x.title) { walk(sub, x.title) } }
            else if x.isEnabled, x.action != nil, !x.title.isEmpty, !x.title.hasPrefix("Search for a Command") { all.append(Command(title: x.title, icon: "command", tint: .cbGrey, group: group) { [weak m] in m?.performActionForItem(at: i) }) }
        }
    }
    if let m = NSApp.mainMenu { walk(m, "") }
    var seen: Set<String> = []
    return all.filter { $0.on && seen.insert($0.title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "…"))).inserted }
}
private struct Palette: View {
    let tour: Tour, w: WindowState?
    @State private var all: [Command] = []
    @State private var text = ""
    @State private var at = 0
    @FocusState private var typing: Bool
    private var hits: [Command] {
        let k = text.lowercased().split(separator: " ")
        let l = all.filter { c in let t = (c.title + " " + c.group).lowercased(); return k.allSatisfy { t.contains($0) } }
        guard let first = k.first else { return l }
        return l.filter { $0.title.lowercased().hasPrefix(first) } + l.filter { !$0.title.lowercased().hasPrefix(first) }
    }
    var body: some View {
        let hits = hits
        ZStack(alignment: .top) {
            Color.black.opacity(0.12).contentShape(.rect).onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Type what you want to do", text: $text).textFieldStyle(.plain).focused($typing).onSubmit { pick(hits) }
                        .onKeyPress(.downArrow) { at = min(at + 1, max(hits.count - 1, 0)); return .handled }.onKeyPress(.upArrow) { at = max(at - 1, 0); return .handled }
                }.font(.system(size: 18, weight: .medium)).padding(.horizontal, 18).frame(height: 54)
                Divider()
                if hits.isEmpty { Text("No command with this name.").foregroundStyle(.secondary).padding(28) } else {
                    ScrollViewReader { p in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(hits.enumerated()), id: \.element.id) { i, c in
                                    Button { at = i; pick(hits) } label: {
                                        HStack(spacing: 12) { Image(systemName: c.icon).foregroundStyle(c.tint).frame(width: 22); Text(c.title).lineLimit(1); Spacer(); Text(c.group).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                                            .font(.system(size: 14)).padding(.horizontal, 12).frame(height: 36).background(i == at ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                                    }.buttonStyle(.plain).accessibilityAddTraits(i == at ? .isSelected : []).id(i)
                                }
                            }.padding(8)
                        }.frame(height: min(CGFloat(hits.count) * 38 + 16, 380)).onChange(of: at) { p.scrollTo(at) }
                    }
                }
            }.frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 22)).padding(.horizontal, 24).padding(.top, 90)
        }
        .onAppear { all = commands(w); typing = true }.onChange(of: text) { at = 0 }.onExitCommand { close() }
    }
    private func close() { tour.searching = false }
    private func pick(_ l: [Command]) { guard l.indices.contains(at) else { return }; let run = l[at].run; close(); DispatchQueue.main.async(execute: run) }
}

// MARK: The tour
struct TourKey: PreferenceKey { static let defaultValue: [String: Anchor<CGRect>] = [:]; static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } } }
extension View { func tour(_ name: String) -> some View { anchorPreference(key: TourKey.self, value: .bounds) { [name: $0] } } }

/// The search and the tour of one window.
@MainActor @Observable final class Tour {
    struct Step { let at: String, title: String, text: String; var before: () -> Void = {}, click: (() -> Void)?, menu: [Command] = [] }
    static weak var front: Tour?
    var searching = false
    var asking = false
    var home = false
    var steps: [Step] = []
    var at = 0
    var last: (title: String, run: () -> Void)?
    var arrived = false
    var clicked = false
    @ObservationIgnored private var walk: Task<Void, Never>?
    /// From anywhere, as often as the reader likes.
    static func start() {
        if let f = front, f.home || !f.steps.isEmpty || f.board { f.end(); f.asking = true; return }
        Go.database(); Task { try? await Task.sleep(for: .milliseconds(500)); front?.asking = true }
    }
    @ObservationIgnored var board = false
    func run(_ s: [Step], last: (title: String, run: () -> Void)? = nil) { steps = s; self.last = last; go(0) }
    func go(_ i: Int) {
        guard steps.indices.contains(i) else { let l = last; let done = i >= steps.count; end(); if done { l?.run() }; return }
        walk?.cancel(); arrived = false; clicked = false; steps[i].before(); at = i
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        walk = Task {
            try? await Task.sleep(for: .milliseconds(still ? 50 : 640)); if Task.isCancelled { return }
            if let c = steps[i].click { clicked = true; c(); try? await Task.sleep(for: .milliseconds(still ? 0 : 220)); if Task.isCancelled { return } }
            arrived = true
        }
    }
    func end() { walk?.cancel(); steps = []; last = nil; arrived = false }
}
private let find = "Press ⌘K and type what you want to do."
@MainActor private func homeSteps(_ simple: Bool) -> [Tour.Step] {
    if simple {
        let q = RIA.simple(nil)
        return [.init(at: "Play", title: "Play", text: "Play someone around 800, 1200 or 1600, practice endgames, or solve puzzles from your own games.", click: {}, menu: q[0].items),
                .init(at: "Review", title: "Review", text: "The coach goes through a game with you. Get your games from Lichess or Chess.com here too.", click: {}, menu: q[1].items),
                .init(at: "Openings", title: "Openings", text: "See what is played in any position, and keep the lines you want to know.", click: {}, menu: q[2].items),
                .init(at: "My Games", title: "My Games", text: "Every game you save is kept here."), .init(at: "Search", title: "Find anything", text: find),
                .init(at: "All Tools", title: "When you want more", text: "One click shows the full ribbon, and Simple brings you back here.")]
    }
    return [.init(at: "Library", title: "Your library", text: "Every database is an icon here. Double-click one to see its games."),
            .init(at: "Home", title: "The ribbon", text: "All the tools are up here, sorted into tabs. Click a tab again to fold the ribbon away.", click: {}),
            .init(at: "Online Games", title: "Bring your games", text: "Enter your name on Lichess or Chess.com and your games come in. New ones can be added by themselves."),
            .init(at: "My Puzzles", title: "Learn from your mistakes", text: "Mistakes from your reviewed games become puzzles. They come back until you solve them every time."),
            .init(at: "Repertoire", title: "Your openings", text: "Keep the lines you want to know here, one collection for each colour, and train them. Ready-made ones are next to it."),
            .init(at: "Search", title: "Find anything", text: find),
            .init(at: "Simple", title: "Fewer buttons", text: "This changes to the simple view, with four things to choose from. You can change back whenever you like.")]
}
@MainActor private func boardSteps(_ simple: Bool, _ w: WindowState) -> [Tour.Step] {
    let s = w.session, board = Tour.Step(at: "Board", title: "The board", text: "Drag a piece to move it. The arrow keys go through the game.", click: { let l = s.game.mainline; if !l.isEmpty { s.go(l[min(3, l.count - 1)]) } })
    let coach = "The review explains the game, and stops at each mistake so that you can look for the better move."
    let ribbon = { (t: String) in { w.ribbon = t; w.folded = false } }
    if simple {
        return [board, .init(at: "Moves", title: "The moves", text: "Click a move to go to it.", before: { w.notes = true; w.tab = "Notation" }), .init(at: "Review", title: "Review this game", text: coach, click: {}, menu: RIA.simple(w)[1].items),
                .init(at: "Tour", title: "That is the tour", text: "Click here whenever you want to see it again.")]
    }
    return [board, .init(at: "Moves", title: "The moves", text: "Click a move to go to it. Play something else and it is kept as a variation.", before: { w.notes = true; w.tab = "Notation" }),
            .init(at: "Moves", title: "Openings Book", text: "What is played in this position, how often, and how well it does.", click: { w.tab = "Openings Book" }),
            .init(at: "Analysis", title: "Analysis", text: "Everything the engine can tell you about a game is on this tab.", click: ribbon("Analysis")),
            .init(at: "Game Review", title: "Game Review", text: coach, before: ribbon("Analysis")),
            .init(at: "Training", title: "Play", text: "On this tab, choose an opponent of about your strength, then go straight into the review.", click: ribbon("Training")),
            .init(at: "Default Kibitzer", title: "Live analysis", text: "Turn this on and the engine shows its best lines while you look around.", before: ribbon("Home")),
            .init(at: "Assistant", title: "Assistant", text: "Ask about the position in your own words. It opens beside the board."),
            .init(at: "File", title: "That is the tour", text: "Save and export are in here. So is the Welcome Tour, for whenever you want to see this again.")]
}
let sample = "[Event \"Paris\"]\n[White \"Morphy, Paul\"]\n[Black \"Duke Karl\"]\n[Date \"1858.??.??\"]\n[Result \"1-0\"]\n\n1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8# 1-0"

/// Lies over a window: the palette, the welcome and the walking cursor.
struct TourLayer: ViewModifier {
    let w: WindowState?, home: Bool
    @State private var tour = Tour()
    @AppStorage("simple") private var simple = false
    @Environment(\.controlActiveState) private var active
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(TourKey.self) { spots in
            if !tour.steps.isEmpty { GeometryReader { g in Walk(tour: tour, g: g, spots: spots) } }
        }
        .overlay { if tour.searching { Palette(tour: tour, w: w) } }
        .sheet(isPresented: $tour.asking, onDismiss: { UserDefaults.standard.set(true, forKey: "toured") }) { Welcome { s in simple = s; tour.asking = false; after { begin() } } }
        .onChange(of: active, initial: true) { if active == .key || Tour.front == nil { Tour.front = tour } }
        .onAppear {
            tour.home = home; tour.board = w != nil
            if home, !UserDefaults.standard.bool(forKey: "toured") { after { tour.asking = true } }
        }
        .onChange(of: w?.touring, initial: true) { if let w, w.touring { w.touring = false; after { begin() } } }
    }
    private func after(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: f) }
    private func begin() {
        if let w { return tour.run(boardSteps(simple, w)) }
        NotificationCenter.default.post(name: .init("tour"), object: nil)
        tour.run(homeSteps(simple), last: ("Show Me the Board", { Go.board(BoardRequest(pgn: sample, new: UUID(), tour: true)) }))
    }
}
private struct Walk: View {
    let tour: Tour, g: GeometryProxy, spots: [String: Anchor<CGRect>]
    @State private var size = CGSize(width: 320, height: 150)
    @FocusState private var focus: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    private func spot(_ i: Int) -> CGRect? { spots[tour.steps[i].at].map { g[$0].intersection(CGRect(origin: .zero, size: g.size)) }.flatMap { $0.isNull || $0.width < 4 ? nil : $0 } }
    // The tour can end while this card is still on screen; then there is no step to show.
    var body: some View { if tour.steps.indices.contains(tour.at) { card } }
    @ViewBuilder private var card: some View {
        let s = tour.steps[tour.at], r = spot(tour.at) ?? CGRect(x: g.size.width / 2, y: g.size.height / 2, width: 1, height: 1)
        let p = CGPoint(x: r.midX, y: r.height > 160 ? r.minY + r.height * 0.45 : r.minY + r.height * 0.6), end = tour.at == tour.steps.count - 1
        let above = p.y - size.height - 18, up = above > 8 && s.menu.isEmpty
        let x = s.menu.isEmpty ? p.x - 40 : r.minX + 268, left = min(max(12, x), g.size.width - size.width - 12), top = up ? above : min(r.height > 160 ? p.y + 40 : r.maxY + 24, g.size.height - size.height - 12)
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).contentShape(.rect).onTapGesture {}
            if tour.arrived {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3).frame(width: r.width + 8, height: r.height + 8).offset(x: r.minX - 4, y: r.minY - 4).transition(.opacity)
                if !s.menu.isEmpty {
                    VStack(alignment: .leading, spacing: 0) { ForEach(s.menu) { c in HStack(spacing: 10) { Image(systemName: c.icon).foregroundStyle(c.tint).frame(width: 20); Text(c.title).lineLimit(1) }.font(.system(size: 14)).frame(height: 32) } }
                        .padding(12).frame(width: 256, alignment: .leading).background(Color.cbPaper, in: .rect(cornerRadius: 14)).shadow(color: .black.opacity(0.2), radius: 14, y: 6).offset(x: r.minX, y: r.maxY + 8).transition(.opacity).accessibilityHidden(true)
                }
            }
            if tour.clicked { Ripple().id(tour.at).position(p) }
            Image(systemName: "cursorarrow").font(.system(size: 28, weight: .bold)).foregroundStyle(.black).shadow(color: .white, radius: 1).shadow(color: .white, radius: 1).shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .position(x: p.x + 8, y: p.y + 12).animation(still ? nil : .timingCurve(0.77, 0, 0.175, 1, duration: 0.6), value: tour.at).accessibilityHidden(true)
            if tour.arrived {
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.title).font(.system(size: 17, weight: .bold)); Text(s.text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("\(tour.at + 1) of \(tour.steps.count)").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(); Spacer(minLength: 4)
                        if !end || tour.last != nil { Button("Skip") { tour.end() }.buttonStyle(.borderless) }
                        if tour.at > 0 { Button("Back") { tour.go(tour.at - 1) } }
                        Button(end ? tour.last?.title ?? "Done" : "Next") { tour.go(tour.at + 1) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }.lineLimit(1).padding(.top, 4)
                }.padding(18).frame(width: 340, alignment: .leading).background(Color.cbPaper, in: .rect(cornerRadius: 20)).overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.cbLine) }.shadow(color: .black.opacity(0.25), radius: 22, y: 10)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .offset(x: left, y: top).transition(still ? .opacity : .scale(scale: 0.96, anchor: up ? .bottomLeading : .topLeading).combined(with: .opacity)).accessibilityElement(children: .contain)
            }
        }
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: tour.arrived)
        .focusable().focused($focus).focusEffectDisabled().onAppear { focus = true }
        .onKeyPress(.rightArrow) { tour.go(tour.at + 1); return .handled }.onKeyPress(.leftArrow) { if tour.at > 0 { tour.go(tour.at - 1) }; return .handled }.onExitCommand { tour.end() }
    }
}
private struct Ripple: View {
    @State private var out = false
    var body: some View { Circle().strokeBorder(Color.accentColor, lineWidth: 3).frame(width: 44, height: 44).scaleEffect(out ? 1.3 : 0.4).opacity(out ? 0 : 1).onAppear { withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.45)) { out = true } }.allowsHitTesting(false) }
}
private struct Welcome: View {
    let start: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            Text("Welcome to ChessAic Reader").font(.system(size: 26, weight: .bold))
            Text("Choose how it should look, and take a short tour. You can change this at any time.").font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                card("Advanced", "Every tool, in a ribbon", "checkerboard.rectangle", .cbIcon) { start(false) }.keyboardShortcut(.defaultAction)
                card("Simple", "Four buttons, and the rest one click away", "star.fill", .cbGreen) { start(true) }
            }.padding(.vertical, 8)
            Button("Skip the Tour") { dismiss() }.buttonStyle(.borderless).keyboardShortcut(.cancelAction)
        }.padding(32).frame(width: 540)
    }
    private func card(_ t: String, _ s: String, _ i: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(spacing: 8) {
                Image(systemName: i).font(.system(size: 38)).foregroundStyle(c).frame(maxWidth: .infinity).frame(height: 96).background(c.opacity(0.14), in: .rect(cornerRadius: 14))
                Text(t).font(.system(size: 18, weight: .bold)); Text(s).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            }.padding(14).contentShape(.rect)
        }.buttonStyle(RibbonStyle(lit: false)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.cbLine).allowsHitTesting(false) }
    }
}

// MARK: Ready-made repertoires
/// Openings that come with the app, made from its book of master games. Each becomes a database of the reader's own.
struct ReadyMade: Identifiable {
    let name: String, about: String, black: Bool, games: [Game]
    var id: String { name + (black ? "b" : "w") }
    @MainActor var url: URL { Library.installed.appendingPathComponent("\(name.replacingOccurrences(of: ":", with: ",")) (\(black ? "Black" : "White")).pgn") }
    static let all: [ReadyMade] = {
        guard let u = Bundle.main.url(forResource: "repertoires", withExtension: "pgn"), let t = try? String(contentsOf: u, encoding: .utf8) else { return [] }
        var out: [ReadyMade] = []
        for var g in PGN.parse(t) {
            let h = g.header, black = h.source == "Black"; g.header.source = ""; g.header.annotator = ""
            if let l = out.last, l.name == h.event, l.black == black { out[out.count - 1] = ReadyMade(name: l.name, about: l.about, black: black, games: l.games + [g]) } else { out.append(ReadyMade(name: h.event, about: h.annotator, black: black, games: [g])) }
        }
        return out
    }()
}
struct ReadyPage: View {
    @State private var have: Set<String> = []
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: "Ready-Made Repertoires", detail: "Lines that masters play, for you to edit and train") { SearchPill() }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach([false, true], id: \.self) { b in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(b ? "With Black" : "With White").font(.system(size: 20, weight: .bold))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) { ForEach(ReadyMade.all.filter { $0.black == b }) { card($0) } }
                        }
                    }
                }.padding(28)
            }
        }.onAppear(perform: look)
    }
    private func look() { have = Set(ReadyMade.all.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id)) }
    private func card(_ r: ReadyMade) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(r.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Text(r.about).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            Text("\(r.games.count) chapter\(r.games.count == 1 ? "" : "s"), \(r.games.reduce(0) { $0 + $1.nodes.count { $0.children.isEmpty } }) lines").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if have.contains(r.id) { Button("Open") { Go.list(r.url) }.buttonStyle(.borderedProminent) } else { Button("Get") { get(r) }.buttonStyle(.borderedProminent).help("Adds it to your databases, to edit as you like") }
                Button("Add to My Lines") { Repertoires.add(r.games, black: r.black) }.help("Adds the lines to your \(r.black ? "Black" : "White") repertoire, to train them")
            }.padding(.top, 4)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.cbPaper, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.cbLine).allowsHitTesting(false) }
    }
    private func get(_ r: ReadyMade) {
        do { try r.games.map(PGN.write).joined(separator: "\n").write(to: r.url, atomically: true, encoding: .utf8); Library.shared.refresh(); look() } catch { Library.shared.error = error.localizedDescription }
    }
}
