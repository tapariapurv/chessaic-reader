import Foundation

/// An engine on another computer: over SSH, or at a web address with a password.
public struct RemoteEngine: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID().uuidString, name = "", ssh = false
    public var host = "", port = "", key = "", command = "stockfish"    // SSH
    public var url = "", token = "", cores = 0
    public init() {}

    static let options: Set<String> = ["multipv", "skill level", "uci_limitstrength", "uci_elo", "uci_chess960", "uci_showwdl", "hash", "threads", "clear hash", "ponder"]
    /// The line when it may be sent to an engine elsewhere, else nil: options that name files stay out, and cores are kept within `cores`.
    public static func clean(_ line: String, cores: Int, exact: Bool = false) -> String? {
        if line.contains(where: { $0.isNewline || $0 == "\0" }) { return nil }
        guard line.hasPrefix("setoption name ") else {
            return ["uci", "isready", "ucinewgame", "position", "go", "stop", "ponderhit", "quit"].contains(line.split(separator: " ").first ?? "") ? line : nil
        }
        let rest = line.dropFirst(15), cut = rest.range(of: " value ")
        let name = String(rest[..<(cut?.lowerBound ?? rest.endIndex)]).lowercased(), value = cut.flatMap { Int(rest[$0.upperBound...]) }
        guard options.contains(name) else { return nil }
        if name == "threads" { return "setoption name Threads value \(exact ? cores : max(1, min(cores, value ?? 1)))" }
        if name == "hash" { return "setoption name Hash value \(max(1, min(4096, value ?? 16)))" }
        return line
    }
    /// Addresses that never leave the home network or a private one such as Tailscale's.
    public static func near(_ host: String) -> Bool {
        let v = host.trimmingCharacters(in: ["[", "]"]).lowercased(), p = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if v == "localhost" || v == "::1" || v.hasSuffix(".local") || v.hasSuffix(".ts.net") || v.hasPrefix("fd") && v.contains(":") || v.hasPrefix("fc") && v.contains(":") { return true }
        guard p.count == 4, let a = p[0], let b = p[1], p[2] != nil, p[3] != nil else { return !v.isEmpty && !v.contains(".") && !v.contains(":") }
        return a == 10 || a == 127 || a == 192 && b == 168 || a == 172 && b >> 4 == 1 || a == 100 && b >> 6 == 1 || a == 169 && b == 254
    }
    /// "ws://host:port#password" and the like.
    public static func address(_ s: String) throws -> (url: URL, token: String) {
        var s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "ws://" + s } else if s.hasPrefix("http") { s = "ws" + s.dropFirst(4) }
        guard var c = URLComponents(string: s), let host = c.host, !host.isEmpty else { throw CBError("This is not an address. It looks like ws://100.101.102.103:8717") }
        guard c.scheme == "ws" || c.scheme == "wss" else { throw CBError("The address must begin with ws:// or wss://") }
        guard c.scheme == "wss" || near(host) else { throw CBError("Use a wss:// address for a computer on the open internet, so nobody can listen in. Plain ws:// is for your own network and Tailscale.") }
        let token = c.fragment ?? ""; c.fragment = nil; if c.path.isEmpty { c.path = "/" }
        return (c.url!, token)
    }
    public func sshArguments() throws -> [String] {
        guard !host.hasPrefix("-"), host.range(of: #"^[\w.@:%\[\]-]+$"#, options: .regularExpression) != nil else { throw CBError("Write the computer as name@address, for example anna@100.101.102.103") }
        return ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=20", "-o", "StrictHostKeyChecking=accept-new"]
            + (Int(port).map { ["-p", "\($0)"] } ?? []) + (key.isEmpty ? [] : ["-i", key]) + ["--", host, command.isEmpty ? "stockfish" : command]
    }
}

#if canImport(Network)
import CryptoKit
import Network

/// A connection to an engine at a web address. Calls come on the main queue.
public final class EngineLink: @unchecked Sendable {
    private let c: NWConnection, cores: Int
    private var over = false
    private let onData: (Data) -> Void, onEnd: (String) -> Void
    public init(_ r: RemoteEngine, onData: @escaping (Data) -> Void, onEnd: @escaping (String) -> Void) throws {
        let a = try RemoteEngine.address(r.url), o = NWProtocolWebSocket.Options(); o.autoReplyPing = true
        o.setAdditionalHeaders([("Authorization", "Bearer " + (r.token.isEmpty ? a.token : r.token))])
        let p = a.url.scheme == "wss" ? NWParameters.tls : .tcp; p.defaultProtocolStack.applicationProtocols.insert(o, at: 0)
        c = NWConnection(to: .url(a.url), using: p); cores = r.cores > 0 ? r.cores : 512; self.onData = onData; self.onEnd = onEnd
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .waiting: self?.end("The other computer does not answer, or the password is wrong.")
            default: break
            }
        }
        c.start(queue: .main); read()
    }
    private func end(_ why: String) { if !over { over = true; c.cancel(); onEnd(why) } }
    private func read() {
        c.receiveMessage { [weak self] d, _, _, e in
            guard let self, !self.over else { return }
            if let d, !d.isEmpty { self.onData(d + [10]) }
            if e != nil || d == nil { return self.end("The connection to the other computer has ended.") }
            self.read()
        }
    }
    public func send(_ line: String) {
        guard let l = RemoteEngine.clean(line, cores: cores, exact: true) else { return }
        c.send(content: Data(l.utf8), contentContext: .init(identifier: "line", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), isComplete: true, completion: .idempotent)
    }
    public func close() { over = true; c.cancel() }
}

/// Lends an engine of this Mac to the user's other computers; at most four at a time, each with the password.
public final class EngineHost: @unchecked Sendable {
    public static let port: UInt16 = 8717
    private var listener: NWListener?, guests: [ObjectIdentifier: (NWConnection, Process)] = [:]
    public init() {}
    public func start(_ program: String, token: String, port: UInt16 = EngineHost.port, failed: @escaping (String) -> Void) throws {
        stop()
        let o = NWProtocolWebSocket.Options(), want = SHA256.hash(data: Data("Bearer \(token)".utf8)); o.autoReplyPing = true; o.maximumMessageSize = 65536
        o.setClientRequestHandler(.main) { [weak self] _, headers in
            let got = headers.first { $0.name.lowercased() == "authorization" }?.value ?? ""
            return .init(status: SHA256.hash(data: Data(got.utf8)) == want && (self?.guests.count ?? 9) < 4 ? .accept : .reject, subprotocol: nil)
        }
        let p = NWParameters.tcp; p.allowLocalEndpointReuse = true; p.defaultProtocolStack.applicationProtocols.insert(o, at: 0)
        let l = try NWListener(using: p, on: .init(rawValue: port)!); listener = l
        l.stateUpdateHandler = { if case .failed(let e) = $0 { failed(e.localizedDescription) } }
        l.newConnectionHandler = { [weak self] c in
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: self?.welcome(c, program)      // only after the password was accepted
                case .failed, .cancelled: self?.leave(c)
                default: break
                }
            }
            c.start(queue: .main)
        }
        l.start(queue: .main)
    }
    public func stop() { listener?.cancel(); listener = nil; for g in guests.values { g.0.cancel(); g.1.terminate() }; guests = [:] }
    private func leave(_ c: NWConnection) { if let g = guests.removeValue(forKey: ObjectIdentifier(c)) { g.1.terminate() }; c.cancel() }
    private func welcome(_ c: NWConnection, _ program: String) {
        guard guests.count < 4 else { return c.cancel() }
        let p = Process(), i = Pipe(), o = Pipe(), cores = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)
        p.executableURL = URL(fileURLWithPath: program); p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        var rest = Data()
        o.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; DispatchQueue.main.async { self?.leave(c) }; return }
            rest += d
            guard let cut = rest.lastIndex(of: 10) else { return }
            let out = Data(rest[rest.startIndex..<cut]); rest = Data(rest[(cut + 1)...])
            c.send(content: out, contentContext: .init(identifier: "lines", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), isComplete: true, completion: .idempotent)
        }
        do { try p.run() } catch { return c.cancel() }
        guests[ObjectIdentifier(c)] = (c, p)
        func read() {
            c.receiveMessage { [weak self] d, _, _, e in
                guard let d, e == nil else { self?.leave(c); return }
                for l in String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline) {
                    if let s = RemoteEngine.clean(String(l), cores: cores) { try? i.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
                }
                read()
            }
        }
        read()
    }
    /// Where this Mac can be reached, the Tailscale address first.
    public static func addresses() -> [(ip: String, tailscale: Bool)] {
        var l: [(String, Bool)] = [], first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }; defer { freeifaddrs(first) }
        for a in sequence(first: first!, next: { $0.pointee.ifa_next }) {
            guard let s = a.pointee.ifa_addr, s.pointee.sa_family == AF_INET, a.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var b = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(s, socklen_t(s.pointee.sa_len), &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: b); if RemoteEngine.near(ip), !ip.hasPrefix("169.") { l.append((ip, ip.hasPrefix("100."))) }
        }
        return l.sorted { $0.1 && !$1.1 }
    }
}
#endif
