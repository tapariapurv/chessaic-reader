import AppKit
import CBCore
import Security
import SwiftUI

/// My Games and the repertoires on several computers, through a folder that a cloud service copies or a WebDAV server.
/// The merging is in CBCore (SharedGames). The Windows app does the same in cloud.js, so both can share one folder.
@MainActor @Observable final class Cloud {
    static let shared = Cloud()
    static let guide = URL(string: "https://tapariapurv.github.io/chessaic-reader/guides/cloud-games.html")!
    struct Place: Codable, Equatable { var name: String; var path = ""; var url = ""; var user = "" }

    private(set) var place: Place? = UserDefaults.standard.data(forKey: "cloud").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    private(set) var last: Date?
    private(set) var problem: String?
    private(set) var busy = false
    private var timer: Task<Void, Never>?
    private var signature: [String: String] = [:]
    private var dir: URL { Library.folder.appendingPathComponent("Shared Games") }
    private var device: String {
        if let d = UserDefaults.standard.string(forKey: "device") { return d }
        let name = (Host.current().localizedName ?? "Mac").filter { $0.isASCII && ($0.isLetter || $0.isNumber || " -".contains($0)) }.prefix(24)
        let d = "\(name)-\(String(UInt32.random(in: 0x100000...0xffffff), radix: 16))"
        UserDefaults.standard.set(d, forKey: "device"); return d
    }

    /// Folders of cloud services on this Mac.
    static var places: [Place] {
        let home = FileManager.default.homeDirectoryForCurrentUser, fm = FileManager.default
        var l = [Place(name: "iCloud Drive", path: home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").path)]
        let store = home.appendingPathComponent("Library/CloudStorage").path
        for n in ((try? fm.contentsOfDirectory(atPath: store)) ?? []).sorted() {
            if n.hasPrefix("GoogleDrive") { l.append(Place(name: "Google Drive", path: "\(store)/\(n)/My Drive")) }
            if n.hasPrefix("OneDrive") { l.append(Place(name: n.hasPrefix("OneDrive-Personal") || n == "OneDrive" ? "OneDrive" : "OneDrive for work", path: "\(store)/\(n)")) }
            if n.hasPrefix("Dropbox") { l.append(Place(name: "Dropbox", path: "\(store)/\(n)")) }
        }
        return l.filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
    }

    func use(_ p: Place?, password: String = "") async {
        problem = nil
        if let p {
            busy = true; defer { busy = false }
            do {
                _ = try await Self.store(p, password).list()
                if !p.url.isEmpty { try Self.keep(password, for: p) }
            } catch { problem = error.localizedDescription; return }
        }
        place = p; last = nil; signature = [:]
        UserDefaults.standard.set(p.flatMap { try? JSONEncoder().encode($0) }, forKey: "cloud")
        busy = false; start()
    }
    /// Matches now, and then again and again while the app runs.
    func start() {
        timer?.cancel(); guard place != nil else { return }
        timer = Task { while !Task.isCancelled { await match(); try? await Task.sleep(for: .seconds(place?.url.isEmpty == false ? 300 : 60)) } }
    }
    func match() async {
        guard let place, !busy else { return }
        busy = true; defer { busy = false }
        do { try await round(Self.store(place, place.url.isEmpty ? "" : try Self.password(for: place))); last = .now; problem = nil }
        catch { if !(error is CancellationError) { problem = error.localizedDescription } }
    }

    private func round(_ at: CloudStore) async throws {
        let fm = FileManager.default, inn = dir.appendingPathComponent("in"), out = dir.appendingPathComponent("out"), seenAt = dir.appendingPathComponent("seen.json")
        for d in [inn, out] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        var seen = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: seenAt))) ?? [:], next: [String: String] = [:]
        let all = try await at.list(), me = device
        for (name, tag) in all where !name.contains("(\(me))") {
            let f = inn.appendingPathComponent(name)
            if seen[name] != tag || tag.isEmpty || !fm.fileExists(atPath: f.path) { try await at.get(name).write(to: f, options: .atomic) }
            next[name] = tag
        }
        for f in try fm.contentsOfDirectory(atPath: inn.path) where next[f] == nil { try? fm.removeItem(at: inn.appendingPathComponent(f)) }
        for kind in SharedGames.kinds {
            let file = kind == "My Games" ? Library.myGames : Library.installed.appendingPathComponent(kind + ".pgn")
            let names = next.keys.filter { SharedGames.kind(of: $0) == kind }.sorted(), name = SharedGames.fileName(kind, me), mine = out.appendingPathComponent(name)
            if names.isEmpty && !fm.fileExists(atPath: file.path) { continue }
            let free = !Session.open(file), a = try? fm.attributesOfItem(atPath: file.path)
            let now = "\(names.map { $0 + (next[$0] ?? "") }) \(a?[.size] ?? "") \(a?[.modificationDate] ?? "") \(free) \(all.contains { $0.name == name })"
            if signature[kind] == now { continue }
            // Here and not on another thread, so that no save can come between reading and writing.
            let r = try SharedGames.merge(file, state: dir.appendingPathComponent(kind + ".json"), others: names.compactMap { try? Data(contentsOf: inn.appendingPathComponent($0)) }, remove: free)
            if r.added + r.removed > 0 { Library.shared.reread(file); Library.shared.refresh() }
            if (try? Data(contentsOf: mine)) != r.share || !all.contains(where: { $0.name == name }) {
                try await at.put(name, r.share); try r.share.write(to: mine, options: .atomic)
            }
            if r.added + r.removed == 0 { signature[kind] = now }
        }
        seen = next; try JSONEncoder().encode(seen).write(to: seenAt, options: .atomic)
    }

    private static func store(_ p: Place, _ password: String) throws -> CloudStore { p.url.isEmpty ? FolderStore(root: URL(fileURLWithPath: p.path)) : try ServerStore(p.url, p.user, password) }
    private static func key(_ p: Place) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "ChessAic Reader: \(p.url)", kSecAttrAccount: p.user] }
    private static func keep(_ s: String, for p: Place) throws {
        SecItemDelete(key(p) as CFDictionary)
        guard SecItemAdd(key(p).merging([kSecValueData: Data(s.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess else { throw CBError("The password could not be kept in the keychain.") }
    }
    private static func password(for p: Place) throws -> String {
        var r: CFTypeRef?
        guard SecItemCopyMatching(key(p).merging([kSecReturnData: true]) { $1 } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { throw CBError("Enter the password of your server again.") }
        return String(decoding: d, as: UTF8.self)
    }
}

private protocol CloudStore: Sendable {
    func list() async throws -> [(name: String, tag: String)]
    func get(_ n: String) async throws -> Data
    func put(_ n: String, _ d: Data) async throws
}
private let sharedFolder = "ChessAic Reader", largest = 200_000_000

private struct FolderStore: CloudStore {
    let root: URL
    var dir: URL { root.appendingPathComponent(sharedFolder) }
    @concurrent func list() async throws -> [(name: String, tag: String)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { throw CBError("The cloud folder is not there. Is its app running?") }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return try fm.contentsOfDirectory(atPath: dir.path).filter { SharedGames.kind(of: $0) != nil }.compactMap { n in
            let a = try fm.attributesOfItem(atPath: dir.appendingPathComponent(n).path), size = (a[.size] as? Int) ?? 0
            return size < largest ? (n, "\(size).\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)") : nil
        }
    }
    // Reading brings a file down that is only in the cloud, so it must not hold up the windows.
    @concurrent func get(_ n: String) async throws -> Data { try Data(contentsOf: dir.appendingPathComponent(n)) }
    @concurrent func put(_ n: String, _ d: Data) async throws { try d.write(to: dir.appendingPathComponent(n), options: .atomic) }
}

private final class ServerStore: NSObject, CloudStore, URLSessionTaskDelegate {
    let base: URL, auth: String
    init(_ s: String, _ user: String, _ password: String) throws {
        guard var u = URL(string: s.contains("://") ? s : "https://" + s), let host = u.host, ["http", "https"].contains(u.scheme) else { throw CBError("This is not a web address.") }
        guard u.scheme == "https" || RemoteEngine.near(host) else { throw CBError("This server needs an address that begins with https://, or your password could be read on the way.") }
        u.append(path: sharedFolder, directoryHint: .isDirectory); base = u
        auth = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }
    // The password goes to the address the user typed and nowhere else.
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    private func ask(_ method: String, _ n: String = "", _ body: Data? = nil, _ headers: [String: String] = [:], ok: Int = 0) async throws -> (Data, Int) {
        var q = URLRequest(url: n.isEmpty ? base : base.appending(path: n, directoryHint: .notDirectory), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        q.httpMethod = method; q.httpBody = body; q.setValue(auth, forHTTPHeaderField: "Authorization")
        for (k, v) in headers { q.setValue(v, forHTTPHeaderField: k) }
        let d: Data, r: URLResponse
        do { (d, r) = try await URLSession.shared.data(for: q, delegate: self) } catch { throw CBError("The server does not answer.") }
        let c = (r as? HTTPURLResponse)?.statusCode ?? 0
        if 200..<300 ~= c || c == ok { return (d, c) }
        throw CBError(c == 401 || c == 403 ? "The server refused the name or password." : c == 507 ? "The server is full." : "The server answered with error \(c). Is this the WebDAV address?")
    }
    func list() async throws -> [(name: String, tag: String)] {
        let body = Data(#"<?xml version="1.0"?><propfind xmlns="DAV:"><prop><getetag/><getlastmodified/><getcontentlength/></prop></propfind>"#.utf8), h = ["Depth": "1", "Content-Type": "application/xml"]
        var r = try await ask("PROPFIND", "", body, h, ok: 404)
        if r.1 == 404 { _ = try await ask("MKCOL"); r = try await ask("PROPFIND", "", body, h) }
        guard r.1 == 207, let x = try? XMLDocument(data: r.0) else { throw CBError("This address is not a WebDAV server.") }
        return try x.nodes(forXPath: "//*[local-name()='response']").compactMap { e in
            func one(_ t: String) -> String { (try? e.nodes(forXPath: ".//*[local-name()='\(t)']"))?.first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            guard let n = one("href").split(separator: "/").last.flatMap({ String($0).removingPercentEncoding }), !n.contains("/"), SharedGames.kind(of: n) != nil, (Int(one("getcontentlength")) ?? 0) < largest else { return nil }
            return (n, one("getetag") + one("getlastmodified") + one("getcontentlength"))
        }
    }
    func get(_ n: String) async throws -> Data { try await ask("GET", n).0 }
    func put(_ n: String, _ d: Data) async throws { _ = try await ask("PUT", n, d, ["Content-Type": "application/x-chess-pgn"]) }
}

struct CloudSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var cloud = Cloud.shared
    @State private var server = Cloud.Place(name: "")
    @State private var password = ""
    @State private var form = false
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section { Text("My Games and your repertoires stay the same on all your computers, Mac or Windows. If you change a game on two computers at once, you keep both versions.").foregroundStyle(.secondary) }
                if let p = cloud.place {
                    LabeledContent { Button("Match Now") { Task { await cloud.match() } }.disabled(cloud.busy); Button("Stop") { Task { await cloud.use(nil) } } } label: {
                        Text(p.name); Text(cloud.last.map { "Last matched " + $0.formatted(date: .omitted, time: .shortened) } ?? "Not matched yet")
                    }
                } else if form {
                    TextField("Server address (WebDAV)", text: $server.url, prompt: Text("https://cloud.example.com/remote.php/dav/files/anna"))
                    TextField("User name", text: $server.user)
                    SecureField("Password", text: $password)
                    HStack { Spacer(); Button("Back") { form = false }; Button("Connect") { connect() }.disabled(server.url.isEmpty || cloud.busy) }
                } else {
                    ForEach(Cloud.places, id: \.path) { p in LabeledContent(p.name) { Button("Use") { Task { await cloud.use(p) } } } }
                    HStack { Button("Another Folder…") { choose() }; Button("My Own Server…") { form = true }; Spacer() }
                }
                if let e = cloud.problem { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }.formStyle(.grouped)
            HStack { Link("Show me how", destination: Cloud.guide); Spacer(); if cloud.busy { ProgressView().controlSize(.small) }; Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(16)
        }.frame(width: 540).fixedSize(horizontal: false, vertical: true)
    }
    private func connect() {
        server.url = server.url.trimmingCharacters(in: .whitespaces); server.name = URL(string: server.url.contains("://") ? server.url : "https://" + server.url)?.host ?? server.url
        Task { await cloud.use(server, password: password); if cloud.problem == nil { form = false; password = "" } }
    }
    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.message = "Choose a folder that all your computers share"
        if p.runModal() == .OK, let u = p.url { Task { await cloud.use(.init(name: u.lastPathComponent, path: u.path)) } }
    }
}
