import CBCore
import Charts
import SwiftUI

/// FIDE's own monthly list, kept on this Mac; the rating history and a free photo are fetched for the player who is looked at.
@MainActor @Observable final class FideStore {
    static let shared = FideStore()
    nonisolated static let folder = Library.folder.appendingPathComponent("Players")
    nonisolated static let file = folder.appendingPathComponent("FIDE.tab")
    private(set) var list: FideList?
    private(set) var getting = false
    private(set) var problem = ""
    var date: Date? { (try? FileManager.default.attributesOfItem(atPath: Self.file.path))?[.modificationDate] as? Date }

    func load() async -> FideList? {
        if list == nil, FileManager.default.fileExists(atPath: Self.file.path) { list = await Task.detached { try? FideList(Self.file) }.value }
        return list
    }
    func get() async {
        guard !getting else { return }; getting = true; problem = ""; defer { getting = false }
        do {
            let (zip, r) = try await URLSession.shared.download(from: URL(string: "https://ratings.fide.com/download/players_list.zip")!)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw CBError("FIDE does not answer. Try again later.") }
            try await Task.detached {
                let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? fm.removeItem(at: dir); try? fm.removeItem(at: zip) }
                try fm.createDirectory(at: dir, withIntermediateDirectories: true); try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); p.arguments = ["-xf", zip.path, "-C", dir.path]; try p.run(); p.waitUntilExit()
                guard let t = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "txt" }) else { throw CBError("FIDE has changed its list. Look for a new version of this app.") }
                _ = try FideList.make(from: t, to: Self.file)
            }.value
            list = nil; _ = await load()
        } catch { problem = error.localizedDescription }
    }
}

/// What the internet adds to a player; kept for a month.
struct PersonData: Codable, Sendable {
    struct Month: Codable, Sendable { var date: Date, ratings: [Int] }
    struct Photo: Codable, Sendable { var image: Data, by: String, license: String, page: URL }
    var at = Date(), history: [Month] = [], photo: Photo?, looked = false

    static func get(_ id: Int, photos: Bool) async -> PersonData {
        let keep = FideStore.folder.appendingPathComponent("\(id).json"), old = (try? Data(contentsOf: keep)).flatMap { try? JSONDecoder().decode(PersonData.self, from: $0) }
        if let old, Date().timeIntervalSince(old.at) < 30 * 86400, old.looked || !photos { return old }
        var p = PersonData(); p.history = old?.history ?? []
        async let h = try? history(id), f = photos ? try? photo(id) : nil
        if let h = await h { p.history = h; p.photo = await f ?? nil; p.looked = photos; try? JSONEncoder().encode(p).write(to: keep, options: .atomic) } else { p.photo = await f ?? nil }
        return p
    }
    private static func data(_ r: URLRequest) async throws -> (Data, URLResponse) {
        var r = r; r.timeoutInterval = 15; r.setValue("ChessAicReader", forHTTPHeaderField: "User-Agent"); let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { throw CBError("No answer") }; return (d, a)
    }
    private static func history(_ id: Int) async throws -> [Month] {
        var r = URLRequest(url: URL(string: "https://ratings.fide.com/a_chart_data.phtml?event=\(id)&period=0")!); r.httpMethod = "POST"; r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let d = try await data(r).0, text = String(decoding: d, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}").union(.whitespacesAndNewlines))
        let l = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] ?? [], f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MMM"
        return l.compactMap { x in (x["date_2"] as? String).flatMap(f.date).map { d in Month(date: d, ratings: ["rating", "rapid_rtng", "blitz_rtng"].map { Int("\(x[$0] ?? "")") ?? 0 }) } }
    }
    private static func first(_ site: String, _ q: [String: String]) async throws -> [String: Any]? {
        var c = URLComponents(string: "https://\(site)/w/api.php")!; c.queryItems = (["format": "json", "action": "query"].merging(q) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) }
        let j = try JSONSerialization.jsonObject(with: try await data(URLRequest(url: c.url!)).0) as? [String: Any]
        return ((j?["query"] as? [String: Any])?["pages"] as? [String: Any])?.values.first as? [String: Any]
    }
    private static func photo(_ id: Int) async throws -> Photo? {
        let w = try await first("www.wikidata.org", ["generator": "search", "gsrsearch": "haswbstatement:P1440=\(id)", "gsrlimit": "1", "prop": "pageprops"])
        guard let name = (w?["pageprops"] as? [String: Any])?["page_image_free"] as? String else { return nil }
        let c = try await first("commons.wikimedia.org", ["titles": "File:" + name, "prop": "imageinfo", "iiprop": "url|extmetadata", "iiurlwidth": "320", "iiextmetadatafilter": "Artist|LicenseShortName"])
        guard let i = (c?["imageinfo"] as? [[String: Any]])?.first, let u = (i["thumburl"] as? String).flatMap(URL.init), u.host?.hasSuffix(".wikimedia.org") == true, let page = (i["descriptionurl"] as? String).flatMap(URL.init) else { return nil }
        let (d, a) = try await data(URLRequest(url: u)); guard a.mimeType?.hasPrefix("image/") == true else { return nil }
        func plain(_ k: String) -> String { String((((i["extmetadata"] as? [String: Any])?[k] as? [String: Any])?["value"] as? String ?? "").replacing(#/<[^>]*>/#, with: "").replacing("&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
        return Photo(image: d, by: plain("Artist"), license: plain("LicenseShortName"), page: page)
    }
}

/// A player of the FIDE list: photo, title, ratings and how they rose.
struct PersonCard: View {
    let p: FidePlayer
    @State private var more: PersonData?
    @State private var at: Date?
    @AppStorage("playerPhotos") private var photos = true
    private static let titles = ["GM": "Grandmaster", "IM": "International Master", "FM": "FIDE Master", "CM": "Candidate Master", "WGM": "Woman Grandmaster", "WIM": "Woman International Master", "WFM": "Woman FIDE Master", "WCM": "Woman Candidate Master"]
    private let kinds: [(String, Color)] = [("Standard", .cbIcon), ("Rapid", .orange), ("Blitz", .teal)]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 20) {
                ZStack {
                    Color.secondary.opacity(0.12)
                    if photos, let d = more?.photo?.image, let i = NSImage(data: d) { Image(nsImage: i).resizable().scaledToFill() } else { Image(systemName: "person.fill").font(.system(size: 34)).foregroundStyle(.tertiary) }
                }.frame(width: 104, height: 132).clipShape(.rect(cornerRadius: 12)).accessibilityLabel(p.name)
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.name).font(.system(size: 22, weight: .bold)).textSelection(.enabled)
                    Text([Self.titles[p.title] ?? p.title, p.country, p.born > 0 ? "born \(String(p.born))" : "", "FIDE ID \(String(p.id))"].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary).textSelection(.enabled)
                    HStack { Fact(value: rating(p.standard), name: "Standard"); Fact(value: rating(p.rapid), name: "Rapid"); Fact(value: rating(p.blitz), name: "Blitz") }.frame(maxWidth: 330)
                    if photos, let f = more?.photo { Link("Photo: \(f.by.isEmpty ? "Wikimedia Commons" : f.by)\(f.license.isEmpty ? "" : ", " + f.license)", destination: f.page).font(.caption) }
                }
            }
            if let h = more?.history, h.count > 1 { graph(h) } else if more != nil { Text("The rating history could not be fetched.").font(.callout).foregroundStyle(.secondary) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.cbPaper, in: .rect(cornerRadius: 14))
            .task(id: "\(p.id) \(photos)") { more = nil; let d = await PersonData.get(p.id, photos: photos); if !Task.isCancelled { more = d } }
    }
    private func rating(_ n: Int) -> String { n > 0 ? String(n) : "–" }
    private func graph(_ h: [PersonData.Month]) -> some View {
        let all = h.flatMap(\.ratings).filter { $0 > 0 }, lo = (all.min() ?? 0) / 100 * 100, hi = (all.max() ?? 0) / 100 * 100 + 100
        let now = at.flatMap { d in h.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) } } ?? h[h.count - 1]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text(now.date.formatted(.dateTime.month(.wide).year())).fontWeight(.semibold)
                ForEach(0..<3, id: \.self) { k in if now.ratings[k] > 0 { HStack(spacing: 5) { Capsule().fill(kinds[k].1).frame(width: 10, height: 3); Text("\(kinds[k].0) \(String(now.ratings[k]))").monospacedDigit() } } }
            }.font(.caption)
            Chart {
                ForEach(0..<3, id: \.self) { k in ForEach(h.filter { $0.ratings[k] > 0 }, id: \.date) { LineMark(x: .value("Month", $0.date), y: .value("Rating", $0.ratings[k]), series: .value("Kind", kinds[k].0)).foregroundStyle(kinds[k].1) } }
                if at != nil { RuleMark(x: .value("Month", now.date)).foregroundStyle(.secondary.opacity(0.5)) }
            }.chartYScale(domain: lo...hi).chartXSelection(value: $at).frame(height: 180).accessibilityLabel("Rating by month")
        }
    }
}

struct EncyclopediaView: View {
    @State private var store = FideStore.shared
    @State private var text = ""
    @State private var found: [FidePlayer] = []
    @State private var pick: Int?
    @State private var place: URL?
    @State private var said = ""
    @AppStorage("playerPhotos") private var photos = true
    var body: some View {
        VStack(spacing: 0) {
            ReportHeader(title: "Player Encyclopedia", detail: store.date.map { "FIDE rating list, fetched \($0.formatted(date: .long, time: .omitted))" } ?? "Every rated player in the world") {
                if store.list != nil {
                    if store.getting { ProgressView().controlSize(.small) }
                    Toggle("Photos", isOn: $photos).toggleStyle(.checkbox).help("Photos come from Wikimedia Commons"); Button("Newest List") { Task { await store.get() } }.disabled(store.getting)
                }
            }
            if store.list != nil { players } else {
                ContentUnavailableView {
                    Label("Every rated player in the world", systemImage: "person.text.rectangle")
                } description: { Text(store.problem.isEmpty ? "The official list of FIDE, with title, country, ratings and rating history. About 46 MB, once." : store.problem) } actions: {
                    if store.getting { ProgressView("Getting the rating list of FIDE…") } else { Button("Get the List") { Task { await store.get() } }.buttonStyle(.borderedProminent) }
                }
            }
        }
        .task { _ = await store.load(); place = FileManager.default.fileExists(atPath: OnlineDatabase.file.path) ? OnlineDatabase.file : UserDefaults.standard.string(forKey: "reference").map { URL(fileURLWithPath: $0) } }
        .task(id: "\(text) \(store.list == nil) \(store.getting)") {
            guard let l = store.list else { return }; try? await Task.sleep(for: .milliseconds(120)); guard !Task.isCancelled else { return }
            let t = text, r = await Task.detached { l.search(t) }.value; if !Task.isCancelled { found = r; if pick == nil { pick = r.first?.id } }
        }
    }
    private var players: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                TextField("Name or FIDE ID", text: $text).textFieldStyle(.roundedBorder).padding(12)
                List(found, selection: $pick) { p in
                    HStack { Text(p.title).foregroundStyle(.secondary).frame(width: 34, alignment: .leading); Text(p.name).lineLimit(1); Spacer(); Text(p.country).foregroundStyle(.secondary); Text(String(p.best)).monospacedDigit() }
                }.scrollContentBackground(.hidden).overlay { if found.isEmpty, !text.isEmpty { Text("No rated player has this name.").foregroundStyle(.secondary) } }
            }.frame(width: 330).background(Color.cbPaper, in: .rect(cornerRadius: 14))
            ScrollView {
                if let p = found.first(where: { $0.id == pick }) {
                    PersonCard(p: p)
                    HStack {
                        Button("Games and Openings") { games(p) }.buttonStyle(.borderedProminent).disabled(place == nil)
                        Picker("in", selection: $place) { if place == nil { Text("Choose a database").tag(URL?.none) }; ForEach(Library.shared.databases, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag(URL?.some($0)) } }.fixedSize()
                        Text(said).foregroundStyle(.secondary); Spacer()
                    }.padding(.top, 10)
                }
            }
        }.padding(.horizontal, 28).padding(.bottom, 28).onChange(of: pick) { said = "" }
    }
    private func games(_ p: FidePlayer) {
        guard let u = place, let m = Library.shared.model(u) else { return }; said = "Looking for the games…"
        Task { let hs = await m.headers(), d = m.db, n = await Task.detached { nameInDatabase(p, d, hs) }.value; if let n { said = ""; Go.report(.player(db: u, name: n, id: p.id)) } else { said = "This database has no games of \(p.name)." } }
    }
}
