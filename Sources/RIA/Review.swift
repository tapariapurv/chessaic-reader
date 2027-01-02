import CBCore
import SwiftUI

extension Review.Class {
    var hue: NSColor { NSColor(hex: [0x0f9d94, 0x3f78b5, 0x4b8f2f, 0x5f9a45, 0x6f8f62, 0xb98400, 0xd9731a, 0xd6504a, 0xb71c1c, 0xa07850][rawValue]) }
    /// As text, lifted on dark backgrounds so it stays readable.
    var ink: NSColor { let h = hue; return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? h.blended(withFraction: 0.4, of: .white) ?? h : h } }
    /// The picture for the classes an annotator has no sign for.
    var icon: String? { switch self { case .book: "book.fill"; case .best: "checkmark.seal.fill"; case .excellent: "checkmark"; case .good: "circle.fill"; case .miss: "eye.slash.fill"; default: nil } }
}
extension Session {
    /// The review, as long as it is about the moves now on the board.
    var reviewed: Review? { review.flatMap { $0.fits(game) ? $0 : nil } }
    /// The current move's place in the review.
    var reviewIndex: Int? { game.mainline.firstIndex(of: node) }
    /// Steps to the next move that fits, starting over at the end.
    func seek(_ step: Int, _ fits: (Review.Entry) -> Bool) {
        guard let r = reviewed else { return }
        let n = r.entries.count; guard n > 0 else { return }
        let from = reviewIndex ?? (step > 0 ? -1 : n)
        if let i = (1...n).lazy.map({ ((from + $0 * step) % n + n) % n }).first(where: { fits(r.entries[$0]) }) { go(game.mainline[i]) }
    }
}

/// The annotator's sign for a class on a small tinted tile.
struct Badge: View {
    let kind: Review.Class; var size: CGFloat = 20
    var body: some View {
        Group { if let i = kind.icon { Image(systemName: i).font(.system(size: size * (kind == .good ? 0.26 : 0.48), weight: .bold)) } else { Text(kind.mark).font(.system(size: size * 0.6, weight: .heavy, design: .rounded)) } }
            .foregroundStyle(Color(nsColor: kind.ink)).frame(width: size, height: size).background(Color(nsColor: kind.hue).opacity(0.16), in: .rect(cornerRadius: size * 0.3)).accessibilityHidden(true)
    }
}

/// How many moves of a line masters have played before, from the built-in book.
func bookLength(_ start: Position, _ moves: [Move]) -> Int { Bundle.main.url(forResource: "book", withExtension: "bin").flatMap { try? OpeningBook($0) }?.length(moves, from: start) ?? 0 }

/// A wide, rounded button.
struct WideStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).lineLimit(1).foregroundStyle(main ? Color.white : .primary).frame(maxWidth: .infinity, minHeight: 32)
            .background(main ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.07)), in: .rect(cornerRadius: 9))
            .scaleEffect(c.isPressed ? 0.97 : 1).opacity(on ? 1 : 0.4).contentShape(.rect).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}

/// The game looked back on: first the summary, then move by move.
struct ReviewPanel: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var still
    @AppStorage("figurines") private var figurines = true
    private static let order: [Review.Class] = [.brilliant, .great, .book, .best, .excellent, .good, .inaccuracy, .mistake, .miss, .blunder]

    var body: some View {
        if let p = session.analysis {
            VStack(spacing: 12) {
                Text("Looking at every move").font(.headline)
                ProgressView(value: p).frame(maxWidth: 220)
                Button("Stop") { session.stopAnalysis() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let r = session.reviewed {
            ZStack {
                if session.walking { walk(r).transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }
                else { summary(r).transition(still ? .opacity : .move(edge: .leading).combined(with: .opacity)) }
            }.clipped()
        } else { invitation }
    }
    private var invitation: some View {
        let n = session.game.mainline.count, t = max(1, Int((Double(n + 1) * 0.43).rounded()))
        return ContentUnavailableView {
            Label("Game Review", systemImage: "checkmark.seal")
        } description: {
            Text(n == 0 ? "Open or play a game first." : "See how accurate both players were, which moves decided the game, and what was better.\nTakes about \(t) \(t == 1 ? "second" : "seconds")\(AI.shared.reviews && AI.shared.ready && !AI.shared.atHome ? ". Comments come from \(AI.shared.title)." : ", all on your own computers.")")
        } actions: {
            Button("Review This Game") { session.reviewGame() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(n == 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func show(moves: Bool) { withAnimation(.smooth(duration: 0.25)) { session.walking = moves } }

    // MARK: Summary
    private func summary(_ r: Review) -> some View {
        let h = session.game.header
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    Text(Coach.sum(r, session.game)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if session.remarker != nil { Label("\(AI.shared.title) is writing comments on the moves.", systemImage: "sparkles").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    if let t = session.remarkProblem { Text("\(AI.shared.title) could not write all comments: \(t)").font(.system(size: 12)).foregroundStyle(Color.cbRed).frame(maxWidth: .infinity, alignment: .leading) }
                    if session.remarker == nil, AI.shared.reviews, AI.shared.ready, session.remarks.isEmpty || session.remarkProblem != nil { Button("Have \(AI.shared.title) Write the Comments", systemImage: "sparkles") { session.remark(r, session.judged) }.buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .leading) }
                    if session.game.profile.count > 1 { EvalGraph(session: session, review: r, height: 80).padding(.horizontal, -8) }
                    row("") { player(h.white, false) } _: { player(h.black, true) }
                    Divider()
                    row("Accuracy") { figure(r.white.map { String(format: "%.1f", $0) }) } _: { figure(r.black.map { String(format: "%.1f", $0) }) }.help("How close each side came to the engine’s play, out of 100")
                    row("Game Rating") { figure(r.rating(black: false).map(String.init)) } _: { figure(r.rating(black: true).map(String.init)) }.help("The rating each side played at in this game, estimated from accuracy")
                    Divider()
                    VStack(spacing: 2) { ForEach(Self.order, id: \.self) { k in row(k.label, k) { count(r, k, false) } _: { count(r, k, true) } } }
                    Divider()
                    ForEach(Review.Phase.allCases, id: \.self) { p in row(p.rawValue.capitalized) { grade(r.accuracy(p, black: false)) } _: { grade(r.accuracy(p, black: true)) } }.help("Accuracy in this part of the game")
                }.padding(16).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Menu { Button("1 second a move") { session.reviewGame(ms: 1000) }; Button("5 seconds a move") { session.reviewGame(ms: 5000) } } label: { Label("Look Deeper", systemImage: "scope") }.menuStyle(.button).buttonStyle(.borderless).fixedSize().help("Review again with more time for each move")
                Button("Share", systemImage: "square.and.arrow.up") { Share.summary(session) }.buttonStyle(.borderless).fixedSize().help("Save this summary as an image")
                Button("Go Through the Moves") { session.go(session.game.mainline[0]); show(moves: true) }.buttonStyle(WideStyle(main: true))
            }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 552).frame(maxWidth: .infinity).background(Color.cbRibbon).overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
        }
    }
    private func row(_ t: String, _ k: Review.Class? = nil, @ViewBuilder _ a: () -> some View, @ViewBuilder _ b: () -> some View) -> some View {
        HStack(spacing: 8) { if let k { Badge(kind: k, size: 22) }; Text(t).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading); a().frame(width: 96); b().frame(width: 96) }
    }
    private func player(_ name: String, _ black: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(black ? Color(white: 0.12) : .white).overlay { Circle().strokeBorder(Color.secondary.opacity(0.6)) }.frame(width: 10, height: 10).accessibilityHidden(true)
            Text(name.isEmpty ? (black ? "Black" : "White") : name).font(.system(size: 12, weight: .semibold)).lineLimit(1).help(name)
        }
    }
    private func figure(_ t: String?) -> some View { Text(t ?? "–").font(.system(size: 16, weight: .semibold).monospacedDigit()) }
    private func count(_ r: Review, _ k: Review.Class, _ black: Bool) -> some View {
        let n = r.count(k, black: black)
        return Button { session.seek(1) { $0.kind == k && $0.black == black }; show(moves: true) } label: { Text("\(n)").font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(n == 0 ? Color.secondary.opacity(0.6) : ink(k)).frame(maxWidth: .infinity, minHeight: 26).contentShape(.rect) }
            .buttonStyle(.plain).disabled(n == 0).help(n == 0 ? "" : "Go to the next one").accessibilityLabel("\(black ? "Black" : "White"), \(k.label): \(n)")
    }
    private func grade(_ a: Double?) -> some View { Text(a.map { "\(Int($0.rounded()))" } ?? "–").font(.system(size: 14).monospacedDigit()).foregroundStyle(a == nil ? .secondary : .primary) }
    private func ink(_ k: Review.Class) -> Color { Color(nsColor: k.ink) }
    private var score: String? {
        for case .eval(let v, let k, _) in session.game.nodes[session.node].notes { return k == 1 ? (v == 0 ? "#" : "\(v < 0 ? "-" : "")M\(abs(v))") : String(format: "%+.2f", Double(v) / 100) }
        return nil
    }

    // MARK: Move by move
    private func walk(_ r: Review) -> some View {
        let i = session.reviewIndex, last = i == r.entries.count - 1
        return VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Button("Summary", systemImage: "chevron.left") { show(moves: false) }.buttonStyle(.borderless); Spacer()
                    Button("Previous Key Move", systemImage: "backward.fill") { session.seek(-1) { $0.kind.key } }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Previous key move")
                    Text("Key Moves").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Next Key Move", systemImage: "forward.fill") { session.seek(1) { $0.kind.key } }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Next key move")
                    Button("Share This Moment", systemImage: "square.and.arrow.up") { Share.moment(session) }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(i == nil).help("Save this moment as a GIF")
                }
                Group {
                    if let f = session.finding {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(f.over ? (f.good == true ? "You found it" : "The best move") : "Find a better move").font(.system(size: 17, weight: .bold)).foregroundStyle(f.good == true ? Color.cbGreen : f.good == false ? .cbRed : .primary)
                            Text(f.said).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if let i {
                        let e = r.entries[i], p = session.game.position(at: session.game.nodes[session.node].parent)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(p.fullmove)\(p.black ? "…" : ".")\(p.san(e.move, figurines: figurines))\(e.kind.mark)").font(.system(size: 22, weight: .bold)).foregroundStyle(e.kind.key ? ink(e.kind) : .primary)
                                Spacer(minLength: 0)
                                if let score { Text(score).fixedSize().font(.system(size: 13, weight: .semibold).monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 4).background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 7)).help("The engine’s evaluation, from White’s side") }
                            }
                            HStack(spacing: 7) { Badge(kind: e.kind); Text(e.kind.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink(e.kind)) }
                            Text(words(r, i, p.san(e.move))).font(.system(size: 14)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            if AI.shared.reviews, AI.shared.ready, e.kind != .book { Text(session.remarks[i] != nil ? "Written by \(AI.shared.title)" : session.remarker != nil ? "\(AI.shared.title) is still writing. This is the engine’s note." : "The engine’s note").font(.system(size: 11)).foregroundStyle(.secondary) }
                        }
                    } else { Text(session.node == 0 ? "Step through the game with Next or the arrow keys." : "This is a line of your own. Next goes back to the game.").font(.system(size: 14)) }
                }.frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                if let f = session.finding {
                    HStack(spacing: 10) {
                        if !f.over { Button("Show the Best Move") { session.showBest() }.buttonStyle(WideStyle()).disabled(f.busy) }
                        Button("Back to the Game") { session.backToGame() }.buttonStyle(WideStyle(main: f.over))
                    }
                } else if hidden(r, i), let i {
                    HStack(spacing: 10) { Button("Find a Better Move") { session.findBetter(i) }.buttonStyle(WideStyle(main: true)); Button("Show the Best Move") { session.findBetter(i, show: true) }.buttonStyle(WideStyle()) }
                }
                Button { next(last) } label: { Label(last ? "Finish" : "Next", systemImage: last ? "checkmark" : "arrow.right") }.buttonStyle(WideStyle(main: session.finding == nil && !hidden(r, i))).disabled(session.finding != nil)
            }.padding(16).frame(maxWidth: 552).fixedSize(horizontal: false, vertical: true)
            MoveList(session: session, review: r, figurines: figurines, ink: ink)
            VStack(spacing: 6) {
                if session.game.profile.count > 1 { EvalGraph(session: session, review: r, height: 60) }
                HStack(spacing: 8) {
                    key("Game Start", "backward.end.fill", session.node > 0) { session.toStart() }; key("Back", "chevron.left", session.node > 0) { session.back() }
                    key(session.autoplay ? "Stop Replay" : "Replay", session.autoplay ? "pause.fill" : "play.fill", !last || session.autoplay) { session.autoplay.toggle() }
                    key("Forward", "chevron.right", !last) { session.forward() }; key("Game End", "forward.end.fill", !last) { session.toEnd() }
                }.padding(.horizontal, 8).padding(.bottom, 8)
            }.frame(maxWidth: 552).frame(maxWidth: .infinity).background(Color.cbRibbon).overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
        }.frame(maxWidth: .infinity)
    }
    /// The better move stays a secret until the reader has had a chance to find it.
    private func hidden(_ r: Review, _ i: Int?) -> Bool { i.map { r.entries[$0].kind.slip && !session.found.contains($0) && session.judged.indices.contains($0) && !session.judged[$0].best.isEmpty } ?? false }
    private func words(_ r: Review, _ i: Int, _ san: String) -> String { 
        let t = Coach.say(r.entries[i], i, san)
        guard hidden(r, i) else { return session.remarks[i] ?? t }
        let p = session.game.position(at: session.game.nodes[session.node].parent)
        return session.remarks[i].flatMap { Brief.secret($0, best: p.san(session.judged[i].best[0])) } ?? Session.spoiler(t)
    }
    private func key(_ t: String, _ i: String, _ on: Bool, _ a: @escaping () -> Void) -> some View { Button(t, systemImage: i, action: a).labelStyle(.iconOnly).buttonStyle(WideStyle()).disabled(!on).help(t) }
    private func next(_ last: Bool) {
        if last { return show(moves: false) }
        if session.reviewIndex != nil || session.node == 0 { return session.forward() }
        // Out of a sideline: back to where it left the game.
        let line = Set(session.game.mainline); var n = session.node
        while n != 0, !line.contains(n) { n = session.game.nodes[n].parent }
        session.go(n)
    }
}

/// The game in two columns, with the annotator’s signs on the moves that mattered.
private struct MoveList: View {
    let session: Session, review: Review, figurines: Bool, ink: (Review.Class) -> Color
    private struct Row: Identifiable { let id: Int; var white: Int?, black: Int? }
    var body: some View {
        let g = session.game, line = g.mainline
        var p = g.start, sans: [String] = [], rows: [Row] = []
        for (i, e) in review.entries.enumerated() {
            sans.append(p.san(e.move, figurines: figurines))
            if p.black, !rows.isEmpty { rows[rows.count - 1].black = i } else { rows.append(Row(id: p.fullmove, white: p.black ? nil : i, black: p.black ? i : nil)) }
            p.apply(e.move)
        }
        let theory = review.entries.lastIndex { $0.kind == .book }, here = session.reviewIndex
        func cell(_ i: Int?) -> some View {
            HStack(spacing: 6) {
                if let i {
                    let k = review.entries[i].kind, last = i == theory
                    Button { session.go(line[i]) } label: {
                        HStack(spacing: 5) {
                            Text(sans[i] + k.mark).font(.system(size: 14, weight: k.key ? .semibold : .regular)).foregroundStyle(k.key ? ink(k) : .primary)
                            if k == .miss || last { Image(systemName: k.icon ?? "").font(.system(size: 10, weight: .semibold)).foregroundStyle(ink(k)).help(last ? "Theory ends here" : k.label) }
                        }.padding(.horizontal, 7).padding(.vertical, 3).background(i == here ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel("\(sans[i]), \(k.label)")
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity)
        }
        return ScrollViewReader { s in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { r in
                        HStack(spacing: 4) { Text("\(r.id).").font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .leading); cell(r.white); cell(r.black) }
                            .padding(.horizontal, 16).frame(height: 28)
                    }
                }.frame(maxWidth: 552).frame(maxWidth: .infinity)
            }.onChange(of: here, initial: true) { if let here, let r = rows.first(where: { $0.white == here || $0.black == here }) { s.scrollTo(r.id) } }
        }.overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
    }
}
