import CBCore
import FoundationModels
import SwiftUI

@Generable struct SidePlans {
    @Guide(description: "What White should aim for, two or three sentences") let white: String
    @Guide(description: "What Black should aim for, two or three sentences") let black: String
}
/// What each side should aim for: read off the position, checked by the engine, and put into words on this Mac.
struct PlansPanel: View {
    let session: Session
    @AppStorage("reference") private var reference = ""
    @State private var shown: Position?
    @State private var ideas: Ideas?
    @State private var best: Engine.Line?
    @State private var text = ""
    @State private var writing = false
    @State private var masters: OpeningReport?
    @State private var engine: Engine?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let p = shown, let i = ideas {
                    TableCard(position: p) { session.playMoves([$0]) }
                    if writing || !text.isEmpty {
                        Card(title: "In words", note: "Written on this Mac from the points below") { if text.isEmpty { ProgressView().controlSize(.small) } else { Text(.init(text)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) } }
                    }
                    HStack(alignment: .top, spacing: 12) { side("White", i.white, masters?.white); side("Black", i.black, masters?.black) }.fixedSize(horizontal: false, vertical: true)
                    Card(title: "The position") {
                        Text(i.general.joined(separator: " ")).fixedSize(horizontal: false, vertical: true)
                        if let b = best, !b.pv.isEmpty {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Engine: \(b.score)  \(line(Array(b.pv.prefix(8)), from: p))").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                Spacer(); Button("Add to Notation") { session.playMoves(Array(b.pv.prefix(8))) }.disabled(session.position != p)
                            }
                        }
                    }
                }
            }.padding(14)
        }
        .task(id: session.position) { await load(session.position) }
        .onDisappear { engine?.stop(); engine = nil }
    }
    private func side(_ n: String, _ l: [String], _ m: [OpeningReport.Plan]?) -> some View {
        Card(title: n) {
            if l.isEmpty { Text("Nothing stands out; improve the pieces.").foregroundStyle(.secondary) }
            ForEach(l, id: \.self) { t in HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: "arrow.right").foregroundStyle(Color.accentColor).font(.caption).accessibilityHidden(true); Text(t).fixedSize(horizontal: false, vertical: true) } }
            if let m, !m.isEmpty {
                Divider()
                Text("Often played in your reference database").font(.caption).foregroundStyle(.secondary)
                ForEach(m.prefix(3)) { x in HStack { Text(x.text); Spacer(); Text("\(x.games) games").foregroundStyle(.secondary).monospacedDigit() } }
            }
        }
    }
    private func load(_ p: Position) async {
        try? await Task.sleep(for: .milliseconds(200))
        if Task.isCancelled { return }
        let i = Ideas(p); shown = p; ideas = i; best = nil; text = ""; writing = false; masters = nil
        if p.legalMoves().isEmpty { return }
        if Engine.path != nil {
            if engine == nil { engine = Engine() }
            let l = await engine?.think(p, ms: 1000).line
            if Task.isCancelled { return }
            best = l
        }
        if p.fullmove <= 20, !reference.isEmpty, let m = Library.shared.model(URL(fileURLWithPath: reference)) {
            let db = m.db, known = await m.positions(), r = await work { openingReport(db, p, in: known, cancelled: $0) }
            if Task.isCancelled { return }
            if let r = r ?? nil, r.games.count >= 5 { masters = r }
        }
        await write(p, i)
    }
    /// Apple's model on this Mac only words the points; an answer with a square nobody gave it is thrown away.
    private func write(_ p: Position, _ i: Ideas) async {
        guard SystemLanguageModel.default.availability == .available else { return }
        writing = true; defer { writing = false }
        var facts = "Side to move: \(p.black ? "Black" : "White").\n\(i.general.joined(separator: " "))\nWhite's aims:\n" + i.white.map { "- \($0)" }.joined(separator: "\n") + "\nBlack's aims:\n" + i.black.map { "- \($0)" }.joined(separator: "\n")
        if let b = best { facts += "\nEngine verdict: " + (abs(b.cp) < 40 && b.mate == nil ? "about equal." : "\(b.white > 0.5 ? "White" : "Black") is \(b.mate != nil || abs(b.cp) > 250 ? "winning" : abs(b.cp) > 90 ? "clearly better" : "slightly better").") }
        let s = LanguageModelSession(instructions: "You are a chess trainer. Turn the points you are given into two or three plain, friendly sentences for each side. Write about White and Black by name, never as \"we\" or \"you\". Say what matters most. Add no reason, threat or verdict of your own. Use only the points given for that side: name no other squares, moves, openings or players.")
        guard let a = try? await s.respond(to: facts, generating: SidePlans.self, options: GenerationOptions(temperature: 0.3)).content, !Task.isCancelled else { return }
        let r = "**White.** \(a.white)\n\n**Black.** \(a.black)", square = #/[a-h][1-8]/#
        if Set(r.matches(of: square).map { String($0.output) }).isSubset(of: Set(facts.matches(of: square).map { String($0.output) })) { text = r }
    }
}
