import CBCore
import SwiftUI

/// A free engine whose authors publish a Mac program. The checksum is GitHub's own for that file.
struct EngineItem: Identifiable {
    let id: String, version: String, about: String, repo: String, file: String, bytes: Int64, sha256: String
    var url: URL { URL(string: "https://github.com/\(repo)/releases/download/\(file)")! }
    static let all = [
        EngineItem(id: "Stockfish", version: "19", about: "The strongest engine. The best choice for analysis, and the one with playing levels.", repo: "official-stockfish/Stockfish", file: "sf_19/stockfish-macos-universal.tar.gz", bytes: 82_323_876, sha256: "a1f0e3bcc5a6927a11fe6fc8e54a779754645f3c2bae2cf13420fd1957adaa77"),
        EngineItem(id: "Reckless", version: "0.9.0", about: "Among the very strongest. A good second opinion.", repo: "codedeliveryservice/Reckless", file: "v0.9.0/reckless-macos", bytes: 65_329_264, sha256: "b50eeea3519e7da0e583a255d9d9f86096c513384818e7f01b983c14026a6a0b"),
        EngineItem(id: "PlentyChess", version: "8.0.0", about: "A top tournament engine.", repo: "Yoshie2000/PlentyChess", file: "b-v8.0.0/PlentyChess-8.0.0-macos-neon", bytes: 53_909_160, sha256: "50c626206b8cff74c11c830bf583560abb96f9ea6b3f0a3c490f98dc46770b21"),
        EngineItem(id: "Viridithas", version: "20", about: "A strong engine with a style of its own.", repo: "cosmobobak/viridithas", file: "v20.0.0/viridithas-20-macos-aarch64", bytes: 56_911_872, sha256: "9ab84379f0241d94f926666eef8385ab032c585bb3055f27a3fbae423b75fd41"),
        EngineItem(id: "Stormphrax", version: "8.0.0", about: "Strong, and trained only on its own games.", repo: "Ciekce/Stormphrax", file: "v8.0.0/stormphrax-8.0.0-apple-m1", bytes: 57_057_112, sha256: "5e6078f102af5bdd69e1b38ae7843581717fb42f2d0fe8d75f20ef8d097b3207"),
    ]
}

@MainActor @Observable final class EngineStore {
    static let shared = EngineStore()
    private(set) var paths: [String: String] = [:]
    private(set) var progress: [String: Double] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private static func folder(_ e: EngineItem) -> URL { Library.folder.appendingPathComponent("Engines/\(e.id)") }
    init() { for e in EngineItem.all { paths[e.id] = find(e) } }
    /// Where the program is; its place is noted next to it.
    private func find(_ e: EngineItem) -> String? {
        let d = Self.folder(e)
        guard let n = try? String(contentsOf: d.appendingPathComponent("program.txt"), encoding: .utf8) else { return nil }
        let p = d.appendingPathComponent(n).path
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }
    var installed: [(name: String, path: String)] { EngineItem.all.compactMap { e in paths[e.id].map { (e.id, $0) } } + RemoteEngines.shared.all.map { ("\($0.name) (\($0.ssh ? $0.host : "other computer"))", RemoteEngines.path($0)) } }
    func name(_ path: String) -> String { installed.first { $0.path == path }?.name ?? URL(fileURLWithPath: path).lastPathComponent }

    func get(_ e: EngineItem) {
        guard tasks[e.id] == nil else { return }
        progress[e.id] = 0
        let dir = Self.folder(e), sum = e.sha256
        let t = URLSession.shared.downloadTask(with: e.url) { file, response, error in
            let r = Result { () throws -> Void in
                if let error { throw error }
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else { throw CBError("The download is not available just now. Try again later.") }
                let p = try unpackEngine(file, sha256: sum, to: dir, named: e.id)
                let base = dir.resolvingSymlinksInPath().path + "/", full = p.resolvingSymlinksInPath().path
                try String(full.dropFirst(base.count)).write(to: dir.appendingPathComponent("program.txt"), atomically: true, encoding: .utf8)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.done(e, r) } }
        }
        tasks[e.id] = t; t.resume()
        Task { while tasks[e.id] === t { progress[e.id] = t.progress.fractionCompleted; try? await Task.sleep(for: .milliseconds(200)) } }
    }
    func cancel(_ e: EngineItem) { tasks[e.id]?.cancel() }
    private func done(_ e: EngineItem, _ r: Result<Void, Error>) {
        tasks[e.id] = nil; progress[e.id] = nil; paths[e.id] = find(e)
        if case .failure(let x) = r { if (x as? URLError)?.code != .cancelled { Library.shared.error = "\(e.id) could not be installed. \(x.localizedDescription)" }; return }
        if Engine.path == nil, let p = paths[e.id] { UserDefaults.standard.set(p, forKey: "engine") }
    }
    func remove(_ e: EngineItem) {
        if UserDefaults.standard.string(forKey: "engine") == paths[e.id] { UserDefaults.standard.removeObject(forKey: "engine") }
        try? FileManager.default.trashItem(at: Self.folder(e), resultingItemURL: nil); paths[e.id] = find(e)
        if Engine.path == nil, let p = installed.first?.path { UserDefaults.standard.set(p, forKey: "engine") }
    }
}

struct EngineRow: View {
    let item: EngineItem
    @AppStorage("engine") private var chosen = ""
    private let store = EngineStore.shared
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.id).font(.body.weight(.semibold)) + Text("  \(item.version)").foregroundStyle(.secondary)
                Text(item.about).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let f = store.progress[item.id] {
                ProgressView(value: f).frame(width: 90).accessibilityLabel("Downloading \(item.id)"); Button("Cancel") { store.cancel(item) }
            } else if let p = store.paths[item.id] {
                if p == chosen { Label("Default", systemImage: "checkmark.circle.fill").foregroundStyle(Color.cbGreen) } else { Button("Use") { chosen = p } }
                Button("Remove \(item.id)", systemImage: "trash") { store.remove(item) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove \(item.id)")
            } else {
                Button("Get") { store.get(item) }.buttonStyle(.borderedProminent).help("Download from \(item.repo) on GitHub")
                Text(item.bytes.formatted(.byteCount(style: .file))).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }.padding(.vertical, 3)
    }
}
struct EnginesSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            Form { Section { ForEach(EngineItem.all) { EngineRow(item: $0) } } header: { Text("Engines") } footer: { Text("Free engines, downloaded from their authors.").foregroundStyle(.secondary) }
                Section { RemoteRows() } header: { Text("On Another Computer") } footer: { Text("Use a faster computer you own from this Mac.").foregroundStyle(.secondary) }
                Section { TableRows() } header: { Text("Endgame Tables") } footer: { Text("Perfect play without the internet. Engines use them too.").foregroundStyle(.secondary) } }.formStyle(.grouped)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }.frame(width: 560, height: 600)
    }
}
