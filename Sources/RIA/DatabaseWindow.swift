import CBCore
import SwiftUI
import UniformTypeIdentifiers

/// A place in the folder tree.
enum Place: Hashable { case mine, purchased, folder(URL), group(String) }

private let kinds: Set<String> = ["cbh", "pgn", "chessaic", "ctg", "cbv", "cbz", "exe", "iso", "msi"]
private func contents(_ u: URL) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? [])
        .filter { $0.isFolder ? $0.pathExtension.lowercased() != "html" : kinds.contains($0.pathExtension.lowercased()) }
        .sorted { ($0.isFolder ? 0 : 1, $0.lastPathComponent.lowercased()) < ($1.isFolder ? 0 : 1, $1.lastPathComponent.lowercased()) }
}
private extension URL {
    var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false }
    var isDatabase: Bool { ["cbh", "pgn", "chessaic"].contains(pathExtension.lowercased()) }
    var label: String { isFolder ? lastPathComponent : deletingPathExtension().lastPathComponent }
}
@MainActor private enum Covers {
    static var seen: [URL: NSImage?] = [:]
    /// Trainers keep their cover as an .ico beside the database.
    static func image(_ u: URL) -> NSImage? {
        if let i = seen[u] { return i }
        let i = u.isDatabase ? NSImage(contentsOf: u.deletingPathExtension().appendingPathExtension("ico")) : nil
        seen[u] = .some(i); return i
    }
}

private struct FileIcon: View {
    let url: URL, size: CGFloat
    private var look: (String, Color) {
        if url.isFolder { return ("folder.fill", .cbIcon) }
        switch url.pathExtension.lowercased() {
        case "ctg": return ("book.closed.fill", .cbGreen)
        case "cbv", "cbz": return ("archivebox.fill", .cbGold)
        case "exe", "iso", "msi": return ("opticaldisc.fill", .cbGrey)
        default: return ("cylinder.split.1x2.fill", url == Library.clip ? .cbGold : .cbIcon)
        }
    }
    var body: some View {
        Group {
            if let i = Covers.image(url) { Image(nsImage: i).resizable().scaledToFit().clipShape(.rect(cornerRadius: size / 9)) }
            else {
                let (s, c) = look
                Image(systemName: s).resizable().scaledToFit().symbolRenderingMode(.hierarchical).foregroundStyle(c).padding(size * 0.12)
            }
        }.frame(width: size, height: size)
    }
}

struct DatabaseWindow: View {
    @Bindable private var library = Library.shared
    @State private var tab = "Home"
    @State private var folded = false
    @State private var place = Place.mine
    @State private var picked: URL?
    @State private var pickedGroup: String?
    @State private var chosen: (db: URL, game: Int)?
    @State private var find = ""
    @State private var password = ""
    @State private var files: [URL] = []
    @State private var split = 0.42
    @State private var page = 0.62
    @State private var preview = Session()
    @AppStorage("simple") private var simple = false
    @AppStorage("icons") private var icons = "Big Icons"
    @AppStorage("listSize") private var size = 13.0
    @AppStorage("appearance") private var appearance = ""
    @AppStorage("folders") private var folders = true
    @AppStorage("quickBoard") private var quick = true
    @Environment(\.accessibilityReduceMotion) private var still
    private var model: DatabaseModel? { picked.flatMap { $0.isDatabase ? library.model($0) : nil } }
    private var group: String? { if case .group(let n) = place { n } else { nil } }
    private var path: URL? { if case .folder(let u) = place { return u }; return place == .purchased ? Library.installed : nil }

    var body: some View {
        VStack(spacing: 0) {
            Ribbon(title: "Database", tabs: ["Home", "View"], tab: $tab, folded: $folded) {
                Quick(Act("Open Database", "folder") { choose(install: false) }); Quick(Act("New Game", "plus.square") { Go.new() }); Quick(Act("Load Last Game", "clock.arrow.circlepath") { Go.last() })
            } file: {
                Button("Welcome Tour") { Tour.start() }; Divider()
                Button("New Database…") { library.newDatabase() }; Button("Database Builder…") { library.sheet = .build }; Button("Open…") { choose(install: false) }; Button("Install DVD or Download…") { choose(install: true) }
                Divider(); SettingsLink { Text("Options…") }
            } content: { if tab == "Home" { home } else { view } }
            HStack(spacing: 8) {
                if simple { SimpleHome() } else {
                if folders { tree.frame(width: 220).pane() }
                Split(across: false, at: $split) { shelf.pane().padding(.bottom, 2) } b: { list.pane().padding(.top, 2) }.tour("Library")
                }
            }.padding(.horizontal, 8)
            StatusBar { Text(picked?.path ?? path?.path ?? group ?? "My Databases"); Spacer(); if let m = model { Text("\(m.db.count.formatted()) Games") } }
        }
        .frame(minWidth: 760, minHeight: 480)
        .overlay(alignment: .bottom) { if let j = library.job { card(j).padding(28).transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.snappy(duration: 0.28, extraBounce: 0), value: library.job == nil)
        .modifier(Chrome(home: true))
        .onReceive(NotificationCenter.default.publisher(for: .init("tour"))) { _ in tab = "Home"; folded = false }
        .alert("Password for “\(library.passwordFor?.lastPathComponent ?? "")”", isPresented: Binding { library.passwordFor != nil } set: { if !$0 { library.passwordFor = nil } }) {
            SecureField("Password", text: $password)
            Button("Unlock") { [u = library.passwordFor, password] in self.password = ""; if let u { library.install([u], password: password) } }
            Button("Cancel", role: .cancel) { password = "" }
        }
        .sheet(item: Bindable(library).sheet) { s in switch s { case .online: OnlineGamesSheet(); case .cloud: CloudSheet(); case .games: OnlineDatabaseSheet(); case .build: BuilderSheet() } }
        .onAppear { fill(); if picked == nil { picked = files.first { Covers.image($0) != nil } ?? files.first } }
        .onChange(of: place) { fill(); picked = nil; pickedGroup = nil }
        // What is opened, made or installed while a folder is open goes into that folder.
        .onChange(of: library.databases) { old, new in if let group { for u in new where !old.contains(u) && library.group(of: u) == nil { library.move(u, to: group) } }; fill() }
        .onChange(of: library.groups) { if let group, library.groups[group] == nil { place = .mine }; fill() }
        .onChange(of: library.show, initial: true) { if let u = library.show { library.show = nil; place = library.group(of: u).map(Place.group) ?? (library.isInstalled(u) ? .purchased : .mine); DispatchQueue.main.async { picked = u } } }
    }
    private func fill() {
        switch place {
        case .mine: files = [Library.myGames] + (library.databases + library.books).filter { library.group(of: $0) == nil }
        case .group(let n): files = ([Library.myGames] + library.databases + library.books).filter { library.group(of: $0) == n }
        case .purchased: files = (library.databases + library.books).filter { library.isInstalled($0) && $0 != Library.myGames && $0 != Library.clip }
        case .folder(let u): files = contents(u)
        }
    }

    @ViewBuilder private var home: some View {
        Group_("Database") {
            Big(Act("Open", "folder.fill", .cbGold) { choose(install: false) })
            Big(Act("New Database", "plus.square.fill", .cbGreen) { library.newDatabase() }); Big(Act("New Folder", "folder.badge.plus", .cbGold) { place = .mine; library.nameGroup() }); Big(Act("Database Builder", "hammer.fill", .cbGold) { library.sheet = .build }); Big(Act("Online Database", "globe.europe.africa.fill", .cbGreen) { library.sheet = .games }); Big(Act("Online Games", "globe") { library.sheet = .online }).tour("Online Games"); Big(Act("Player Encyclopedia", "person.text.rectangle.fill") { Go.report(.players) }); Big(Act("Share Between Computers", "arrow.triangle.2.circlepath.icloud.fill") { library.sheet = .cloud })
            Big(Act("Purchased Data", "bag.fill") { library.refresh(); place = .purchased; library.addFromWhisky() })
            Big(Act("Show Contents of DVD", "opticaldisc.fill", .cbGrey) { place = .folder(URL(fileURLWithPath: "/Volumes")) })
            Big(Act("Go Up One Level", "arrow.up.square.fill", .cbGreen, on: group != nil || path != nil && path!.path != "/") { up() })
            Big(Act("Install", "square.and.arrow.down.fill", .cbGreen) { choose(install: true) })
        }
        Group_("Board") { Big(Act("My Games", "star.fill", .cbGold) { Go.list(Library.myGames) }); Big(Act("Board", "checkerboard.rectangle", .cbRed) { if let c = chosen, c.db == picked { Go.board(c.db, c.game) } else { Go.new() } }); Big(Act("Repertoire", "book.pages.fill", .cbGreen) { Go.report(.repertoire(black: false)) }).tour("Repertoire"); Big(Act("Ready-Made Repertoires", "books.vertical.fill", .cbGold) { Go.report(.ready) }) }
        Group_("Improve") {
            Big(Act("My Puzzles", "puzzlepiece.fill", .cbGold) { Go.report(.puzzles) }).tour("My Puzzles"); Big(Act("My Progress", "chart.line.uptrend.xyaxis", .cbGreen) { Go.report(.progress) })
            Big(Act("Endgame Practice", "target", .cbRed) { Go.board(BoardRequest(new: UUID(), panel: "Endgames")) })
            BigMenu(title: "Practice Opponents", icon: "person.2.fill", tint: .cbGreen) { ForEach(strengths, id: \.rating) { l in Button("Around \(l.rating)") { Go.board(BoardRequest(new: UUID(), level: l.rating)) } } }
        }
        Group_("Database") {
            Small(Act("Open Games List", "list.bullet.rectangle", on: model != nil) { if let u = picked { Go.list(u) } },
                  Act("Show in Finder", "magnifyingglass", on: picked != nil) { if let u = picked { NSWorkspace.shared.activateFileViewerSelecting([u]) } },
                  Act("Remove", "trash", .cbRed, on: removable(picked)) { if let u = picked { remove(u) } })
        }
    }
    @ViewBuilder private var view: some View {
        Group_("Panes") { Switches { Toggle("Folders", isOn: $folders); Toggle("Quick Board", isOn: $quick) } }
        Group_("Icons") { Picker("Icons", selection: $icons) { ForEach(["Details", "Tile", "Small Icons", "Medium Icons", "Big Icons", "Huge Icons"], id: \.self) { Text($0) } }.labelsHidden().frame(width: 140).padding(8) }
        Group_("Font") { Small(Act("Larger", "textformat.size.larger") { size = min(size + 1, 22) }, Act("Smaller", "textformat.size.smaller") { size = max(size - 1, 10) }) }
        Group_("Appearance") { Picker("Appearance", selection: $appearance) { Text("Automatic").tag(""); Text("Light").tag("light"); Text("Dark").tag("dark") }.labelsHidden().frame(width: 120).padding(8) }
    }
    private func up() { if group != nil { place = .mine } else if let p = path { place = .folder(p.deletingLastPathComponent()) } }
    private func removable(_ u: URL?) -> Bool { u.map { library.databases.contains($0) && $0 != Library.myGames && $0 != Library.clip } ?? false }

    private var tree: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Folders", close: { folders = false }) { Button("Refresh") { library.refresh(); fill() } }
            List(selection: Binding<Place?> { place } set: { if let p = $0 { place = p } }) {
                Label("My Databases", systemImage: "cylinder.split.1x2").tag(Place.mine).dropDestination(for: String.self) { l, _ in drop(l, nil) }
                ForEach(library.groupNames, id: \.self) { n in
                    Label(n, systemImage: "folder").lineLimit(1).padding(.leading, 14).tag(Place.group(n)).dropDestination(for: String.self) { l, _ in drop(l, n) }.contextMenu { groupMenu(n) }
                }
                Label("Purchased Data", systemImage: "bag").tag(Place.purchased)
                Section("On This Mac") {
                    ForEach([("Desktop", "menubar.dock.rectangle"), ("Documents", "doc"), ("Downloads", "arrow.down.circle")], id: \.0) { n, i in Branch(url: URL.homeDirectory.appendingPathComponent(n), icon: i) }
                    Branch(url: .homeDirectory, icon: "house"); Branch(url: URL(fileURLWithPath: "/Volumes"), icon: "externaldrive", title: "Discs and Drives")
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
            TextField("Search", text: $find, prompt: Text("Search")).textFieldStyle(.roundedBorder).padding(8)
        }
    }
    private var shown: [URL] { find.isEmpty ? files : (place == .mine ? [Library.myGames] + library.databases + library.books : files).filter { $0.label.localizedCaseInsensitiveContains(find) } }
    private var tiles: [String] { place != .mine ? [] : library.groupNames.filter { find.isEmpty || $0.localizedCaseInsensitiveContains(find) } }
    /// Databases are dragged as plain paths, so the window does not take them for files to open.
    private func drop(_ l: [String], _ n: String?) -> Bool {
        let u = ([Library.myGames] + library.databases + library.books).filter { l.contains($0.path) }
        u.forEach { library.move($0, to: n) }; return !u.isEmpty
    }
    @ViewBuilder private func groupMenu(_ n: String) -> some View {
        Button("Open") { place = .group(n) }
        Button("Rename…") { let here = group == n; if let new = library.nameGroup(n), here { place = .group(new) } }
        Divider(); Button("Remove Folder, Keep Databases") { library.removeGroup(n) }
    }
    private func tile(_ n: String, _ d: CGFloat, _ wide: Bool) -> some View {
        let on = n == pickedGroup, l = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
        return l {
            Image(systemName: "folder.fill").resizable().scaledToFit().symbolRenderingMode(.hierarchical).foregroundStyle(Color.cbGold).padding(d * 0.12).frame(width: d, height: d)
            Text(n).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(wide ? .leading : .center)
            if wide { Spacer(minLength: 0); if icons != "Small Icons" { Text("Folder").font(.system(size: 11)).foregroundStyle(.secondary) } }
        }
        .padding(5).frame(maxWidth: .infinity).background(on ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
        .onTapGesture { picked = nil; pickedGroup = n }.simultaneousGesture(TapGesture(count: 2).onEnded { place = .group(n) })
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { place = .group(n) }
        .dropDestination(for: String.self) { l, _ in drop(l, n) }.contextMenu { groupMenu(n) }
    }
    private var shelf: some View {
        VStack(spacing: 0) {
            ScrollView {
                if shown.isEmpty, tiles.isEmpty { Text(group != nil && find.isEmpty ? "This folder is empty. Drag a database onto it, or open one while you are here." : place == .purchased ? "Nothing installed yet. Drop a DVD, disc image or installer here." : "No databases here").foregroundStyle(.secondary).padding(40) }
                let d: CGFloat = ["Small Icons": 28, "Medium Icons": 48, "Huge Icons": 128][icons] ?? 80, wide = ["Details", "Tile", "Small Icons"].contains(icons)
                LazyVGrid(columns: icons == "Details" ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: wide ? 210 : max(d + 26, 92)), alignment: .top)], alignment: .leading, spacing: wide ? 2 : 10) {
                    ForEach(tiles, id: \.self) { n in tile(n, icons == "Tile" ? 44 : icons == "Details" ? 20 : d, wide) }
                    ForEach(shown, id: \.self) { u in face(u, icons == "Tile" ? 44 : icons == "Details" ? 20 : d, wide) }
                }.padding(10)
            }
            HStack {
                Button("Open") { if let u = picked { enter(u) } else if let n = pickedGroup { place = .group(n) } }.disabled(picked == nil && pickedGroup == nil)
                Spacer()
                Picker("View", selection: $icons) { ForEach(["Details", "Tile", "Small Icons", "Medium Icons", "Big Icons", "Huge Icons"], id: \.self) { Text($0) } }.fixedSize()
            }.controlSize(.small).padding(.horizontal, 10).frame(height: 32).overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
        }
    }
    private func face(_ u: URL, _ d: CGFloat, _ wide: Bool) -> some View {
        let on = u == picked, l = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
        return l {
            FileIcon(url: u, size: d)
            Text(u.label).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(wide ? .leading : .center)
            if wide { Spacer(minLength: 0); if icons != "Small Icons" { Text(u.isFolder ? "Folder" : u.pathExtension.uppercased()).font(.system(size: 11)).foregroundStyle(.secondary) } }
        }
        .padding(5).frame(maxWidth: .infinity).background(on ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
        .onTapGesture { picked = u; pickedGroup = nil }.simultaneousGesture(TapGesture(count: 2).onEnded { enter(u) })
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { enter(u) }
        .draggable(u.path)
        .contextMenu {
            Button("Open") { enter(u) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            if path == nil || place == .purchased {
                let here = library.group(of: u)
                Menu("Move to Folder") {
                    ForEach(library.groupNames.filter { $0 != here }, id: \.self) { n in Button(n) { library.move(u, to: n) } }
                    Divider(); Button("New Folder…") { library.nameGroup(adding: u) }
                }
                if here != nil { Button("Take Out of Folder") { library.move(u, to: nil) } }
            }
            if removable(u) { Divider(); Button("Remove…") { remove(u) } }
        }
    }
    private func enter(_ u: URL) {
        if u.isFolder { place = .folder(u) } else if u.isDatabase { if path != nil, !library.isInstalled(u) { library.link(u) }; Go.list(u) } else if u.pathExtension.lowercased() != "ctg" { library.install([u]) } else { library.link(u); UserDefaults.standard.set(u.path, forKey: "book") }
    }
    @ViewBuilder private var list: some View {
        VStack(spacing: 0) {
            PaneHeader(title: model.map { "Games: \($0.title)" } ?? "Games") { Button("Open Games List") { if let u = picked { Go.list(u) } }.disabled(model == nil); Toggle("Quick Board", isOn: $quick) }
            if let m = model, !m.rows.isEmpty {
                let l = GameList(model: m, size: size, open: { Go.board(m.id, $0) }, select: { chosen = $0.first.map { (m.id, $0) }; show(m, $0.first) })
                if quick { Split(across: true, at: $page) { l } b: { QuickBoard(session: preview) } } else { l }
            } else { Text(model?.busy == true ? "Reading…" : "No games found").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func show(_ m: DatabaseModel, _ i: Int?) { if quick, let i, let g = try? m.db.game(i) { preview.load(g) } }
    private func remove(_ u: URL) {
        if library.isInstalled(u) {
            let a = NSAlert(); a.messageText = "Move “\(u.label)” to the Trash?"; a.informativeText = "Its games, texts and videos go with it. You can put them back from the Trash."
            a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        picked = nil; library.remove(u)
    }
    private func card(_ j: Library.Job) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(j.title).font(.headline); ProgressView(value: j.fraction)
                Text(j.detail.isEmpty ? "Reading…" : j.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(width: 340)
            Button("Cancel") { j.cancelled = true }
        }.padding(16).glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}
extension View {
    func pane() -> some View { background(Color.cbPaper).clipShape(.rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.cbLine).allowsHitTesting(false) } }
}
/// A folder whose subfolders are read when it is opened.
private struct Branch: View {
    let url: URL; var icon = "folder"; var title: String?
    @State private var open = false
    @State private var below: [URL] = []
    var body: some View {
        DisclosureGroup(isExpanded: $open) { ForEach(below, id: \.self) { Branch(url: $0) } } label: { Label(title ?? url.lastPathComponent, systemImage: icon).lineLimit(1) }.tag(Place.folder(url))
            .onChange(of: open) { if open { below = contents(url).filter(\.isFolder) } }
    }
}
struct QuickBoard: View {
    let session: Session
    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                BoardView(session: session).allowsHitTesting(false).padding(6).frame(width: g.size.width, height: min(g.size.width, g.size.height * 0.68)).background(Wood.table)
                NotationView(session: session) { _ in }
            }
        }
    }
}

// MARK: The list of one database

@MainActor @Observable final class ListState {
    let model: DatabaseModel, main: DatabaseModel
    var search = false
    var picked: [Int] = []
    init(_ m: DatabaseModel) {
        main = m; model = DatabaseModel(m.db)
        let some = (0..<min(m.db.count, 200)).contains { !m.db.header($0).isText }; model.query.only = some || m.db.count == 0 ? 2 : 1
    }
    /// The selected games, or the whole list. ponytail: read in one go, a million games take a while
    private var pgn: String { games.map(PGN.write).joined(separator: "\n") }
    private var games: [Game] { (picked.isEmpty ? model.rows : picked).filter { !model.db.header($0).isText }.compactMap { try? model.db.game($0) } }
    func merge() { if let g = Game.merged(games) { Go.board(g) } else { Library.shared.error = "These games start from different positions." } }
    func export() { savePanel(pgn, name: model.title + ".pgn") }
    func mail() { email(games, model.title) }
    func copy() { copyText(pgn) }
    func copy(to u: URL) { Library.shared.copy(games, to: u) }
}

struct ListWindow: View {
    let url: URL
    @State private var state: ListState?
    var body: some View {
        Group { if let state { ListBody(l: state) } else { Text("“\(url.lastPathComponent)” is no longer there.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } }
            .frame(minWidth: 760, minHeight: 440).modifier(Chrome()).onAppear { if state == nil { state = Library.shared.model(url).map(ListState.init) } }
    }
}
private struct ListBody: View {
    @Bindable var l: ListState
    @State private var ribbon = "Home"
    @State private var folded = false
    @State private var tab = ""
    @State private var text = ""
    @State private var white = true
    @State private var black = true
    @State private var strong = false
    @State private var at = 0.68
    @State private var preview = Session()
    @State private var start: String?
    @State private var jump: Int?
    @State private var draft: TextDraft?
    private var textAt: Int? { l.picked.first.flatMap { l.model.db.header($0).isText ? $0 : nil } }
    @AppStorage("listSize") private var size = 13.0
    @AppStorage("listBoard") private var quick = false
    private var tabs: [String] { ["Text", "Games", "Players", "Tournaments", "Annotator", "Sources", "Teams", "Openings", "Themes", "Endgames"] + (l.model.videos.isEmpty ? [] : ["Videos"]) }
    private var count: String {
        let n = l.model.games
        return tab == "Text" ? "\(n) Texts" : "\(n.formatted()) Games"
    }
    var body: some View {
        VStack(spacing: 0) {
            Ribbon(title: "\(l.model.title): \(count)", tabs: ["Home"], tab: $ribbon, folded: $folded) {
                Quick(Act("Database Window", "cylinder.split.1x2") { Go.database() }); Quick(Act("Export PGN", "square.and.arrow.up") { l.export() })
                Quick(Act("Quick Board", quick ? "checkerboard.rectangle" : "rectangle") { quick.toggle() })
            } file: {
                Button("Export PGN…") { l.export() }; Button("Send by E-mail…") { l.mail() }; Button("Copy as PGN") { l.copy() }; Divider(); Button("Database Window") { Go.database() }
            } content: {
                Group_("Properties") { Small(Act("Larger Font", "textformat.size.larger") { size = min(size + 1, 22) }, Act("Smaller Font", "textformat.size.smaller") { size = max(size - 1, 10) }) }
                Group_("Board") { Big(Act("Board", "checkerboard.rectangle", .cbRed) { if let i = l.picked.first { Go.board(l.model.id, i) } else { Go.new() } }); Switches { Toggle("Quick Board", isOn: $quick) } }
                Group_("Filter") {
                    VStack(alignment: .leading, spacing: 7) {
                        TextField("Search", text: $text, prompt: Text("Player, tournament, ECO, year")).textFieldStyle(.roundedBorder).frame(width: 210).onSubmit(filter)
                        HStack { Button("Search…") { l.search = true }; Button("Reset") { text = ""; white = true; black = true; strong = false; let o = l.model.query.only; var q = Query(); q.only = o; l.model.query = q; l.model.like = nil }.disabled(resetOff) }.controlSize(.small)
                    }.padding(.horizontal, 6).padding(.top, 7)
                    Switches { Toggle("White", isOn: $white); Toggle("Black", isOn: $black); Toggle("Strong Games Only", isOn: $strong) }
                }
                Group_("Tournaments") {
                    Small(Act("Cross Table", "tablecells", .cbGreen, on: event != nil) { start = event; tab = "Tournaments" }, Act("Next Tournament", "arrow.down.to.line", on: tab == "Games" && event != nil) { next() })
                }
                Group_("Make") {
                    BigMenu(title: "Add Text or Video", icon: "doc.badge.plus", tint: .cbGreen) { Button("Write a Text…") { draft = TextDraft() }; Button("Add Text or Web Pages…") { l.model.addPages() }; Button("Add Videos…") { l.model.addFilms() } }.disabled(!l.model.writable)
                    Big(Act("Record Video", "video.fill", .cbRed, on: l.model.writable) { Go.board(BoardRequest(db: l.model.id, index: l.picked.first, record: true)) })
                    Big(Act("Edit Text", "square.and.pencil", .cbGold, on: l.model.writable && textAt != nil) { if let i = textAt, let t = try? l.model.db.text(i) { draft = TextDraft(at: i, text: t) } })
                    BigMenu(title: "Create DVD", icon: "opticaldisc.fill", tint: .cbRed) { Button("Disc Image to Burn or Share…") { Library.shared.disc(l.model, image: true) }; Button("Folder…") { Library.shared.disc(l.model, image: false) } }
                }
                Group_("Reports") {
                    Big(Act("Player Report", "person.text.rectangle", .cbGreen, on: person != nil) { if let person { Go.report(.player(db: l.model.id, name: person)) } })
                    Small(Act("Merge Games", "arrow.triangle.merge", on: l.picked.count > 1) { l.merge() }, Act("Duplicates", "square.on.square.dashed") { Go.report(.duplicates(db: l.model.id)) }, Act("Correct Names", "character.cursor.ibeam") { Go.report(.names(db: l.model.id)) })
                }
                Group_("Output") { Small(Act("Export PGN", "square.and.arrow.up") { l.export() }, Act("E-mail", "envelope") { l.mail() }, Act("Copy", "doc.on.doc") { l.copy() })
                    BigMenu(title: "Copy to Database", icon: "arrow.right.doc.on.clipboard", tint: .cbGold) { ForEach(Library.shared.writable.filter { $0 != l.model.id }, id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { l.copy(to: u) } } }
                }
            }
            VStack(spacing: 0) {
                TabRow(tabs: tabs, tab: Binding { tab } set: { start = nil; tab = $0 })
                switch tab {
                case "Text", "Games", "":
                    let list = GameList(model: l.model, current: jump, size: size, open: { Go.board(l.model.id, $0, at: l.model.node($0)) }, select: { l.picked = $0; show($0.first) })
                    if quick, tab == "Games" { Split(across: true, at: $at) { list } b: { QuickBoard(session: preview) } } else { list }
                case "Videos":
                    List(l.model.videos, id: \.self) { v in Button { Go.board(BoardRequest(db: l.model.id, video: v)) } label: { Label(v.deletingPathExtension().lastPathComponent, systemImage: "play.rectangle.fill").font(.system(size: size)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain) }
                default: IndexPane(kind: tab, main: l.model, start: start, size: size).id(tab + (start ?? ""))
                }
            }.pane().padding(.horizontal, 8)
            StatusBar { Text("\(l.model.id.path) = \(count)"); if l.model.busy { ProgressView().controlSize(.mini) }; if let j = Library.shared.job { ProgressView(value: j.fraction ?? 0).frame(width: 90); Text(j.title) }; Spacer(); if !l.picked.isEmpty { Text("\(l.picked.count) selected") } }
        }
        .focusedSceneValue(\.list, l)
        .sheet(item: $draft) { DraftSheet(model: l.model, draft: $0) }
        .sheet(isPresented: $l.search) { SearchSheet(model: l.model, board: Go.front?.session.position ?? .start) }
        .onAppear { if tab.isEmpty { tab = l.model.query.only == 1 ? "Text" : "Games" } }
        .onChange(of: tab) { if tab == "Text" { l.model.query = { var q = Query(); q.only = 1; return q }() } else if l.model.query.only != 2 { l.model.query.only = 2 }; l.picked = [] }
        .onChange(of: [white, black, strong]) { filter() }
        .onChange(of: text) { if text.isEmpty { filter() } }
        .onChange(of: l.main.rows.count) { l.model.reload() }
    }
    private var person: String? { l.picked.first.map { l.model.db.header($0) }.flatMap { $0.isText ? nil : $0.white.isEmpty ? $0.black : $0.white } }
    private var resetOff: Bool { var q = Query(); q.only = l.model.query.only; return l.model.query == q && l.model.like == nil && text.isEmpty }
    private var event: String? { l.picked.first.map { l.model.db.header($0).event }.flatMap { $0.isEmpty ? nil : $0 } }
    private func filter() {
        var q = l.model.query
        (q.text, q.white, q.black, q.eitherColor) = white == black ? (text, "", "", true) : (("", white ? text : "", black ? text : "", false))
        q.eloMin = strong ? 2500 : 0; l.model.query = q
    }
    private func show(_ i: Int?) { if quick, let i, let g = try? l.model.db.game(i) { preview.load(g) } }
    private func next() {
        guard let i = l.picked.first, let e = event, let r = l.model.rows.firstIndex(of: i), let n = l.model.rows[r...].first(where: { l.model.db.header($0).event != e }) else { return }
        l.picked = [n]
        jump = n
    }
}

/// The games of every theme, endgame or opening, each at the move where it comes up. A name before a colon also stands for its whole group.
private func keyIndex(_ db: Database, _ rows: [Int], _ kind: String, _ stop: @escaping () -> Bool) -> [String: [(game: Int, node: Int)]] {
    let l: [(Int, [String: Int])] = parallel(rows.count, cancelled: stop) { k in
        guard !db.header(rows[k]).isText, let g = try? db.game(rows[k]) else { return nil }
        var names: [String: Int] = [:]
        func put(_ n: String, _ at: Int) { let group = String(n.prefix { $0 != ":" }); names[n] = min(names[n] ?? .max, at); names[group] = min(names[group] ?? .max, at) }
        switch kind {
        case "Themes": g.keys().themes.forEach { put($0.name, $1) }
        case "Endgames": g.keys().endgames.forEach { put($0.name, $0.node) }
        default: if let o = Openings.classify(g) { put(Openings.family(o.name), g.mainline[max(0, min(o.ply, g.mainline.count) - 1)]) }
        }
        return names.isEmpty ? nil : (rows[k], names)
    }
    var out: [String: [(game: Int, node: Int)]] = [:]
    for (i, n) in l { for (name, at) in n { out[name, default: []].append((i, at)) } }
    return out
}

/// Players, tournaments and the other indexes: names on the left, their games on the right.
private struct IndexPane: View {
    let kind: String, main: DatabaseModel, start: String?, size: Double
    @State private var rows: [Tally] = []
    @State private var places: [String: (String, Int, Int)] = [:]
    @State private var pick: String?
    @State private var find = ""
    @State private var sub: DatabaseModel
    @State private var order: [KeyPathComparator<Tally>]
    @State private var table: [Report.Row] = []
    @State private var events: [Tally] = []
    @State private var across = 0.5
    @State private var down = 0.5
    @State private var hits: [String: [(game: Int, node: Int)]] = [:]      // the games of each key, for the indexes made from the moves
    @State private var busy = false
    @AppStorage("openingNames") private var byName = false
    private var keyed: Bool { kind == "Themes" || kind == "Endgames" || kind == "Openings" && byName }
    init(kind: String, main: DatabaseModel, start: String?, size: Double) {
        self.kind = kind; self.main = main; self.start = start; self.size = size
        _sub = State(initialValue: DatabaseModel(main.db)); _order = State(initialValue: [KeyPathComparator(\Tally.id)])
    }
    private var shown: [Tally] { (find.isEmpty ? rows : rows.filter { ($0.id + " " + $0.detail).localizedCaseInsensitiveContains(find) }).sorted(using: order) }
    var body: some View {
        Split(across: true, at: $across) {
            VStack(spacing: 0) {
                names
                HStack { if kind == "Openings" { Picker("", selection: $byName) { Text("By Code").tag(false); Text("By Name").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize() }; if kind == "Players", let pick { Button("Report", systemImage: "person.text.rectangle") { Go.report(.player(db: main.id, name: pick)) } }; TextField("Search", text: $find, prompt: Text("Search")).textFieldStyle(.roundedBorder); Text("\(shown.count.formatted()) \(kind.lowercased())").foregroundStyle(.secondary) }.font(.system(size: 12)).padding(8)
            }
        } b: {
            if kind == "Players" || kind == "Tournaments" { Split(across: false, at: $down) { games } b: { below } } else { games }
        }
        .overlay { if busy { Waiting(text: "Going through the games…").background(Color.cbPaper) } }
        .task(id: "\(main.rows.count)\(byName)") {
            let hs = await main.headers(), k = kind
            if keyed {
                let l = main.rows; busy = true; defer { busy = false }
                guard let h = await main.once("keys" + k, { keyIndex($0, l, k, $1) }) else { return }
                hits = h
                rows = await Task.detached { h.map { key, l in Report.group(l.map { main.db.header($0.game) }) { _ in key }.first }.compactMap { $0 }.sorted { $0.id < $1.id } }.value
                if pick == nil || h[pick!] == nil { pick = start ?? shown.first?.id }
                return
            }
            (rows, places) = await Task.detached {
                var p: [String: (String, Int, Int)] = [:]
                if k == "Tournaments" { for h in hs { let o = p[h.event] ?? (h.site, h.date, 0); p[h.event] = (o.0.isEmpty ? h.site : o.0, o.1 == 0 ? h.date : min(o.1, h.date == 0 ? o.1 : h.date), o.2 + 1) } }
                let r = switch k {
                case "Players": Report.players(hs)
                case "Tournaments": Report.group(hs) { $0.event }.map { var t = $0; t.detail = p[t.id]?.0 ?? ""; return t }
                case "Annotator": Report.group(hs) { $0.annotator }
                case "Sources": Report.group(hs) { $0.source }
                case "Teams": Report.group(hs.flatMap { h in Set([h.whiteTeam, h.blackTeam]).map { t in var x = h; x.source = t; return x } }) { $0.source }
                default: Report.group(hs) { String($0.eco.prefix(3)) }.map { var t = $0; t.detail = openingName(t.id); return t }
                }
                return (r.filter { !$0.id.isEmpty }, p)
            }.value
            if pick == nil || kind == "Openings" { pick = start ?? shown.first?.id }
        }
        .onChange(of: pick) { detail() }
    }
    private func half(_ s: String, _ n: Int) -> String { let p = s.split(separator: ",", maxSplits: 1); return p.count > n ? p[n].trimmingCharacters(in: .whitespaces) : "" }
    @ViewBuilder private var names: some View {
        switch kind {
        case "Players":
            Table(shown, selection: $pick, sortOrder: $order) {
                TableColumn("Last name", value: \.id) { Text(half($0.id, 0)).bold() }; TableColumn("First Name") { Text(half($0.id, 1)) }
                TableColumn("Total", value: \.games) { Text("\($0.games)").monospacedDigit() }.width(50); TableColumn("Score", value: \.score) { Text(String(format: "%.0f %%", $0.score)).monospacedDigit() }.width(54)
            }.font(.system(size: size))
        case "Tournaments":
            Table(shown, selection: $pick, sortOrder: $order) {
                TableColumn("Title", value: \.id) { Text($0.id).bold() }.width(min: 150, ideal: 220); TableColumn("Place", value: \.detail) { Text($0.detail) }
                TableColumn("Date") { Text(rowDate($0.id)).monospacedDigit() }.width(80); TableColumn("Count", value: \.games) { Text("\($0.games)").monospacedDigit() }.width(50)
            }.font(.system(size: size))
        default:
            Table(shown, selection: $pick, sortOrder: $order) {
                TableColumn(kind == "Openings" && !byName ? "ECO" : "Name", value: \.id) { t in let sub = keyed && find.isEmpty && order.first?.keyPath == \Tally.id && t.id.contains(":"); Text(sub ? t.id.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? t.id : t.id).help(t.id).fontWeight(sub ? .regular : .bold).padding(.leading, sub ? 14 : 0) }.width(min: kind == "Openings" && !byName ? 44 : 200); TableColumn(kind == "Openings" && !byName ? "Opening" : "", value: \.detail) { Text($0.detail) }
                TableColumn("Total", value: \.games) { Text("\($0.games)").monospacedDigit() }.width(50); TableColumn("Result") { ResultBar(win: $0.white, draw: $0.draws, loss: $0.black) }.width(min: 60)
            }.font(.system(size: size))
        }
    }
    private func rowDate(_ e: String) -> String { var h = Header(); h.date = places[e]?.1 ?? 0; return cell(h, "Date") }
    private var games: some View {
        VStack(spacing: 0) { PaneHeader(title: "Games: \(pick == nil ? 0 : sub.games)") { Button("Export PGN…") { savePanel(sub.rows.compactMap { try? sub.db.game($0) }.map(PGN.write).joined(separator: "\n"), name: "\(pick ?? "Games").pgn") } }
            if pick != nil { GameList(model: sub, size: size, open: { Go.board(sub.id, $0, at: sub.node($0)) }) } else { Spacer() } }
    }
    @ViewBuilder private var below: some View {
        VStack(spacing: 0) {
            PaneHeader(title: kind == "Players" ? "Tournaments" : "Cross Table") { EmptyView() }
            if kind == "Players" { Table(events) { TableColumn("Title") { Text($0.id).bold() }; TableColumn("Count") { Text("\($0.games)").monospacedDigit() }.width(50) }.font(.system(size: size)) }
            else { Crosstable(table: table).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func detail() {
        guard let pick else { return }
        if keyed { sub.subset = hits[pick] ?? []; return }
        var q = Query(); q.only = 2
        switch kind { case "Players": q.white = pick; case "Tournaments": q.event = pick; case "Annotator": q.annotator = pick; case "Sources": q.source = pick; case "Teams": q.team = pick; default: q.ecoFrom = pick; q.ecoTo = pick }
        sub.query = q
        Task {
            let hs = await main.headers()
            if kind == "Tournaments" { table = Report.crosstable(hs.filter { $0.event == pick }) }
            if kind == "Players" { events = Report.group(hs.filter { $0.white == pick || $0.black == pick }) { $0.event }.sorted { $0.id < $1.id } }
        }
    }
}
