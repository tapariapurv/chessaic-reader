import CBCore
import CryptoKit
import SwiftUI

/// The endgame tables on this Mac: which there are, and getting them.
@MainActor @Observable final class TableStore {
    static let shared = TableStore()
    struct Part: Identifiable { let id: Int, title: String, about: String }
    static let parts = [Part(id: 4, title: "Up to 4 pieces", about: "The basic endings. Small and always worth having."), Part(id: 5, title: "5 pieces", about: "Adds endings such as rook and pawn against rook.")]
    private(set) var pieces = 0
    private(set) var progress: [Int: Double] = [:]
    private(set) var have: Set<Int> = []
    private var tasks: [Int: Task<Void, Never>] = [:]
    private struct File { let name: String, bytes: Int64, sum: String; var pieces: Int { name.count - 6 } }
    /// Every file with its size and the checksum the server publishes.
    private let files: [File] = (Bundle.main.url(forResource: "syzygy", withExtension: "tsv").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "").split(separator: "\n").compactMap {
        let w = $0.split(separator: "\t").map(String.init); return w.count == 3 ? Int64(w[1]).map { File(name: w[0], bytes: $0, sum: w[2]) } : nil
    }
    static let own = Library.folder.appendingPathComponent("Endgame Tables")
    var chosen: String? { UserDefaults.standard.string(forKey: "tables") }
    private func files(_ part: Int) -> [File] { files.filter { part == 5 ? $0.pieces == 5 : $0.pieces < 5 } }
    func bytes(_ part: Int) -> Int64 { files(part).reduce(0) { $0 + $1.bytes } }

    func open() {
        have = Set(Self.parts.map(\.id).filter { p in let l = files(p); return !l.isEmpty && l.allSatisfy { Self.size($0.name) == $0.bytes } })
        pieces = Tablebase.open(chosen ?? Self.own.path)
    }
    nonisolated private static func size(_ n: String) -> Int64? { (try? FileManager.default.attributesOfItem(atPath: own.appendingPathComponent(n).path))?[.size] as? Int64 }

    /// Four files at a time. What is already there stays, so a stopped download goes on where it was.
    func get(_ part: Int) {
        guard tasks[part] == nil else { return }
        progress[part] = 0
        tasks[part] = Task {
            do {
                try FileManager.default.createDirectory(at: Self.own, withIntermediateDirectories: true)
                let all = files(part), total = Double(max(1, bytes(part)))
                var left = all.filter { Self.size($0.name) != $0.bytes }
                var done = total - Double(left.reduce(0) { $0 + $1.bytes })
                progress[part] = done / total
                try await withThrowingTaskGroup(of: Int64.self) { g in
                    for _ in 0..<4 { if let f = left.popLast() { g.addTask { try await Self.fetch(f) } } }
                    while let n = try await g.next() {
                        done += Double(n); progress[part] = done / total
                        if let f = left.popLast() { g.addTask { try await Self.fetch(f) } }
                    }
                }
            } catch { if !Task.isCancelled { Library.shared.error = "The endgame tables could not be downloaded. \(error.localizedDescription)" } }
            tasks[part] = nil; progress[part] = nil; open()
        }
    }
    nonisolated private static func fetch(_ f: File) async throws -> Int64 {
        let (tmp, r) = try await URLSession.shared.download(from: URL(string: "https://tablebase.lichess.ovh/tables/standard/3-4-5-\(f.name.hasSuffix("w") ? "wdl" : "dtz")/\(f.name)")!)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw CBError("The server is not available just now. Try again later.") }
        guard SHA256.hash(data: try Data(contentsOf: tmp, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == f.sum else { throw CBError("\(f.name) arrived damaged. Try again.") }
        let to = own.appendingPathComponent(f.name)
        try? FileManager.default.removeItem(at: to); try FileManager.default.moveItem(at: tmp, to: to)
        return f.bytes
    }
    func cancel(_ part: Int) { tasks[part]?.cancel() }
    func remove(_ part: Int) {
        Tablebase.open(nil)
        for f in files(part) { try? FileManager.default.removeItem(at: Self.own.appendingPathComponent(f.name)) }
        open()
    }
    func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.message = "Choose the folder with your Syzygy files (.rtbw and .rtbz)"
        guard p.runModal() == .OK, let u = p.url else { return }
        UserDefaults.standard.set(u.path, forKey: "tables"); open()
        if pieces == 0 { forget(); Library.shared.error = "There are no Syzygy endgame tables in that folder." }
    }
    func forget() { UserDefaults.standard.removeObject(forKey: "tables"); open() }
}

/// The endgame tables in the engine sheet and the settings.
struct TableRows: View {
    private let store = TableStore.shared
    var body: some View {
        ForEach(TableStore.parts) { p in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) { Text(p.title).fontWeight(.semibold); Text(p.about).font(.callout).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                if let f = store.progress[p.id] { ProgressView(value: f).frame(width: 90).accessibilityLabel("Downloading \(p.title)"); Button("Cancel") { store.cancel(p.id) } }
                else if store.have.contains(p.id) {
                    Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.cbGreen)
                    Button("Remove \(p.title)", systemImage: "trash") { store.remove(p.id) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove \(p.title)")
                } else {
                    Button("Get") { store.get(p.id) }.buttonStyle(.borderedProminent)
                    Text(store.bytes(p.id).formatted(.byteCount(style: .file))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.vertical, 3)
        }
        LabeledContent("Your own folder") {
            HStack {
                if let c = store.chosen { Text("\(URL(fileURLWithPath: c).lastPathComponent), up to \(store.pieces) pieces").foregroundStyle(.secondary).lineLimit(1); Button("Stop Using") { store.forget() } }
                Button("Choose…") { store.choose() }
            }
        }
    }
}

/// The exact verdict and every move of an endgame position.
struct TableCard: View {
    let position: Position, play: (Move) -> Void
    var body: some View {
        if let l = Tablebase.moves(position), let best = l.first {
            let side = position.black ? "Black" : "White", other = position.black ? "White" : "Black"
            Card(title: best.result > 0 ? "\(side) wins" : best.result < 0 ? "\(other) wins" : "Draw", note: "Endgame table") {
                ForEach([1, 0, -1], id: \.self) { r in
                    let m = l.filter { $0.result == r }
                    if !m.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Label(r > 0 ? "Wins" : r < 0 ? "Loses" : "Draws", systemImage: r > 0 ? "checkmark.circle.fill" : r < 0 ? "xmark.circle.fill" : "equal.circle.fill").foregroundStyle(r > 0 ? Color.cbGreen : r < 0 ? .cbRed : .secondary).frame(width: 76, alignment: .leading)
                            Flow(spacing: 6) { ForEach(m) { e in Button(position.san(e.move, figurines: showFigurines)) { play(e.move) }.buttonStyle(.bordered).controlSize(.small) } }
                        }
                    }
                }
            }
        }
    }
}
/// Lays its parts out in lines, like words.
struct Flow: Layout {
    var spacing: CGFloat = 6
    private func place(_ v: Subviews, _ width: CGFloat) -> ([CGPoint], CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, wide: CGFloat = 0, out: [CGPoint] = []
        for s in v {
            let z = s.sizeThatFits(.unspecified)
            if x > 0 && x + z.width > width { x = 0; y += row + spacing; row = 0 }
            out.append(CGPoint(x: x, y: y)); x += z.width + spacing; row = max(row, z.height); wide = max(wide, x - spacing)
        }
        return (out, CGSize(width: wide, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).1 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, place(subviews, b.width).0) { s.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
