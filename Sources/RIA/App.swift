import CBCore
import SwiftUI
import UniformTypeIdentifiers

@main struct RIAApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        Window("ChessAic Reader", id: "database") { DatabaseWindow().handlesExternalEvents(preferring: ["*"], allowing: ["*"]) }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1060, height: 700).defaultLaunchBehavior(.presented).commands { Commands() }
        WindowGroup(id: "list", for: URL.self) { $url in if let url { ListWindow(url: url) } }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1180, height: 740).handlesExternalEvents(matching: [])
        WindowGroup(id: "board", for: BoardRequest.self) { $r in BoardWindow(request: $r) }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1280, height: 820).handlesExternalEvents(matching: [])
        WindowGroup(id: "report", for: ReportRequest.self) { $r in if let r { ReportWindow(r: r) } }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1080, height: 780).handlesExternalEvents(matching: []).restorationBehavior(.disabled)
        Settings { SettingsView() }
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        // Writing to an engine that has just stopped would otherwise end the whole app, without a crash report.
        signal(SIGPIPE, SIG_IGN)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Engine.rest(!NSApp.occlusionState.contains(.visible)) } }
        Cloud.shared.start()
        Task { try? await Task.sleep(for: .seconds(15)); await OnlineDatabase.shared.daily(); await Updater.daily() }
        Task { try? await Task.sleep(for: .seconds(8)); await Library.shared.follow() }
        if UserDefaults.standard.bool(forKey: "lend") { RemoteEngines.shared.lend(true) }
        UserDefaults.standard.register(defaults: ["autoUpdate": true, "figurines": true, "coordinates": true, "showLast": true, "textSize": 14.0, "multipv": 1, "folders": true])
        NSApp.setActivationPolicy(.regular)
        if let u = Bundle.main.url(forResource: "openings", withExtension: "tsv"), let t = try? String(contentsOf: u, encoding: .utf8) { Openings.load(t) }
        TableStore.shared.open()
        // Started in the background, macOS may open no window at all.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !NSApp.windows.contains(where: { $0.isVisible || $0.isMiniaturized }) { Go.database() } }
        // ChessBase habits: outside the board and text fields, Ctrl with a letter does what ⌘ with it does.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let r = e.window?.firstResponder, m = e.modifierFlags.intersection([.command, .control, .option])
            // The arrows step through the game wherever the focus is in its window, short of text, lists and controls that use them.
            if m.isEmpty, [123, 124, 125, 126, 115, 119].contains(e.keyCode), let w = Go.front, w.window != nil, w.window === e.window || Floats.shared.owner(e.window) === w, e.window?.attachedSheet == nil, !w.touring,
               !(r is NSText), !(r is BoardNSView), !(r is NotationText), !(r is NSSlider), !(r is NSSegmentedControl), !((r is NSTableView || r is NSScrollView) && [125, 126].contains(e.keyCode)) {
                if boardKey(e, w.session) { return nil }
            }
            // Space plays and pauses a video that is in a window of its own.
            if m.isEmpty, e.keyCode == 49, !(r is NSText), let w = Go.front, w.window === e.window, w.places[.video] == .window, let v = w.session.video { v.toggle(); return nil }
            guard m == .control, !(r is BoardNSView), !(r is NSText), let c = e.charactersIgnoringModifiers, c.first?.isLetter == true,
                  let k = NSEvent.keyEvent(with: .keyDown, location: e.locationInWindow, modifierFlags: e.modifierFlags.subtracting(.control).union(.command), timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: e.isARepeat, keyCode: e.keyCode),
                  NSApp.mainMenu?.performKeyEquivalent(with: k) == true else { return e }
            return nil
        }
    }
    func application(_ a: NSApplication, open urls: [URL]) { Task { @MainActor in openFiles(urls) } }
    func applicationWillTerminate(_ n: Notification) {
        Quit.conversions.filter(\.isRunning).forEach { $0.terminate() }
        // What a stopped conversion leaves has a bare UUID for a name.
        let dir = VideoModel.videos
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: f.deletingPathExtension().lastPathComponent) != nil { try? FileManager.default.removeItem(at: f) }
    }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply { Go.boards.allObjects.allSatisfy { $0.session.mayLeave() } ? .terminateNow : .terminateCancel }
}

/// What a board window shows. The same game never opens twice.
/// `node` is the move to show; `prep` opens the Reference tab on the games of one player.
struct BoardRequest: Codable, Hashable { var db: URL?, index: Int?, video: URL?, pgn: String?, new: UUID?, node: Int?, prep: ReferenceFilter?, tour: Bool?, panel: String?, level: Int?, review: Bool?, record: Bool? }

/// Opens windows from anywhere.
@MainActor enum Go {
    static var window: OpenWindowAction?
    static let boards = NSHashTable<WindowState>.weakObjects()
    static weak var front: WindowState?
    static func database() { window?(id: "database") }
    static func list(_ u: URL) { if Library.shared.model(u) != nil { window?(id: "list", value: u) } }
    static func board(_ r: BoardRequest) { window?(id: "board", value: r) }
    /// Opens a game, at a move when one is given; a window that already shows the game comes forward.
    static func board(_ db: URL, _ i: Int, at node: Int = 0) {
        if node > 0, let w = boards.allObjects.first(where: { $0.session.database?.id == db && $0.session.index == i && node < $0.session.game.nodes.count }) { w.session.go(node); board(BoardRequest(db: db, index: i)) }
        else { board(BoardRequest(db: db, index: i, node: node > 0 ? node : nil)) }
    }
    static func board(_ g: Game) { board(BoardRequest(pgn: PGN.write(g), new: UUID())) }
    static func report(_ r: ReportRequest) { window?(id: "report", value: r) }
    static func new() { board(BoardRequest(new: UUID())) }
    static func sheet(_ s: HomeSheet) { database(); Library.shared.sheet = s }
    static func last() {
        if let l = UserDefaults.standard.stringArray(forKey: "last"), l.count == 2, let i = Int(l[1]), FileManager.default.fileExists(atPath: l[0]) { board(URL(fileURLWithPath: l[0]), i) }
    }
}

/// Databases open where they are; everything that must be unpacked is installed.
@MainActor func openFiles(_ urls: [URL]) {
    let direct = urls.filter { ["cbh", "pgn", "chessaic", "ctg"].contains($0.pathExtension.lowercased()) }, rest = urls.filter { !direct.contains($0) }
    direct.forEach(Library.shared.link)
    if let u = direct.first(where: { $0.pathExtension.lowercased() != "ctg" }) { Go.list(u) }
    if !rest.isEmpty { Go.database(); Library.shared.install(rest) }
}
@MainActor func choose(install: Bool) {
    let p = NSOpenPanel(); p.canChooseDirectories = true; p.allowsMultipleSelection = true
    p.message = install ? "Choose a DVD, disc image, installer (.exe), archive (.cbv) or database to install" : "Choose a database or opening book"
    p.prompt = install ? "Install" : "Open"
    if p.runModal() == .OK { install ? Library.shared.install(p.urls) : openFiles(p.urls) }
}
@MainActor func email(_ games: [Game], _ name: String) {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".pgn")
    do { try games.map(PGN.write).joined(separator: "\n").write(to: u, atomically: true, encoding: .utf8) } catch { Library.shared.error = error.localizedDescription; return }
    if let s = NSSharingService(named: .composeEmail), s.canPerform(withItems: [u]) { s.perform(withItems: [u]) } else { Library.shared.error = "No mail program is set up on this Mac." }
}

/// What all windows share: the blue strip reaches the top edge, files can be dropped anywhere.
struct Chrome: ViewModifier {
    var w: WindowState?, home = false
    @Environment(\.openWindow) private var open
    @AppStorage("appearance") private var appearance = ""
    func body(content: Content) -> some View {
        content.modifier(TourLayer(w: w, home: home)).background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea(edges: .top)
            .dropDestination(for: URL.self) { u, _ in openFiles(u); return true }
            .onAppear { Go.window = open }
            .onChange(of: appearance, initial: true) { NSApp.appearance = appearance == "dark" ? NSAppearance(named: .darkAqua) : appearance == "light" ? NSAppearance(named: .aqua) : nil }
    }
}

/// Games one after another, with a heading when they belong together.
@MainActor func printGames(_ games: [Game], title: String = "") {
    let i = NSPrintInfo.shared.copy() as! NSPrintInfo; i.horizontalPagination = .fit; i.isVerticallyCentered = false
    let v = NSTextView(frame: NSRect(x: 0, y: 0, width: i.paperSize.width - i.leftMargin - i.rightMargin, height: 100)), t = NSMutableAttributedString()
    v.appearance = NSAppearance(named: .aqua)
    if !title.isEmpty { t.append(NSAttributedString(string: title + "\n\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 22)])) }
    for g in games {
        let h = g.header
        t.append(NSAttributedString(string: "\(title.isEmpty ? gameTitle(h) : h.white)\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 16)]))
        if title.isEmpty { t.append(NSAttributedString(string: [h.event, h.site, h.dateText, h.eco].filter { !$0.isEmpty }.joined(separator: ", ") + "\n\n", attributes: [.font: NSFont.systemFont(ofSize: 11)])) }
        t.append(Notation(g, size: 12).out); t.append(NSAttributedString(string: "\n\n"))
    }
    v.textStorage!.setAttributedString(t); v.sizeToFit()
    NSPrintOperation(view: v, printInfo: i).run()
}

enum Dialog: String, Identifiable { case header, setup, goto, before, after, engines; var id: String { rawValue } }

/// One board window.
@MainActor @Observable final class WindowState {
    static let tabs = ["Notation", "Review", "Table", "Training", "Score sheet", "Openings Book", "Online", "Reference", "Plans", "Monte Carlo", "Endgames"]
    let session = Session()
    weak var window: NSWindow?
    let chat = Chat()
    var chatting = false
    func toggleChat() { withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.25)) { chatting.toggle() } }
    private(set) var model: DatabaseModel?
    var dialog: Dialog?
    var three = false
    var ribbon = "Home"
    var folded = false
    var tab = "Notation"
    var filter = ReferenceFilter()     // which games the Reference tab counts
    var side = 0.5
    var videoAt = 0.52
    var kibitzerAt = 0.7
    var notes = true
    var leftAt = 0.3
    var places: [Pane: PaneSpot] = [:]    // panes in windows of their own, see Panes.swift
    var small = false                  // the video is only its controls below the board, and plays on
    var target: PaneSpot?                 // where the pane being dragged would land
    var touring = false
    var recorder: Recorder?
    private var begun = false
    /// What the window holds now. Its request follows, so opening a game again or reopening the app shows that game.
    var shown: BoardRequest? {
        if let v = session.video { return BoardRequest(db: (session.database ?? model)?.id, video: v.url) }
        guard let m = session.database, let i = session.index else { return nil }
        return BoardRequest(db: m.id, index: i)
    }

    func begin(_ r: BoardRequest?) {
        guard !begun else { return }
        begun = true; session.owner = self; Go.boards.add(self); Go.front = self
        if let u = r?.db, FileManager.default.fileExists(atPath: u.path) { model = Library.shared.model(u) }
        if let m = model, let i = r?.index, i < m.db.count { session.open(m, i); if let n = r?.node, n < session.game.nodes.count { session.go(n) } }
        else if let v = r?.video, FileManager.default.fileExists(atPath: v.path) { session.play(v); layout("Video") }
        else if let g = r?.pgn.flatMap({ PGN.parse($0).first }) { session.load(g) }
        else { session.new() }
        if let f = r?.prep { filter = f; session.flipped = f.color == 1; tab = "Reference" }
        if let t = r?.panel { tab = t }
        if let l = r?.level { session.playLevel(l) }
        if r?.review == true { session.reviewGame() }
        if r?.record == true { record(into: model) }
        if r?.tour == true { touring = true }
    }
    func nextTab() { let t = Self.tabs; tab = t[((t.firstIndex(of: tab) ?? 0) + 1) % t.count] }
    func layout(_ n: String) {
        notes = n != "Board Only"; small = !notes && session.video != nil && places[.video] == nil
        for p in Pane.allCases where notes { put(p, n == "Three Columns" && (p == .video || p == .engines) ? .left : .right) }
        leftAt = 0.3
        side = ["Big Notation": 0.32, "Big Board": 0.66, "Video": 0.5, "Three Columns": 0.55][n] ?? 0.5; videoAt = 0.52; kibitzerAt = n == "Big Engine" ? 0.35 : 0.7
    }
    /// From a text a link opens its own window, from a game it stays here.
    private func open(_ m: DatabaseModel, _ i: Int) { if session.text != nil { Go.board(m.id, i) } else if session.mayLeave() { session.open(m, i) } }
    private func play(_ u: URL) { if session.text != nil { Go.board(BoardRequest(db: (session.database ?? model)?.id, video: u)) } else { session.play(u) } }
    func neighbour(_ d: Int) { if session.mayLeave() { session.neighbour(d) } }
    func new(_ p: Position = .start) { if session.mayLeave() { session.new(p) } }
    /// Links in database texts: tag_game, tag_stream and plain files.
    func follow(_ link: String) {
        let a = link.trimmingCharacters(in: CharacterSet(charactersIn: ");")).split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) }
        guard let kind = a.first, a.count > 1, let db = session.database?.db ?? model?.db else { return }
        if kind == "tag_game", a.count >= 8 {
            if let best = linkedGame(db, a), let m = session.database ?? model { open(m, best) } else { Library.shared.error = "The linked game was not found in this database." }
        } else { medium(a.count > 3 ? linkedVideo(link) ?? a[1] : a[1]) }   // a name with commas comes in pieces
    }
    /// Opens a file that a game or text names, by its Windows path below the database's folder.
    func medium(_ path: String) {
        guard let db = session.database?.db ?? model?.db else { return }
        let folder = db.url.deletingLastPathComponent(), file = path.replacingOccurrences(of: "\\", with: "/")
        let side = db.url.deletingPathExtension().lastPathComponent + ".html/" + (file.split(separator: "/").last ?? "")
        for f in [file, side] {
            for e in ["", "mp4", "wmv"] {
                guard var u = try? safePath(f, in: folder) else { continue }
                if !e.isEmpty { u = u.deletingPathExtension().appendingPathExtension(e) }
                guard FileManager.default.fileExists(atPath: u.path) else { continue }
                let x = u.pathExtension.lowercased()
                if ["mp4", "wmv", "wma", "wav", "mp3", "m4v", "avi", "mov"].contains(x) { play(u) }
                else if ["jpg", "jpeg", "png", "gif", "bmp", "pdf", "txt"].contains(x) { NSWorkspace.shared.open(u) }
                else { Library.shared.error = "“\(u.lastPathComponent)” cannot be shown." }
                return
            }
        }
        Library.shared.error = "“\(file.split(separator: "/").last ?? "")” is missing from this database’s folder."
    }
    func exportHTML() {
        let n = Notation(session.game)
        let d = (try? n.out.data(from: NSRange(location: 0, length: n.out.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue])) ?? Data()
        let h = session.game.header, title = "<h2>\(esc(gameTitle(h)))</h2><p>\(esc([h.event, h.site, h.dateText].filter { !$0.isEmpty }.joined(separator: ", ")))</p>"
        let s = String(decoding: d, as: UTF8.self)
        savePanel(s.replacingOccurrences(of: "<body>", with: "<body>\(title)"), name: gameTitle(h) + ".html", type: .html)
    }
    private func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
    /// Adds the moves up to the board's position, or the whole game with its variations, to a repertoire.
    func addToRepertoire(black: Bool, line: Bool) {
        var g = session.game
        if line { var l = Game(), n = 0; l.start = g.start; for x in g.path(to: session.node) { n = l.play(g.nodes[x].move, at: n) }; g = l }
        Repertoires.add([g], black: black)
    }
    func printGame() { printGames([session.game]) }
    func printBoard() {
        let v = BoardNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400)); v.appearance = NSAppearance(named: .aqua); v.position = session.position; v.turned = session.flipped
        NSPrintOperation(view: v).run()
    }
    func paste() {
        guard let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), session.mayLeave() else { return }
        if let p = Position(fen: s) { session.new(p) } else if let g = PGN.parse(s).first { session.load(g) } else { Library.shared.error = "The clipboard holds no game or position." }
    }
}

extension FocusedValues { @Entry var window: WindowState?; @Entry var list: ListState? }

struct Commands: SwiftUI.Commands {
    @FocusedValue(\.window) private var focused
    private var w: WindowState? { focused ?? Floats.shared.front }
    @FocusedValue(\.list) private var l
    @Environment(\.openWindow) private var open
    @AppStorage("coordinates") private var coordinates = true
    @AppStorage("showLast") private var showLast = true
    @AppStorage("sounds") private var sounds = false
    var body: some SwiftUI.Commands {
        let s = w?.session, moved = (s?.node ?? 0) > 0, _ = Go.window = open
        CommandGroup(after: .appInfo) { Button("Check for Updates…") { Task { await Updater.check() } }; Button("Welcome Tour") { Tour.start() } }
        CommandGroup(replacing: .newItem) {
            Button("New Game") { if let w { w.new() } else { Go.new() } }.keyboardShortcut("n")
            Button("Board Window") { Go.new() }.keyboardShortcut("b")
            Button("Open…") { choose(install: false) }.keyboardShortcut("o")
            Button("Database Window") { Go.database() }.keyboardShortcut("0")
            Divider()
            Button("Install Database…") { choose(install: true) }.keyboardShortcut("i")
            Button("Purchased Data") { Go.database(); Library.shared.addFromWhisky() }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
            Button("Save") { s?.save() }.keyboardShortcut("s").disabled(s?.edited != true)
            Button("Edit Game Data…") { w?.dialog = .header }.keyboardShortcut("d").disabled(s == nil)
            Divider()
            Button("Export as PGN…") { if let s { savePanel(PGN.write(s.game), name: gameTitle(s.game.header) + ".pgn") } else { l?.export() } }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(s == nil && l == nil)
            Button("Generate HTML…") { w?.exportHTML() }.disabled(s == nil)
            Button("E-Mail Selected Games…") { if let s { email([s.game], gameTitle(s.game.header)) } else { l?.mail() } }.disabled(s == nil && l == nil)
        }
        CommandGroup(replacing: .printItem) { Button("Print Game…") { w?.printGame() }.keyboardShortcut("p").disabled(s == nil); Button("Print Diagram…") { w?.printBoard() }.disabled(s == nil) }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { if let s { s.undoEdit() } else { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) } }.keyboardShortcut("z").disabled(s?.canUndo == false)
            Button("Redo") { if let s { s.redoEdit() } else { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(s?.canRedo == false)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Game") { if let s { copyText(PGN.write(s.game)) } else { l?.copy() } }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(s == nil && l == nil)
            Button("Copy Position") { if let s { copyText(s.position.fen) } }.keyboardShortcut("c", modifiers: [.command, .option]).disabled(s == nil)
            Button("Paste Game or Position") { w?.paste() }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(s == nil)
            Divider()
            Button("Text After Move…") { w?.dialog = .after }.disabled(s == nil); Button("Text Before Move…") { w?.dialog = .before }.disabled(!moved)
            Button("Promote Variation") { s?.promote() }.disabled(!moved); Button("Delete Variation") { s?.deleteVariation() }.keyboardShortcut("y").disabled(!moved)
            Button("Delete Remaining Moves") { s?.deleteRemaining() }.disabled(s == nil); Button("Delete Previous Moves") { s?.deletePrevious() }.disabled(!moved)
            Button("Delete All Variations") { s?.clearVariations() }.disabled(s == nil); Button("Delete All Commentary") { s?.clearNotes() }.disabled(s == nil)
            Button("Delete All Variations and Commentary") { s?.clearAll() }.keyboardShortcut("y", modifiers: [.command, .shift]).disabled(s == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("Search for a Command…") { Tour.front?.searching.toggle() }.keyboardShortcut("k")
            Button(l == nil ? "Flip Board" : "Filter List…") { if let l { l.search = true } else { s?.flipped.toggle() } }.keyboardShortcut("f").disabled(s == nil && l == nil)
            Button(w?.three == true ? "Board 2D" : "3D Board") { w?.three.toggle() }.disabled(s == nil)
            Toggle("Coordinates", isOn: $coordinates); Toggle("Show Arrows", isOn: $showLast); Toggle("Board Sounds", isOn: $sounds)
            Menu("Layout") { ForEach(layouts, id: \.0) { n in Button(n.0) { w?.layout(n.0) } } }.disabled(w == nil)
            Menu("Arrange Panes") { if let w { ArrangeMenu(w: w) } }.disabled(w == nil)
            Divider()
        }
        CommandMenu("Game") {
            Button("Load Next Game") { w?.neighbour(1) }.keyboardShortcut(.downArrow).disabled(s?.index == nil); Button("Load Previous Game") { w?.neighbour(-1) }.keyboardShortcut(.upArrow).disabled(s?.index == nil)
            Button("Load Last Game") { Go.last() }
            Divider()
            Button("Go to Move…") { w?.dialog = .goto }.keyboardShortcut("g").disabled(s == nil)
            Button("Go to Game Start") { s?.toStart() }.keyboardShortcut(.leftArrow).disabled(s == nil); Button("Go to Game End") { s?.toEnd() }.keyboardShortcut(.rightArrow).disabled(s == nil)
            Button(s?.autoplay == true ? "Stop Replay" : "Replay") { s?.autoplay.toggle() }.keyboardShortcut("r").disabled(s == nil)
            Button("Position Setup…") { w?.dialog = .setup }.keyboardShortcut("u").disabled(s == nil)
            Divider()
            Toggle("Assistant", isOn: Binding { w?.chatting == true } set: { _ in w?.toggleChat() }).keyboardShortcut("j").disabled(w == nil)
            Button("Game Review") { s?.reviewGame() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(s == nil || s?.analysis != nil)
            Toggle("Best Move Arrows", isOn: Binding { s?.hints == true } set: { s?.hints = $0 }).keyboardShortcut("b", modifiers: [.command, .shift]).disabled(s == nil)
            Button("Full Analysis") { s?.analyseGame(ms: 500) }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(s == nil || s?.analysis != nil)
            Menu("Repertoire") {
                ForEach([false, true], id: \.self) { b in Button("Add Line to \(b ? "Black" : "White")") { w?.addToRepertoire(black: b, line: true) }.disabled((s?.node ?? 0) == 0) }
                Divider(); Button("Open Repertoire") { Go.report(.repertoire(black: false)) }.keyboardShortcut("t", modifiers: [.command, .shift])
            }
            Button("Get Engines…") { w?.dialog = .engines }.disabled(s == nil)
            Button("Plans in Words") { w?.tab = "Plans" }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(w == nil)
            Button("Monte Carlo") { w?.tab = "Monte Carlo" }.disabled(w == nil)
            Button("Default Kibitzer") { s?.toggleKibitzer() }.keyboardShortcut("k", modifiers: [.command, .option]).disabled(s == nil)
            Button("Remove All Kibitzers") { s?.removeKibitzers() }.disabled(s?.kibitzers.isEmpty != false)
        }
    }
}
