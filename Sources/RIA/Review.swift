import CBCore
import SwiftUI

extension Review.Class {
    var hue: NSColor { NSColor(hex: [0x0f9d94, 0x3f78b5, 0x4b8f2f, 0x5f9a45, 0x6f8f62, 0xb98400, 0xd9731a, 0xd6504a, 0xb71c1c, 0xa07850][rawValue]) }
}
extension Session {
    /// The review, as long as it is about the moves now on the board.
    var reviewed: Review? { review.flatMap { $0.fits(game) ? $0 : nil } }
    /// The current move's place in the review.
    var reviewIndex: Int? { game.mainline.firstIndex(of: node) }
    /// Steps to the next move that fits, starting over at the end.
    func seek(_ step: Int, _ fits: (Review.Entry) -> Bool) {
        guard let r = reviewed else { return }
        let n = r.entries.count, from = reviewIndex ?? (step > 0 ? -1 : n)
        if let i = (1...n).lazy.map({ ((from + $0 * step) % n + n) % n }).first(where: { fits(r.entries[$0]) }) { go(game.mainline[i]) }
    }
}

struct Badge: View {
    let kind: Review.Class; var size: CGFloat = 20
    var body: some View {
        Group { if kind == .book { Image(systemName: "book.fill").font(.system(size: size * 0.46, weight: .bold)) } else { Text(kind.symbol).font(.system(size: size * 0.55, weight: .heavy)) } }
            .foregroundStyle(.white).frame(width: size, height: size).background(Color(nsColor: kind.hue), in: .circle).accessibilityHidden(true)
    }
}

/// How many moves of a line masters have played before, from the built-in book.
func bookLength(_ start: Position, _ moves: [Move]) -> Int { Bundle.main.url(forResource: "book", withExtension: "bin").flatMap { try? OpeningBook($0) }?.length(moves, from: start) ?? 0 }

/// A wide, solid button that gives a little under the pointer.
struct ChunkyStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        let face = main ? Color(nsColor: NSColor(hex: 0x3b8a3e)) : Color(light: 0xeceef1, dark: 0x3a3c40), edge = main ? Color(nsColor: NSColor(hex: 0x2a682d)) : Color(light: 0xcfd3d9, dark: 0x27282b)
        c.label.font(.system(size: main ? 16 : 14, weight: .bold)).foregroundStyle(main ? Color.white : .primary).frame(maxWidth: .infinity, minHeight: main ? 44 : 36)
            .background { RoundedRectangle(cornerRadius: 12).fill(edge).offset(y: c.isPressed ? 0 : 3); RoundedRectangle(cornerRadius: 12).fill(face) }
            .offset(y: c.isPressed ? 3 : 0).padding(.bottom, 3).opacity(on ? 1 : 0.4).contentShape(.rect).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}

/// The game looked back on: first the summary, then move by move with the coach.
struct ReviewPanel: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var still
    @AppStorage("figurines") private var figurines = true
    @AppStorage("voice") private var voice = false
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
        let n = session.game.mainline.count, t = max(1, Int((Double(n + 1) * 0.3).rounded()))
        return ContentUnavailableView {
            Label("Game Review", systemImage: "checkmark.seal")
        } description: {
            Text(n == 0 ? "Open or play a game first." : "See how accurate both players were, which moves decided the game, and what was better.\nTakes about \(t) \(t == 1 ? "second" : "seconds"), all on this Mac.")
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
                    speech { Text(Coach.sum(r, session.game)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true) }
                    if session.game.profile.count > 1 { EvalGraph(session: session, review: r, height: 80).padding(.horizontal, -8) }
                    row("Players") { player(h.white, false) } _: { player(h.black, true) }
                    row("Accuracy") { tile(r.white.map { String(format: "%.1f", $0) }, false) } _: { tile(r.black.map { String(format: "%.1f", $0) }, true) }.help("How close each side came to the engine’s play, out of 100")
                    Divider().padding(.vertical, 4)
                    VStack(spacing: 2) { ForEach(Self.order, id: \.self) { k in row(k.name, Badge(kind: k, size: 22)) { count(r, k, false) } _: { count(r, k, true) } } }
                    Divider().padding(.vertical, 4)
                    row("Game Rating") { tile(r.rating(black: false).map(String.init), false) } _: { tile(r.rating(black: true).map(String.init), true) }.help("The rating each side played at in this game, estimated from accuracy")
                    Divider().padding(.vertical, 4)
                    ForEach(Review.Phase.allCases, id: \.self) { p in row(p.rawValue.capitalized) { grade(r.accuracy(p, black: false)) } _: { grade(r.accuracy(p, black: true)) } }
                }.padding(16).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Menu { Button("1 second a move") { session.reviewGame(ms: 1000) }; Button("5 seconds a move") { session.reviewGame(ms: 5000) } } label: { Label("Look Deeper", systemImage: "scope") }.menuStyle(.button).buttonStyle(.borderless).fixedSize().help("Review again with more time for each move")
                Button("Share", systemImage: "square.and.arrow.up") { Share.summary(session) }.buttonStyle(.borderless).fixedSize().help("Save this summary as an image")
                Button("Start Review") { session.go(session.game.mainline[0]); show(moves: true) }.buttonStyle(ChunkyStyle(main: true))
            }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 552).frame(maxWidth: .infinity).background(Color.cbRibbon).overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
        }
    }
    private func row(_ t: String, _ middle: some View = Color.clear.frame(width: 22, height: 1), @ViewBuilder _ a: () -> some View, @ViewBuilder _ b: () -> some View) -> some View {
        HStack(spacing: 6) { Text(t).font(.system(size: 13, weight: .semibold)).frame(width: 92, alignment: .leading); a().frame(maxWidth: .infinity); middle; b().frame(maxWidth: .infinity) }
    }
    private func player(_ name: String, _ black: Bool) -> some View {
        VStack(spacing: 6) {
            Text(name.isEmpty ? (black ? "Black" : "White") : name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Image(nsImage: Pieces.image(black ? 9 : 1, 44)).frame(width: 56, height: 56).background(Color(white: black ? 0.78 : 0.42), in: .rect(cornerRadius: 12)).accessibilityHidden(true)
        }
    }
    private func tile(_ t: String?, _ black: Bool) -> some View {
        Text(t ?? "–").font(.system(size: 17, weight: .bold).monospacedDigit()).foregroundStyle(black ? Color.white : .black).frame(width: 68, height: 34)
            .background(Color(white: black ? 0.2 : 0.96), in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cbLine) }
    }
    private func count(_ r: Review, _ k: Review.Class, _ black: Bool) -> some View {
        let n = r.count(k, black: black)
        return Button { session.seek(1) { $0.kind == k && $0.black == black }; show(moves: true) } label: { Text("\(n)").font(.system(size: 15, weight: .bold).monospacedDigit()).foregroundStyle(ink(k)).opacity(n == 0 ? 0.55 : 1).frame(maxWidth: .infinity, minHeight: 28).contentShape(.rect) }
            .buttonStyle(.plain).disabled(n == 0).help(n == 0 ? "" : "Go to the next one").accessibilityLabel("\(black ? "Black" : "White"), \(k.name): \(n)")
    }
    @ViewBuilder private func grade(_ a: Double?) -> some View {
        if let a {
            let k: Review.Class = a >= 95 ? .best : a >= 88 ? .excellent : a >= 78 ? .good : a >= 65 ? .inaccuracy : a >= 50 ? .mistake : .blunder
            HStack(spacing: 6) { Badge(kind: k); Text("\(Int(a.rounded()))").font(.system(size: 13, weight: .semibold).monospacedDigit()) }.accessibilityElement(children: .combine).help("Accuracy in this part of the game")
        } else { Text("–").foregroundStyle(.secondary) }
    }
    /// The class colour, lifted on dark backgrounds so it stays readable as text.
    private func ink(_ k: Review.Class) -> Color { Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? k.hue.blended(withFraction: 0.4, of: .white) ?? k.hue : k.hue }) }

    // MARK: The coach
    private func speech(@ViewBuilder _ what: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: Pieces.image(3, 46)).frame(width: 60, height: 60)
                .background(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x4f9d53)), Color(nsColor: NSColor(hex: 0x235a3a))], startPoint: .top, endPoint: .bottom), in: .circle).accessibilityHidden(true)
            what().padding(12).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).background(bubble, in: .rect(cornerRadius: 14))
                .background(alignment: .topLeading) { Rectangle().fill(bubble).frame(width: 14, height: 14).rotationEffect(.degrees(45)).offset(x: -5, y: 23) }
        }
    }
    private var bubble: Color { Color(light: 0xeceef1, dark: 0x34363a) }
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
                    Toggle("Spoken Coach", systemImage: voice ? "speaker.wave.2.fill" : "speaker.slash", isOn: $voice).toggleStyle(.button).labelStyle(.iconOnly).buttonStyle(.borderless).help("Hear the comments")
                    Button("Share This Moment", systemImage: "square.and.arrow.up") { Share.moment(session) }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(i == nil).help("Save this moment as a GIF")
                }
                speech {
                    if let f = session.finding {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(f.over ? (f.good == true ? "You found it" : "The best move") : "Find a better move").font(.system(size: 15, weight: .bold)).foregroundStyle(f.good == true ? Color.cbGreen : f.good == false ? .cbRed : .primary)
                            Text(f.said).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if let i {
                        let e = r.entries[i], san = session.game.position(at: session.game.nodes[session.node].parent).san(e.move)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Badge(kind: e.kind, size: 24); Text(Coach.title(e.kind, san)).font(.system(size: 15, weight: .bold)).foregroundStyle(ink(e.kind)).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0)
                                if let score { Text(score).fixedSize().font(.system(size: 13, weight: .bold).monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 4).background(Color.cbPaper, in: .rect(cornerRadius: 7)) }
                            }
                            Text(words(r, i, san)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                        }
                    } else { Text(session.node == 0 ? "Ready when you are. Let’s go through it together." : "You’re trying your own idea. Press Next to go back to the game.").font(.system(size: 14)) }
                }.frame(minHeight: 104, alignment: .top)
                if let f = session.finding {
                    HStack(spacing: 10) {
                        if !f.over { Button("Show the Best Move") { session.showBest() }.buttonStyle(ChunkyStyle()).disabled(f.busy) }
                        Button("Back to the Game") { session.backToGame() }.buttonStyle(ChunkyStyle(main: f.over))
                    }
                } else if hidden(r, i), let i {
                    HStack(spacing: 10) { Button("Find a Better Move") { session.findBetter(i) }.buttonStyle(ChunkyStyle(main: true)); Button("Show the Best Move") { session.findBetter(i, show: true) }.buttonStyle(ChunkyStyle()) }
                }
                Button { next(last) } label: { Label(last ? "Finish" : "Next", systemImage: last ? "checkmark" : "arrow.right") }.buttonStyle(ChunkyStyle(main: session.finding == nil && !hidden(r, i))).disabled(session.finding != nil)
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
        .onChange(of: "\(session.node) \(session.finding?.said ?? "") \(voice)", initial: true) {
            if !voice { Voice.stop() } else if let f = session.finding { Voice.say(f.said, f.said) } else if let i { let san = session.game.position(at: session.game.nodes[session.node].parent).san(r.entries[i].move); Voice.say("\(i)", Coach.title(r.entries[i].kind, san) + ". " + words(r, i, san)) }
        }.onDisappear { Voice.stop() }
    }
    /// The better move stays a secret until the reader has had a chance to find it.
    private func hidden(_ r: Review, _ i: Int?) -> Bool { i.map { r.entries[$0].kind.slip && !session.found.contains($0) && session.judged.indices.contains($0) && !session.judged[$0].best.isEmpty } ?? false }
    private func words(_ r: Review, _ i: Int, _ san: String) -> String { let t = Coach.say(r.entries[i], i, san); return hidden(r, i) ? Session.spoiler(t) : t }
    private func key(_ t: String, _ i: String, _ on: Bool, _ a: @escaping () -> Void) -> some View { Button(t, systemImage: i, action: a).labelStyle(.iconOnly).buttonStyle(ChunkyStyle()).disabled(!on).help(t) }
    private func next(_ last: Bool) {
        if last { return show(moves: false) }
        if session.reviewIndex != nil || session.node == 0 { return session.forward() }
        // Out of a sideline: back to where it left the game.
        let line = Set(session.game.mainline); var n = session.node
        while n != 0, !line.contains(n) { n = session.game.nodes[n].parent }
        session.go(n)
    }
}

/// The game in two columns, with a badge on the moves that mattered.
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
                    let k = review.entries[i].kind, marked = k.key || i == theory
                    Group { if marked { Badge(kind: k, size: 18) } else { Color.clear } }.frame(width: 18, height: 18)
                    Button { session.go(line[i]) } label: {
                        Text(sans[i]).font(.system(size: 14, weight: .semibold)).foregroundStyle(marked ? ink(k) : .primary).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(i == here ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel("\(sans[i]), \(k.name)")
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity)
        }
        return ScrollViewReader { s in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { r in
                        HStack(spacing: 4) { Text("\(r.id).").font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .leading); cell(r.white); cell(r.black) }
                            .padding(.horizontal, 16).frame(height: 32).background(r.id.isMultiple(of: 2) ? Color.primary.opacity(0.035) : .clear)
                    }
                }.frame(maxWidth: 552).frame(maxWidth: .infinity)
            }.onChange(of: here, initial: true) { if let here, let r = rows.first(where: { $0.white == here || $0.black == here }) { s.scrollTo(r.id) } }
        }.overlay(alignment: .top) { Color.cbLine.frame(height: 1) }
    }
}
