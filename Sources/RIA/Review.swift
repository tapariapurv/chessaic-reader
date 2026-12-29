import CBCore
import SwiftUI

extension Review.Class {
    var hue: NSColor { NSColor(hex: [0x0f9d94, 0x3f78b5, 0x4b8f2f, 0x5f9a45, 0x6f8f62, 0xb98400, 0xd9731a, 0xd6504a, 0xb71c1c][rawValue]) }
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
    var body: some View { Text(kind.symbol).font(.system(size: size * 0.55, weight: .heavy)).foregroundStyle(.white).frame(width: size, height: size).background(Color(nsColor: kind.hue), in: .circle).accessibilityHidden(true) }
}

/// The game looked back on: how accurate both sides were, what each move was worth, and why.
struct ReviewPanel: View {
    let session: Session
    var body: some View {
        if let p = session.analysis {
            VStack(spacing: 12) {
                Text("Looking at every move").font(.headline)
                ProgressView(value: p).frame(maxWidth: 220)
                Button("Stop") { session.stopAnalysis() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let r = session.reviewed { report(r) } else { invitation }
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
    private func report(_ r: Review) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 10) { side(r.white, session.game.header.white, "White"); side(r.black, session.game.header.black, "Black") }.padding(.horizontal, 12)
                if session.game.profile.count > 1 { EvalGraph(session: session).padding(.horizontal, 4) }
                coach(r).padding(.horizontal, 12)
                table(r).padding(.horizontal, 12)
                Menu("Look Deeper") { Button("1 second a move") { session.reviewGame(ms: 1000) }; Button("5 seconds a move") { session.reviewGame(ms: 5000) } }.fixedSize().help("Review again with more time for each move")
            }.padding(.vertical, 12)
        }
    }
    private func side(_ a: Double?, _ name: String, _ color: String) -> some View {
        let white = color == "White", ink = white ? Color.black : .white
        return VStack(spacing: 2) {
            Text(name.isEmpty ? color : name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(a.map { String(format: "%.1f", $0) } ?? "–").font(.system(size: 28, weight: .bold).monospacedDigit())
            Text("Accuracy").font(.system(size: 11)).opacity(0.75)
        }.foregroundStyle(ink).padding(.vertical, 10).padding(.horizontal, 8).frame(maxWidth: .infinity)
            .background(Color(white: white ? 0.97 : 0.2), in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.cbLine) }
            .accessibilityElement(children: .combine).help("How close \(name.isEmpty ? color : name) came to the engine’s play, out of 100")
    }
    private func coach(_ r: Review) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let i = session.reviewIndex, r.entries.indices.contains(i) {
                let e = r.entries[i], p = session.game.position(at: session.game.nodes[session.node].parent)
                Badge(kind: e.kind, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(p.fullmove)\(p.black ? "…" : ".") \(p.san(e.move)): \(e.kind.name)").font(.system(size: 13, weight: .semibold))
                    Text(e.note).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(session.node == 0 ? "Step through the game, or jump to the moves that mattered." : "This move is a sideline. Go back to the game to see its review.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            ControlGroup {
                Button("Previous Key Move", systemImage: "chevron.left") { session.seek(-1) { $0.kind.key } }.help("Previous key move")
                Button("Next Key Move", systemImage: "chevron.right") { session.seek(1) { $0.kind.key } }.help("Next key move")
            }.labelStyle(.iconOnly).fixedSize().disabled(!r.entries.contains { $0.kind.key })
        }.padding(12).frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
    }
    private func table(_ r: Review) -> some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 2) {
            ForEach(Review.Class.allCases, id: \.self) { k in
                GridRow {
                    count(r, k, false)
                    HStack(spacing: 8) { Badge(kind: k); Text(k.name).font(.system(size: 13)) }.frame(width: 116, alignment: .leading)
                    count(r, k, true)
                }
            }
        }.frame(maxWidth: .infinity)
    }
    private func count(_ r: Review, _ k: Review.Class, _ black: Bool) -> some View {
        let n = r.count(k, black: black)
        return Button { session.seek(1) { $0.kind == k && $0.black == black } } label: { Text("\(n)").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(n == 0 ? Color.secondary : Color.primary).frame(maxWidth: .infinity, minHeight: 24).contentShape(.rect) }
            .buttonStyle(.plain).disabled(n == 0).help(n == 0 ? "" : "Go to the next one").accessibilityLabel("\(black ? "Black" : "White"), \(k.name): \(n)")
    }
}
