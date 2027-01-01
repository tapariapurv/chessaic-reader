import CBCore
import SwiftUI

struct SearchSheet: View {
    let model: DatabaseModel
    let board: Position
    @State var q: Query
    @State private var place: Int            // the board: 0 ignored, 1 exact, 2 similar
    @State private var material: String
    @State private var route: String
    @Environment(\.dismiss) private var dismiss
    init(model: DatabaseModel, board: Position) { self.model = model; self.board = board; _q = State(initialValue: model.query); _place = State(initialValue: model.query.position != nil ? 1 : model.like != nil ? 2 : 0); _material = State(initialValue: model.query.material?.text ?? ""); _route = State(initialValue: model.query.manoeuvre?.text ?? "") }
    private var badMaterial: Bool { !material.isEmpty && Material(material) == nil }
    private var badRoute: Bool { !route.isEmpty && Manoeuvre(route) == nil }
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Players") {
                    TextField("White", text: $q.white); TextField("Black", text: $q.black)
                    Toggle("Ignore colours", isOn: $q.eitherColor)
                    TextField("Elo at least", value: $q.eloMin, format: .number.grouping(.never))
                }
                Section("Game") {
                    TextField("Event or place", text: $q.event); TextField("Annotator", text: $q.annotator)
                    LabeledContent("Year") { HStack { TextField("From", value: $q.yearFrom, format: .number.grouping(.never)); Text("to"); TextField("To", value: $q.yearTo, format: .number.grouping(.never)) }.labelsHidden() }
                    LabeledContent("ECO") { HStack { TextField("From", text: $q.ecoFrom, prompt: Text("A00")); Text("to"); TextField("To", text: $q.ecoTo, prompt: Text("E99")) }.labelsHidden() }
                    Picker("Result", selection: $q.result) { Text("Any").tag(""); Text("1-0").tag("1-0"); Text("½-½").tag("1/2-1/2"); Text("0-1").tag("0-1") }
                    TextField("Moves at most", value: $q.movesMax, format: .number.grouping(.never))
                    Picker("Medal", selection: $q.medals) { Text("Any").tag(0); ForEach(medalNames.indices, id: \.self) { Text(medalNames[$0]).tag(1 << $0) } }
                }
                Section("Contents") {
                    TextField("Comment contains", text: $q.comment)
                    Picker("Position on the board", selection: $place) { Text("Ignore").tag(0); Text("Exactly this").tag(1); Text("Similar to it").tag(2) }
                }
                Section {
                    TextField("Material", text: $material, prompt: Text("R v B+P"))
                    if badMaterial { Text("Write the pieces of each side, such as Q v R+R or R+P* v R+P*.").foregroundStyle(Color.cbRed).font(.caption) }
                    TextField("Manoeuvre", text: $route, prompt: Text("Nb1-d2-f1-g3"))
                    if badRoute { Text("Write the piece and its squares, such as Nf3-d2-c4. A ? stands for any square.").foregroundStyle(Color.cbRed).font(.caption) }
                    LabeledContent("Themes") {
                        Menu(q.themes.isEmpty ? "Any" : q.themes.map(\.name).sorted().joined(separator: ", ")) {
                            ForEach(Theme.allCases, id: \.self) { t in Toggle(t.name, isOn: Binding { q.themes.contains(t) } set: { if $0 { q.themes.insert(t) } else { q.themes.remove(t) } }) }
                        }.fixedSize()
                    }
                    Picker("Endgame", selection: $q.endgame) { Text("Any").tag(""); ForEach(["Pawn", "Rook", "Queen", "Bishop", "Knight", "Bishop and knight", "Rook and minor piece", "Rook against minor piece", "Queen and rook", "Queen and minor piece"], id: \.self) { Text($0).tag($0 + " endings") } }
                } header: { Text("Patterns") } footer: { Text("K Q R B N P are the pieces, and P* means any number of pawns. Games open at the move that was found.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
            HStack {
                Button("Reset") { q = Query(); place = 0; material = ""; route = "" }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Search") { q.position = place == 1 ? board : nil; q.material = Material(material); q.manoeuvre = Manoeuvre(route); model.query = q; model.like = place == 2 ? board : nil; dismiss() }.keyboardShortcut(.defaultAction).disabled(badMaterial || badRoute)
            }.padding(20)
        }.frame(width: 480, height: 680)
    }
}

struct HeaderSheet: View {
    @State var h: Header
    var save: (Header) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = ""
    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("White", text: $h.white); TextField("White Elo", value: $h.whiteElo, format: .number.grouping(.never))
                TextField("Black", text: $h.black); TextField("Black Elo", value: $h.blackElo, format: .number.grouping(.never))
                TextField("Event", text: $h.event); TextField("Place", text: $h.site)
                TextField("Date", text: $date, prompt: Text("2026.12.31")); TextField("Round", value: $h.round, format: .number)
                TextField("ECO", text: $h.eco); TextField("Annotator", text: $h.annotator)
                Picker("Result", selection: $h.result) { ForEach(["*", "1-0", "1/2-1/2", "0-1"], id: \.self) { Text($0 == "*" ? "Open" : $0) } }
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Done") { h.date = Header.pack(date: date); save(h); dismiss() }.keyboardShortcut(.defaultAction) }.padding(20)
        }.frame(width: 420, height: 520).onAppear { date = h.dateText }
    }
}

struct SetupBoard: NSViewRepresentable {
    @Binding var position: Position
    var piece: Int
    func makeNSView(context: Context) -> BoardNSView { BoardNSView() }
    func updateNSView(_ v: BoardNSView, context: Context) {
        v.position = position
        v.onSquare = { s, right in
            let p = right && piece > 0 ? UInt8(piece > 8 ? piece - 8 : piece + 8) : UInt8(piece)   // right click: other colour
            position.board[s] = position.board[s] == p ? 0 : p
        }
        v.update()
    }
}
struct SetupSheet: View {
    @State var p: Position
    var done: (Position) -> Void
    @State private var piece = 1
    @State private var fen = ""
    @State private var problem = ""
    @Environment(\.dismiss) private var dismiss
    private func right(_ b: Int) -> Binding<Bool> { Binding { p.castling & b != 0 } set: { p.castling = $0 ? p.castling | b : p.castling & ~b } }
    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 20) {
                SetupBoard(position: $p, piece: piece).frame(width: 400, height: 400)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach([0, 8], id: \.self) { c in
                        HStack(spacing: 4) {
                            ForEach([1, 2, 5, 4, 3, 6], id: \.self) { k in
                                Button { piece = k + c } label: { Image(nsImage: Pieces.image(k + c, 30)) }.buttonStyle(.plain).padding(2)
                                    .background(piece == k + c ? Color.accentColor.opacity(0.3) : .clear, in: .rect(cornerRadius: 6)).accessibilityLabel("\(c == 0 ? "White" : "Black") \(["", "king", "queen", "knight", "bishop", "rook", "pawn"][k])")
                            }
                        }
                    }
                    Text("Click a square to place or remove a piece. Right-click places the other colour.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack { Button("Clear") { p.board = .init(repeating: 0); p.castling = 0 }; Button("Start Position") { p = .start } }
                    Picker("To move", selection: $p.black) { Text("White").tag(false); Text("Black").tag(true) }.pickerStyle(.segmented)
                    Grid(alignment: .leading) {
                        GridRow { Text("White"); Toggle("O-O", isOn: right(2)); Toggle("O-O-O", isOn: right(1)) }
                        GridRow { Text("Black"); Toggle("O-O", isOn: right(8)); Toggle("O-O-O", isOn: right(4)) }
                    }
                    Stepper("Move number: \(p.fullmove)", value: $p.fullmove, in: 1...500)
                }.frame(width: 240)
            }
            HStack { TextField("FEN", text: $fen).onSubmit(useFEN); Button("Use FEN", action: useFEN) }
            HStack { Text(problem).foregroundStyle(.red); Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Done", action: finish).keyboardShortcut(.defaultAction) }
        }.padding(20).onAppear { fen = p.fen }.onChange(of: p) { fen = p.fen; problem = "" }
    }
    private func useFEN() { if let q = Position(fen: fen) { p = q } else { problem = "This is not a valid FEN." } }
    private func finish() {
        // Castling needs king and rook at home.
        let need: [(Int, Int, Int, UInt8)] = [(1, 32, 0, 1), (2, 32, 56, 1), (4, 39, 7, 9), (8, 39, 63, 9)]
        for (bit, k, r, king) in need where p.board[k] != king || p.board[r] != king + 4 { p.castling &= ~bit }
        let kings = (0..<64).reduce(into: [0, 0]) { if p.board[$1] == 1 { $0[0] += 1 }; if p.board[$1] == 9 { $0[1] += 1 } }
        guard kings == [1, 1] else { problem = "Each side needs exactly one king."; return }
        guard !p.attacked(p.kingSquare(!p.black)!, by: p.black) else { problem = "The side that is not to move is in check."; return }
        done(p); dismiss()
    }
}

struct SettingsView: View {
    @AppStorage("board") private var board = "Wood"
    @AppStorage("pieces") private var pieces = "Classic"
    @AppStorage("coordinates") private var coordinates = true
    @AppStorage("figurines") private var figurines = true
    @AppStorage("textSize") private var size = 14.0
    @AppStorage("language") private var language = 0
    @AppStorage("sounds") private var sounds = false
    @AppStorage("autoUpdate") private var autoUpdate = true
    @AppStorage("engine") private var engine = ""
    @AppStorage("threads") private var threads = 0
    @AppStorage("appearance") private var appearance = ""
    @AppStorage("settingsTab") private var tab = "board"
    var body: some View {
        TabView(selection: $tab) {
            Tab("Board", systemImage: "checkerboard.rectangle", value: "board") {
                Form {
                    Picker("Colours", selection: $board) { ForEach(boardThemes, id: \.name) { Text($0.name).tag($0.name) } }
                    Picker("Pieces", selection: $pieces) { ForEach(PieceArt.styles, id: \.name) { Text($0.name).tag($0.name) } }
                    LabeledContent("Preview") { HStack(spacing: 0) { ForEach([1, 10, 3, 12, 5, 14], id: \.self) { p in Image(nsImage: Pieces.image(p, 36)).background(Color(nsColor: p % 2 == 0 ? theme().dark : theme().light)) } }.clipShape(.rect(cornerRadius: 8)).id(board + pieces) }
                    Toggle("Show coordinates", isOn: $coordinates); Toggle("Play a sound with each move", isOn: $sounds); Toggle("Check for updates once a day", isOn: $autoUpdate)
                    Picker("Appearance", selection: $appearance) { Text("System").tag(""); Text("Light").tag("light"); Text("Dark").tag("dark") }
                }.formStyle(.grouped)
            }
            Tab("Notation", systemImage: "text.alignleft", value: "notation") {
                Form {
                    Toggle("Figurine notation", isOn: $figurines)
                    Picker("Comment language", selection: $language) { ForEach(languageNames, id: \.0) { Text($0.1).tag($0.0) } }
                    Slider(value: $size, in: 11...22, step: 1) { Text("Text size") }
                }.formStyle(.grouped)
            }
            Tab("Engine", systemImage: "cpu", value: "engine") {
                Form {
                    ForEach(EngineItem.all) { EngineRow(item: $0) }
                    LabeledContent("Default engine") { HStack { Text(Engine.path.map { EngineStore.shared.name($0) } ?? "None").foregroundStyle(.secondary); Button("Choose…", action: choose) } }
                    Stepper(threads == 0 ? "Threads: automatic" : "Threads: \(threads)", value: $threads, in: 0...ProcessInfo.processInfo.processorCount)
                    Text("Any other Mac engine that speaks UCI works too. Windows engines do not.").font(.callout).foregroundStyle(.secondary)
                    Section("Endgame Tables") { TableRows() }
                }.formStyle(.grouped)
            }
            Tab("AI", systemImage: "sparkles", value: "ai") { AISettings() }
        }.frame(width: 560).fixedSize(horizontal: false, vertical: true)
    }
    private func choose() {
        let p = NSOpenPanel(); p.message = "Choose a chess engine"; p.treatsFilePackagesAsDirectories = true
        guard p.runModal() == .OK, let u = p.url else { return }
        if FileManager.default.isExecutableFile(atPath: u.path) { engine = u.path } else { Library.shared.error = "“\(u.lastPathComponent)” is not a program that runs on this Mac." }
    }
}
