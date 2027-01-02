import AVFoundation
import CBCore
import SwiftUI

/// Plays a trainer video and moves the board with it.
@MainActor @Observable final class VideoModel {
    let url: URL
    let player = AVPlayer()
    private(set) var events: [SyncEvent] = []
    private(set) var converting: Double?
    private(set) var problem: String?
    private weak var session: Session?
    private var observer: Any?
    private var applied = -1
    private var job: Process?
    /// Off while the user explores the board; Resume or Play turns it on again.
    private(set) var going = false
    private var watch: NSKeyValueObservation?
    var follows = true { didSet { if follows, !oldValue { applied = -1; tick(player.currentTime().seconds) } } }

    init(_ u: URL, session: Session) {
        url = u; self.session = session
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        watch = player.observe(\.timeControlStatus) { [weak self] p, _ in let on = p.timeControlStatus != .paused; DispatchQueue.main.async { MainActor.assumeIsolated { if self?.going != on { self?.going = on } } } }
        Task {
            events = await Task.detached { (try? Sync.events(for: u)) ?? [] }.value
            tick(0)
        }
        Task { await prepare() }
    }
    func close() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil; watch = nil; job?.terminate()
    }

    func toggle() { if player.timeControlStatus != .paused { player.pause() } else { if !follows { follows = true }; player.play() } }

    private func prepare() async {
        guard ["wmv", "wma", "avi", "asf"].contains(url.pathExtension.lowercased()) else { return start(url) }
        do { start(try await Self.convert(url, started: { self.job = $0 }) { self.converting = $0 }) }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
        converting = nil
    }
    private func start(_ u: URL) { player.replaceCurrentItem(with: AVPlayerItem(url: u)); player.play() }

    private func tick(_ seconds: Double) {
        guard follows, let session, seconds.isFinite, !events.isEmpty else { return }
        let ms = Int(seconds * 1000)
        var i = events.partitioningIndex { $0.ms > ms } - 1
        guard i >= 0, i != applied else { return }
        // Going back, or jumping ahead, replays from the last full position.
        var from = applied + 1
        if i < applied || i - applied > 1 { from = events[...i].lastIndex { if case .load = $0.action { return true }; return false } ?? 0 }
        swap(&i, &applied)
        for k in from...applied { session.apply(events[k].action) }
    }

    /// Not in Caches: macOS empties that when the disk fills up, and the video would have to be converted again.
    static let videos: URL = {
        let fm = FileManager.default, dir = Library.installed.deletingLastPathComponent().appendingPathComponent("Converted Videos")
        let old = URL.cachesDirectory.appendingPathComponent("ChessAic Reader/Video")
        if !fm.fileExists(atPath: dir.path) { try? fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true); try? fm.moveItem(at: old, to: dir) }
        return dir
    }()
    static var ffmpeg: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg"].map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// macOS cannot play Windows Media, so the file is converted once and kept for good.
    static func convert(_ src: URL, started: @escaping (Process) -> Void, progress: @escaping (Double) -> Void) async throws -> URL {
        let a = try FileManager.default.attributesOfItem(atPath: src.path)
        let dir = videos
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let audio = src.pathExtension.lowercased() == "wma"
        let out = dir.appendingPathComponent("\(src.deletingPathExtension().lastPathComponent)-\(a[.size] as? Int ?? 0).\(audio ? "m4a" : "mp4")")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        guard let ffmpeg else { throw CBError("This is a Windows Media video. To play it, install the free converter FFmpeg (in Terminal: brew install ffmpeg) and open it again.") }
        let tmp = dir.appendingPathComponent("\(UUID().uuidString).\(out.pathExtension)")
        let p = Process(), pipe = Pipe()
        p.executableURL = ffmpeg
        p.arguments = ["-nostdin", "-v", "error", "-stats_period", "0.3", "-progress", "pipe:1", "-i", src.path]
            + (audio ? ["-vn"] : ["-c:v", "h264_videotoolbox", "-q:v", "60", "-pix_fmt", "yuv420p"]) + ["-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", tmp.path]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        let total = Double(asfDuration(src))
        progress(0)
        let code: Int32 = try await withCheckedThrowingContinuation { c in
            pipe.fileHandleForReading.readabilityHandler = { h in
                let s = String(decoding: h.availableData, as: UTF8.self)
                if let r = s.range(of: "out_time_us=", options: .backwards), let us = Double(s[r.upperBound...].prefix { $0.isNumber }), total > 0 {
                    DispatchQueue.main.async { progress(min(us / 1000 / total, 1)) }
                }
            }
            p.terminationHandler = { p in pipe.fileHandleForReading.readabilityHandler = nil; c.resume(returning: p.terminationStatus) }
            do { try p.run(); started(p); DispatchQueue.main.async { Quit.conversions.append(p) } } catch { c.resume(throwing: error) }
        }
        guard code == 0 else {
            try? FileManager.default.removeItem(at: tmp)
            if code == 255 || code == 15 { throw CancellationError() }
            throw CBError("“\(src.lastPathComponent)” could not be converted. If it belongs to a trainer that needs activation, it opens only in ChessBase’s own program.")
        }
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
    /// Play time in ms from the ASF File Properties object.
    nonisolated static func asfDuration(_ u: URL) -> Int {
        guard let h = try? FileHandle(forReadingFrom: u), let d = try? h.read(upToCount: 1 << 16) else { return 0 }
        let guid = Data([0xa1, 0xdc, 0xab, 0x8c, 0x47, 0xa9, 0xcf, 0x11, 0x8e, 0xe4, 0x00, 0xc0, 0x0c, 0x20, 0x53, 0x65])
        guard let r = d.range(of: guid) else { return 0 }
        let b = Bytes(d.subdata(in: r.lowerBound..<min(d.count, r.lowerBound + 104)))
        return max(0, b.le64(64) / 10000 - b.le64(80))
    }
}

extension Array {
    /// First index where `p` turns true, for a list sorted that way.
    func partitioningIndex(_ p: (Element) -> Bool) -> Int {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if p(self[m]) { hi = m } else { lo = m + 1 } }
        return lo
    }
}

/// A UCI chess engine the user has chosen.
@MainActor @Observable final class Engine {
    nonisolated var key: ObjectIdentifier { ObjectIdentifier(self) }
    struct Line: Identifiable { let id: Int; var depth = 0, score = "", pv: [Move] = [], white = 0.0, cp = 0, mate: Int? }
    private(set) var lines: [Line] = []
    private(set) var name = ""
    private(set) var speed = ""
    private(set) var problem: String?
    private(set) var position: Position?
    var running: Bool { process != nil || link != nil }
    private(set) var greeted = false      // it has answered like a chess engine
    private var link: EngineLink?         // an engine at a web address
    private var far: RemoteEngine?        // an engine on another computer
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var waiting: Position?
    private var thinking = false
    private var ready = false
    private let own: String?
    /// Keeps analysing its position while the board moves on, and for as long as it is locked.
    var locked = false { didSet { if locked, !oldValue, endless, running { if waiting == nil { waiting = position }; if thinking { send("stop") } else { go() } } } }
    /// Analysis for the reader to watch, as opposed to an answer something waits for.
    private var endless: Bool { time == nil && depthLimit == nil }
    /// Nobody can see the app: engines that only show their lines rest, unless they are locked.
    @ObservationIgnored private var resting = false
    private static let all = NSHashTable<Engine>.weakObjects()
    static func rest(_ on: Bool) { for e in all.allObjects where e.resting != on { e.rest(on) } }
    private func rest(_ on: Bool) {
        resting = on
        guard endless, !locked, running else { return }
        if on { if thinking { if waiting == nil { waiting = position }; send("stop") } } else if !thinking { go() }
    }
    // What the engine last said on each line. It talks far faster than anyone reads, so it is read and shown a few times a second.
    @ObservationIgnored private var heard: [Int: [String]] = [:]
    @ObservationIgnored private var due = false
    /// Shows what the other side would do if it were to move.
    var threat = false { didSet { if let last { analyse(last) } } }
    private var last: Position?
    private var skill: Int?
    private var time: Int?
    @ObservationIgnored var threads: Int?      // set for engines that work side by side
    @ObservationIgnored var multi: Int? {      // how many moves to weigh in timed thinking
        didSet { if ready, !thinking, multi != oldValue { send("setoption name MultiPV value \(multi ?? 1)") } }
    }
    @ObservationIgnored var depthLimit: Int?   // for opponents that do not look far
    @ObservationIgnored var depthOfLine = 14   // how many moves of a line to read
    private var reply: CheckedContinuation<(move: Move?, line: Line?), Never>?
    init(path: String? = nil, skill: Int? = nil, ms: Int? = nil) { own = path; self.skill = skill; time = ms; Self.all.add(self); resting = !NSApp.occlusionState.contains(.visible) }

    /// Thinks for a set time and answers with the best move; nothing when the engine is stopped or missing.
    func think(_ p: Position, ms: Int) async -> (move: Move?, line: Line?) {
        if p.legalMoves().isEmpty { return (nil, nil) }
        time = ms; position = nil
        return await withCheckedContinuation { c in reply = c; start(p); if !running { answer(nil) } }
    }
    private func answer(_ m: Move?) { let r = reply; reply = nil; r?.resume(returning: (m, m == nil ? nil : lines.first)) }
    private func seen(_ p: Position) -> Position { last = p; return threat && !p.inCheck ? p.after(.null) : p }

    static var path: String? {
        let p = UserDefaults.standard.string(forKey: "engine") ?? ""
        if RemoteEngines.shared.find(p) != nil { return p }
        return ([p] + ["/opt/homebrew/bin/stockfish", "/usr/local/bin/stockfish", "/opt/homebrew/bin/lc0"]).first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Nothing to run yet, as opposed to an engine that failed.
    var missing: Bool { problem != nil && own == nil && Self.path == nil || neverRan }
    private var neverRan = false
    func start(_ p: Position) {
        guard !running else { return analyse(p) }
        guard let path = own ?? Self.path else { neverRan = true; problem = "No engine is set up. Get Stockfish, a free and very strong engine, or choose your own."; return }
        problem = nil; neverRan = false; ready = false; thinking = false; buffer = Data(); name = EngineStore.shared.name(path); greeted = false; far = RemoteEngines.shared.find(path)
        if let far, !far.ssh {
            do { link = try EngineLink(far, onData: { [weak self] d in MainActor.assumeIsolated { self?.receive(d) } }, onEnd: { [weak self] why in MainActor.assumeIsolated { self?.link = nil; self?.problem = why; self?.answer(nil) } }) } catch { problem = error.localizedDescription; return }
            waiting = seen(p); send("uci"); return
        }
        let pr = Process(), i = Pipe(), o = Pipe()
        pr.executableURL = URL(fileURLWithPath: far == nil ? path : "/usr/bin/ssh"); pr.standardInput = i; pr.standardOutput = o; pr.standardError = FileHandle.nullDevice
        let said = Pipe(); if let far { do { pr.arguments = try far.sshArguments() } catch { problem = error.localizedDescription; return }; pr.standardError = said }
        if time == nil { pr.qualityOfService = .utility }   // the app and everything else on the Mac come first
        let id = ObjectIdentifier(pr)
        o.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let now = self.process, ObjectIdentifier(now) == id { self.receive(d) } } }
        }
        pr.terminationHandler = { [weak self] dead in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.process === dead { self?.process = nil; self?.problem = dead.arguments?.isEmpty == false ? String(decoding: said.fileHandleForReading.availableData, as: UTF8.self).split(whereSeparator: \.isNewline).last.map(String.init) ?? "The connection to the other computer has ended." : "The engine has stopped."; self?.answer(nil) } } } }
        do { try pr.run() } catch { problem = "The engine could not be started: \(error.localizedDescription)"; return }
        process = pr; input = i.fileHandleForWriting; waiting = seen(p)
        send("uci")
    }
    func stop() { send("quit"); link?.close(); link = nil; let p = process; process = nil; input = nil; thinking = false; waiting = nil; answer(nil); heard = [:]; lines = []; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if p?.isRunning == true { p?.terminate() } } }
    func analyse(_ p: Position) {
        guard running, !locked else { return }
        let p = seen(p)
        guard p != position || waiting != nil else { return }
        waiting = p
        if thinking { send("stop") } else { go() }
    }
    private func go() {
        guard ready, let p = waiting, !(resting && endless && !locked) else { return }
        waiting = nil; heard = [:]; if position != p { lines = [] }; position = p
        if p.legalMoves().isEmpty { return }
        thinking = true
        send("position fen \(p.fen)"); send(depthLimit.map { "go depth \($0)" } ?? time.map { "go movetime \($0)" } ?? (locked ? "go infinite" : "go movetime \(Self.patience)"))
    }
    /// How long a position is looked at, in ms; an engine left on would keep the Mac busy for hours. Locked, it goes on.
    private static let patience = 120_000
    private func send(_ s: String) {
        if let link { return link.send(s) }
        guard let s = far == nil ? s : RemoteEngine.clean(s, cores: max(1, far!.cores), exact: true) else { return }
        try? input?.write(contentsOf: Data((s + "\n").utf8)) }

    private func receive(_ d: Data) {
        buffer += d
        guard let end = buffer.lastIndex(of: 10) else { return }
        let whole = buffer[buffer.startIndex..<end].split(separator: 10); buffer = Data(buffer[(end + 1)...])
        for l in whole {
            let line = String(decoding: l, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("info "), waiting != nil || !line.contains(" pv ") { continue }
            let w = line.split(separator: " ").map(String.init)
            switch w.first {
            case "id" where w.count > 2 && w[1] == "name": name = w[2...].joined(separator: " ")
            case "uciok":
                greeted = true; let d = UserDefaults.standard
                send("setoption name MultiPV value \(time != nil ? multi ?? 1 : max(1, d.integer(forKey: "multipv")))")
                if let skill { send("setoption name Skill Level value \(skill)") }
                send("setoption name Threads value \(threads ?? (d.integer(forKey: "threads") > 0 ? d.integer(forKey: "threads") : max(1, ProcessInfo.processInfo.activeProcessorCount / (time == nil ? 4 : 2))))")
                if let t = Tablebase.folder { send("setoption name SyzygyPath value \(t)") }
                send("isready")
            case "readyok": ready = true; go()
            case "bestmove": thinking = false; if waiting == nil { show(); if endless { speed = "Done" } }; if waiting == nil, let position { answer(w.count > 1 ? position.parseUCI(w[1]) : nil) }; if waiting != nil { go() }
            case "info":
                if !w.contains("upperbound"), !w.contains("lowerbound") { heard[w.firstIndex(of: "multipv").flatMap { $0 + 1 < w.count ? Int(w[$0 + 1]) : nil } ?? 1] = w }
                if !due { due = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in MainActor.assumeIsolated { self?.due = false; self?.show() } } }
            default: break
            }
        }
    }
    private func show() {
        guard !heard.isEmpty else { return }
        var l = lines; for (_, w) in heard { info(w, &l) }
        heard = [:]; lines = l.sorted { $0.id < $1.id }
    }
    private func info(_ w: [String], _ lines: inout [Line]) {
        guard let p = position, let k = w.firstIndex(of: "pv") else { return }
        func num(_ n: String) -> Int? { w.firstIndex(of: n).flatMap { $0 + 1 < w.count ? Int(w[$0 + 1]) : nil } }
        var l = Line(id: num("multipv") ?? 1); l.depth = num("depth") ?? 0
        let sign = p.black ? -1 : 1
        if let m = num("mate") { l.score = "#\(m * sign)"; l.white = m * sign > 0 ? 1 : 0; l.mate = m * sign }
        else if let c = num("cp") { let v = Double(c * sign) / 100; l.score = String(format: "%+.2f", v); l.cp = c * sign; l.white = winChance(l.cp) }
        var q = p
        for u in w[(k + 1)...].prefix(depthOfLine) { guard let m = q.parseUCI(u) else { break }; l.pv.append(m); q.apply(m) }
        if let i = lines.firstIndex(where: { $0.id == l.id }) { lines[i] = l } else { lines.append(l) }
        if l.id == 1, l.depth >= 20, time == nil, skill == nil { Online.book.keep(p, .init(cp: l.cp, mate: l.mate, depth: l.depth, source: name, line: l.pv.map(\.uci))) }
        if l.id == 1, let n = num("nps") { speed = n > 1_000_000 ? String(format: "%.1f MN/s", Double(n) / 1e6) : "\(n / 1000) kN/s" }
    }
}

/// Conversions to stop when the app quits; ffmpeg would go on without it.
@MainActor enum Quit { static var conversions: [Process] = [] }
