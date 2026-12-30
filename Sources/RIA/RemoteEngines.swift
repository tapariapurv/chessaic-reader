import CBCore
import SwiftUI

/// Engines on the user's other computers, and lending the one on this Mac. A remote engine's "path" is "remote:<id>".
@MainActor @Observable final class RemoteEngines {
    static let shared = RemoteEngines()
    private(set) var all: [RemoteEngine] = (UserDefaults.standard.data(forKey: "remoteEngines")).flatMap { try? JSONDecoder().decode([RemoteEngine].self, from: $0) } ?? []
    private(set) var lending = false
    var problem: String?
    private let host = EngineHost()
    static func path(_ r: RemoteEngine) -> String { "remote:" + r.id }
    func find(_ path: String) -> RemoteEngine? { path.hasPrefix("remote:") ? all.first { Self.path($0) == path } : nil }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: "remoteEngines") }
    /// Connects once to learn the engine's name, then keeps it and makes it the default.
    func add(_ r: RemoteEngine) async throws {
        var r = r
        if r.ssh { _ = try r.sshArguments() } else { let a = try RemoteEngine.address(r.url); r.url = a.url.absoluteString; if r.token.isEmpty { r.token = a.token } }
        all.append(r); let e = Engine(path: Self.path(r)); e.start(.start); defer { e.stop() }
        for _ in 0..<150 where !e.greeted && e.problem == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard e.greeted else { all.removeLast(); throw CBError(e.problem ?? "The other computer answered, but not with a chess engine.") }
        all[all.count - 1].name = e.name; save(); UserDefaults.standard.set(Self.path(r), forKey: "engine")
    }
    func remove(_ r: RemoteEngine) {
        all.removeAll { $0.id == r.id }; save()
        if UserDefaults.standard.string(forKey: "engine") == Self.path(r) { UserDefaults.standard.set(EngineStore.shared.installed.first { !$0.path.hasPrefix("remote:") }?.path, forKey: "engine") }
    }

    var token: String {
        if let t = UserDefaults.standard.string(forKey: "lendToken") { return t }
        let t = Data((0..<12).map { _ in UInt8.random(in: 0...255) }).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        UserDefaults.standard.set(t, forKey: "lendToken"); return t
    }
    func lend(_ on: Bool) {
        problem = nil; UserDefaults.standard.set(on, forKey: "lend")
        guard on else { host.stop(); lending = false; return }
        guard let p = ([Engine.path] + EngineStore.shared.installed.map(\.path)).compactMap({ $0 }).first(where: { !$0.hasPrefix("remote:") }) else { problem = "Get an engine on this Mac first."; return }
        do { try host.start(p, token: token) { [weak self] e in self?.lending = false; self?.problem = e }; lending = true } catch { problem = error.localizedDescription }
    }
    static let guide = URL(string: "https://tapariapurv.github.io/chessaic-reader/guides/cloud-engines.html")!
}

struct RemoteRows: View {
    @AppStorage("engine") private var chosen = ""
    @State private var adding = false
    @State private var lend = false
    private let store = RemoteEngines.shared
    var body: some View {
        ForEach(store.all) { r in
            LabeledContent {
                if RemoteEngines.path(r) == chosen { Label("Default", systemImage: "checkmark.circle.fill").foregroundStyle(Color.cbGreen) } else { Button("Use") { chosen = RemoteEngines.path(r) } }
                Button("Remove", systemImage: "trash") { store.remove(r) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove \(r.name)")
            } label: { Text(r.name); Text("On \(r.ssh ? r.host : URL(string: r.url)?.host ?? r.url)") }
        }
        HStack { Button("Connect…") { adding = true }; Button("Lend This Mac’s Engine…") { lend = true }; Spacer(); Link("Show me how", destination: RemoteEngines.guide) }
            .sheet(isPresented: $adding) { RemoteSheet() }.sheet(isPresented: $lend) { LendSheet() }
    }
}
private struct RemoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var r = RemoteEngine()
    @State private var problem: String?
    @State private var busy = false
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Connect with", selection: $r.ssh) { Text("Connection Code").tag(false); Text("SSH").tag(true) }.pickerStyle(.segmented)
                if r.ssh {
                    TextField("Computer", text: $r.host, prompt: Text("anna@100.101.102.103"))
                    TextField("Port", text: $r.port, prompt: Text("22"))
                    TextField("Engine there", text: $r.command, prompt: Text("stockfish"))
                    TextField("Processor cores to use", value: Binding { r.cores == 0 ? 4 : r.cores } set: { r.cores = min(512, max(1, $0)) }, format: .number)
                    Text("Sign-in must work with a key, without a password.").font(.callout).foregroundStyle(.secondary)
                } else {
                    TextField("Code or web address", text: $r.url, prompt: Text("ws://100.101.102.103:8717#…"))
                    SecureField("Password, if the code has none", text: $r.token)
                    Text("On the other computer, open Engine Management, choose Lend This Engine, and copy the code it shows.").font(.callout).foregroundStyle(.secondary)
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }.formStyle(.grouped)
            HStack {
                Link("Show me how", destination: RemoteEngines.guide); Spacer(); if busy { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    busy = true; problem = nil; if r.ssh, r.cores == 0 { r.cores = 4 }
                    Task { do { try await RemoteEngines.shared.add(r); dismiss() } catch { problem = error.localizedDescription }; busy = false }
                }.keyboardShortcut(.defaultAction).disabled(busy || (r.ssh ? r.host : r.url).isEmpty)
            }.padding()
        }.frame(width: 500, height: 400)
    }
}
private struct LendSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let store = RemoteEngines.shared
    var body: some View {
        let l = EngineHost.addresses()
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle("Lend the engine on this Mac", isOn: Binding { store.lending } set: { store.lend($0) })
                    if let p = store.problem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    if store.lending {
                        ForEach(l, id: \.ip) { a in
                            let code = "ws://\(a.ip):\(EngineHost.port)#\(store.token)"
                            LabeledContent { Button("Copy Code") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string) } } label: { Text(a.tailscale ? "From anywhere, with Tailscale" : "From your home network"); Text(code).textSelection(.enabled) }
                        }
                        if l.isEmpty { Text("This Mac is not connected to a network.").foregroundStyle(.secondary) }
                    }
                } footer: { Text("Only someone with the code can connect, and only to play chess moves through the engine." + (l.contains { $0.tailscale } ? "" : " To reach this Mac from another place, install Tailscale, which is free, on both computers.")).foregroundStyle(.secondary) }
            }.formStyle(.grouped)
            HStack { Link("Show me how", destination: RemoteEngines.guide); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }.frame(width: 540, height: 340)
    }
}
