import CBCore
import FoundationModels
import SwiftUI

// A language model of the reader's choice: where it is, how to talk to it, the comments it writes for the review, and the chat beside the board.

// MARK: Services
enum AIService: String, CaseIterable, Identifiable {
    case apple, anthropic, openai, gemini, mistral, xai, deepseek, groq, openrouter, ollama, lmstudio, custom
    var id: String { rawValue }
    var name: String { ["Apple, on this Mac", "Anthropic (Claude)", "OpenAI", "Google Gemini", "Mistral", "xAI (Grok)", "DeepSeek", "Groq", "OpenRouter", "Ollama", "LM Studio", "Your own address"][Self.allCases.firstIndex(of: self)!] }
    var address: String {
        switch self {
        case .apple, .custom: ""
        case .anthropic: "https://api.anthropic.com/v1"
        case .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .mistral: "https://api.mistral.ai/v1"
        case .xai: "https://api.x.ai/v1"
        case .deepseek: "https://api.deepseek.com/v1"
        case .groq: "https://api.groq.com/openai/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .ollama: "http://localhost:11434/v1"
        case .lmstudio: "http://localhost:1234/v1"
        }
    }
    /// The address can be changed: the model runs on a computer of the reader's.
    var own: Bool { [.ollama, .lmstudio, .custom].contains(self) }
    var needsKey: Bool { self != .apple && !own }
}

@MainActor @Observable final class AI {
    static let shared = AI()
    struct Said: Sendable { let mine: Bool, text: String }
    private let d = UserDefaults.standard
    var service: AIService { didSet { d.set(service.rawValue, forKey: "ai"); load() } }
    var model = "" { didSet { d.set(model, forKey: "ai.model.\(service.rawValue)") } }
    var address = "" { didSet { if service.own { d.set(address, forKey: "ai.url.\(service.rawValue)") } } }
    /// Off for Apple's model at first: it is too weak at chess to be let into the review unasked.
    var reviews = false { didSet { d.set(reviews, forKey: "ai.reviews.\(service.rawValue)") } }
    private(set) var key = ""
    private(set) var models: [String] = []
    private(set) var problem: String?

    private init() {
        service = AIService(rawValue: UserDefaults.standard.string(forKey: "ai") ?? "") ?? .apple
        load()
    }
    private func load() {
        models = []; problem = nil; reviews = d.object(forKey: "ai.reviews.\(service.rawValue)") as? Bool ?? (service != .apple)
        model = d.string(forKey: "ai.model.\(service.rawValue)") ?? ""
        address = service.own ? d.string(forKey: "ai.url.\(service.rawValue)") ?? service.address : service.address
        key = service == .apple ? "" : Self.read(service)
    }
    var ready: Bool { service == .apple ? SystemLanguageModel.default.isAvailable : !model.isEmpty && !address.isEmpty && (!service.needsKey || !key.isEmpty) }
    var title: String { service == .apple ? "Apple, on this Mac" : model.isEmpty ? service.name : model }
    /// Little room for facts, so they are kept short.
    var small: Bool { service == .apple }
    /// Whether what is asked stays on the reader's own computers.
    var atHome: Bool { service == .apple || URL(string: address)?.host().map(isPrivate) == true }

    // MARK: Keys, in the keychain and nowhere else
    private static func item(_ s: AIService) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "ChessAic Reader AI", kSecAttrAccount: s.rawValue] }
    private static func read(_ s: AIService) -> String {
        var r: CFTypeRef?
        guard SecItemCopyMatching(item(s).merging([kSecReturnData: true]) { $1 } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    func keep(key k: String) {
        let k = k.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(Self.item(service) as CFDictionary)
        if !k.isEmpty, SecItemAdd(Self.item(service).merging([kSecValueData: Data(k.utf8)]) { $1 } as CFDictionary, nil) != errSecSuccess { problem = "The key could not be kept in the keychain."; return }
        key = k; problem = nil
        if !k.isEmpty { Task { await list() } }
    }

    // MARK: Talking to it
    private func request(_ path: String) throws -> URLRequest {
        guard let u = URL(string: address.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: ["/"]) + path), let host = u.host(), ["http", "https"].contains(u.scheme) else { throw CBError("The address should look like http://localhost:11434/v1.") }
        guard u.scheme == "https" || isPrivate(host: host) else { throw CBError("Use an https address for a model outside your own network.") }
        var r = URLRequest(url: u, timeoutInterval: 300)
        if service == .anthropic { r.setValue(key, forHTTPHeaderField: "x-api-key"); r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        else if !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return r
    }
    /// A key goes to the address it was given for, never on to another.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? { nil }
    }
    private func why(_ status: Int, _ body: Data) -> String {
        let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any], e = j?["error"]
        let said = (e as? [String: Any])?["message"] as? String ?? e as? String
        return status == 401 || status == 403 ? "\(service.name) did not accept the key." : said.map { String($0.prefix(300)) } ?? "\(service.name) answered with error \(status)."
    }
    private func plain(_ e: Error) -> Error {
        guard let u = e as? URLError, u.code != .cancelled else { return e }
        return CBError([.cannotConnectToHost, .cannotFindHost].contains(u.code) && service.own ? "Nothing answers at \(address). Is \(service == .custom ? "the server" : service.name) running?" : u.localizedDescription)
    }
    /// Asks the service what it has.
    func list() async {
        guard service != .apple else { return }
        let asked = service
        do {
            let (b, r) = try await URLSession.shared.data(for: request("/models"), delegate: Stay()), status = (r as? HTTPURLResponse)?.statusCode ?? 0
            guard asked == service else { return }
            guard status == 200 else { throw CBError(why(status, b)) }
            let j = try JSONSerialization.jsonObject(with: b) as? [String: Any], l = (j?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            models = l.filter { m in !["embed", "whisper", "tts", "dall-e", "image", "moderation", "audio", "realtime", "transcribe", "sora", "veo", "imagen"].contains { m.lowercased().contains($0) } }.sorted()
            problem = models.isEmpty ? "No models there yet." : nil
            if model.isEmpty, service.own, let m = models.first { model = m }
        } catch { if asked == service { problem = plain(error).localizedDescription } }
    }
    /// The answer as far as it has come, again and again until it is complete.
    func answer(_ system: String, _ talk: [Said]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { c in
            let t = Task {
                do {
                    if service == .apple { try await onDevice(system, talk) { c.yield($0) } } else { try await remote(system, talk) { c.yield($0) } }
                    c.finish()
                } catch { c.finish(throwing: plain(error)) }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
    func whole(_ system: String, _ ask: String) async throws -> String {
        var s = ""
        for try await x in answer(system, [Said(mine: true, text: ask)]) { s = x }
        try Task.checkCancellation()
        return s
    }
    private func onDevice(_ system: String, _ talk: [Said], _ out: (String) -> Void) async throws {
        guard SystemLanguageModel.default.isAvailable else { throw CBError("Apple’s model is not available. Turn on Apple Intelligence in System Settings, or choose another service.") }
        let past = talk.dropLast().suffix(2).map { ($0.mine ? "Reader: " : "You: ") + $0.text.prefix(300) }.joined(separator: "\n")
        let s = LanguageModelSession(instructions: system)
        for try await x in s.streamResponse(to: (past.isEmpty ? "" : "EARLIER\n\(past)\n\n") + (talk.last?.text ?? "")) { out(x.content) }
    }
    private func remote(_ system: String, _ talk: [Said], _ out: (String) -> Void) async throws {
        let claude = service == .anthropic
        var r = try request(claude ? "/messages" : "/chat/completions")
        let said = talk.map { ["role": $0.mine ? "user" : "assistant", "content": $0.text] }
        var body: [String: Any] = ["model": model, "stream": true, "messages": claude ? said : [["role": "system", "content": system]] + said]
        if claude { body["system"] = system; body["max_tokens"] = 8000 }
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, answer) = try await URLSession.shared.bytes(for: r, delegate: Stay()), status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { var b = Data(); for try await x in bytes.prefix(20_000) { b.append(x) }; throw CBError(why(status, b)) }
        var all = ""
        for try await l in bytes.lines where l.hasPrefix("data:") {
            guard let j = try? JSONSerialization.jsonObject(with: Data(l.dropFirst(5).utf8)) as? [String: Any] else { continue }
            if j["error"] != nil { throw CBError(why(0, Data(l.dropFirst(5).utf8))) }
            let piece = claude ? (j["delta"] as? [String: Any])?["text"] as? String : ((j["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"] as? String
            if let piece, !piece.isEmpty { all += piece; out(Brief.clean(all)) }
        }
        if Brief.clean(all).isEmpty { try Task.checkCancellation(); throw CBError("\(model) gave no answer.") }
    }
}

// MARK: Comments for the review
extension Session {
    /// Has the model put the key moves into words. The engine’s own notes stay until a comment arrives, and whenever one does not hold up.
    func remark(_ r: Review, _ v: [MoveVerdict]) {
        hush()
        let ai = AI.shared, l = Brief.tasks(game, r, v, limit: ai.small ? 12 : .max), n = ai.small ? 1 : 10
        guard ai.reviews, ai.ready, !l.isEmpty else { return }
        var left = stride(from: 0, to: l.count, by: n).map { (part: Array(l[$0..<min($0 + n, l.count)]), tries: 0, again: false) }
        remarker = Task { [weak self] in
            while let (part, tries, again) = left.first {
                left.removeFirst()
                do {
                    let a = Brief.comments(try await ai.whole(Brief.commentator, Brief.prompt(part, again: again)), part)
                    guard let self, !Task.isCancelled else { return }
                    self.remarks.merge(a) { $1 }; self.remarkProblem = nil
                    // Moves the answer left out, or got wrong, are asked for once more.
                    let missing = part.filter { a[$0.index] == nil }
                    if !missing.isEmpty, !again { left.append((missing, 0, true)) }
                } catch {
                    guard !Task.isCancelled, self != nil else { return }
                    if ai.small { continue }
                    self?.remarkProblem = error.localizedDescription
                    if tries == 3 { break }
                    // Often the service is only busy, or counts requests by the minute.
                    left.insert((part, tries + 1, again), at: 0)
                    try? await Task.sleep(for: .seconds([4, 15, 45][tries]))
                    if Task.isCancelled { return }
                }
            }
            self?.remarker = nil
        }
    }
    func hush() { remarker?.cancel(); remarker = nil; remarks = [:]; remarkProblem = nil }
}

// MARK: The chat
@MainActor @Observable final class Chat {
    struct Item: Identifiable { let id = UUID(), mine: Bool; var text: String; var about = "", failed = false }
    private(set) var items: [Item] = []
    private(set) var busy = false
    private var task: Task<Void, Never>?

    func clear() { stop(); items = [] }
    func stop() { task?.cancel(); task = nil; busy = false; items.removeAll { !$0.mine && $0.text.isEmpty } }
    func ask(_ q: String, _ s: Session) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines); guard !q.isEmpty, !busy else { return }
        let game = s.game, node = s.node, review = s.reviewed, p = s.position, ai = AI.shared
        let past = items.filter { !$0.failed }.suffix(12).map { AI.Said(mine: $0.mine, text: $0.text) }
        let at = node == 0 ? "Starting position" : Brief.text([game.nodes[node].move], from: game.position(at: game.nodes[node].parent))
        items.append(Item(mine: true, text: q, about: at)); items.append(Item(mine: false, text: "")); let i = items.count - 1; busy = true
        task = Task { [weak self] in
            do {
                let (lines, tried) = await Self.look(p, Brief.named(q, p)); try Task.checkCancellation()
                let facts = Brief.facts(game, node, lines: lines, tried: tried, review: review, brief: ai.small)
                for try await t in ai.answer(Brief.system, past + [AI.Said(mine: true, text: facts + "\n\nQUESTION\n" + q)]) {
                    guard let self, !Task.isCancelled else { return }
                    self.items[i].text = t
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.items[i].text = error.localizedDescription; self.items[i].failed = true
            }
            if !Task.isCancelled { self?.busy = false; self?.task = nil }
        }
    }
    /// The engine first: its best lines here, and what it thinks of the moves the reader asks about.
    private static func look(_ p: Position, _ named: [Move]) async -> ([Brief.Line], [(Move, Brief.Line)]) {
        guard Engine.path != nil, !p.legalMoves().isEmpty else { return ([], []) }
        func line(_ l: Engine.Line) -> Brief.Line { .init(cp: l.cp, mate: l.mate, depth: l.depth, moves: l.pv) }
        let e = Engine(); e.multi = 3; defer { e.stop() }
        _ = await e.think(p, ms: 900)
        let best = e.lines.map(line); var tried: [(Move, Brief.Line)] = []
        for m in named where !Task.isCancelled && !best.contains(where: { $0.moves.first == m }) { if let l = await e.think(p.after(m), ms: 400).line { tried.append((m, line(l))) } }
        return (best, tried)
    }
}

struct ChatPanel: View {
    let w: WindowState
    @State private var text = ""
    @FocusState private var typing: Bool
    @Environment(\.openSettings) private var settings
    private var chat: Chat { w.chat }
    private var ai: AI { .shared }
    private func toSettings() { UserDefaults.standard.set("ai", forKey: "settingsTab"); settings() }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("Assistant").font(.system(size: 13, weight: .semibold)); Spacer()
                icon("New Chat", "square.and.pencil") { chat.clear() }.disabled(chat.items.isEmpty)
                icon("AI Settings", "gearshape") { toSettings() }
                icon("Close", "xmark") { w.toggleChat() }
            }.padding(.leading, 14).padding(.trailing, 8).frame(height: 38)
            Color.cbLine.frame(height: 1)
            if !ai.ready { setup } else if chat.items.isEmpty { start } else { talk }
            if ai.ready { field }
        }.frame(maxHeight: .infinity).onAppear { typing = ai.ready }
    }
    private func icon(_ t: String, _ i: String, _ a: @escaping () -> Void) -> some View { Button(action: a) { Image(systemName: i).font(.system(size: 12)).frame(width: 26, height: 24).contentShape(.rect) }.buttonStyle(RibbonStyle(lit: false)).help(t).accessibilityLabel(t) }
    private var setup: some View {
        ContentUnavailableView {
            Label("Choose a Model", systemImage: "sparkles")
        } description: { Text("Use your own key for Claude, OpenAI, Gemini and others, or a model on your own computer with Ollama or LM Studio.") } actions: { Button("AI Settings…") { toSettings() }.buttonStyle(.borderedProminent) }.frame(maxHeight: .infinity)
    }
    private var start: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()
            Text("Ask about the position on the board").font(.system(size: 14, weight: .semibold)).padding(.bottom, 2)
            ForEach([w.session.node == 0 ? "How do I start a game well?" : "What was the idea behind the last move?", "What is the plan for \(w.session.position.black ? "Black" : "White")?", "What other moves are there, and why?", "Where was the game decided?"], id: \.self) { q in
                Button { chat.ask(q, w.session) } label: { Text(q).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9).background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10)).contentShape(.rect) }.buttonStyle(.plain)
            }
        }.padding(14)
    }
    private var talk: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(chat.items) { i in
                    if i.mine {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(i.text).font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8).background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 12)).textSelection(.enabled)
                            Text(i.about).font(.system(size: 11)).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 28)
                    } else if i.text.isEmpty {
                        HStack(spacing: 7) { ProgressView().controlSize(.small); Text("Looking at the position").font(.system(size: 13)).foregroundStyle(.secondary) }
                    } else {
                        Text((try? AttributedString(markdown: i.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(i.text)).font(.system(size: 13)).lineSpacing(3).foregroundStyle(i.failed ? Color.cbRed : .primary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(14)
        }.defaultScrollAnchor(.bottom)
    }
    private var field: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ask about the game", text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...6).focused($typing).onSubmit(send).padding(.vertical, 5)
                Button(chat.busy ? "Stop" : "Send", systemImage: chat.busy ? "stop.circle.fill" : "arrow.up.circle.fill") { chat.busy ? chat.stop() : send() }
                    .labelStyle(.iconOnly).font(.system(size: 20)).buttonStyle(.plain).foregroundStyle(chat.busy || !text.isEmpty ? Color.accentColor : .secondary).disabled(!chat.busy && text.isEmpty).padding(.bottom, 2)
            }.padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 2).background(Color.cbPaper, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.cbLine) }
            Text(ai.title + (ai.atHome ? ", stays on your own computers" : "")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 4)
        }.padding(10)
    }
    private func send() { guard !chat.busy else { return }; chat.ask(text, w.session); text = "" }
}

/// The chat at the window’s right edge, as wide as it is dragged.
struct ChatSide: View {
    let w: WindowState
    @AppStorage("chatWidth") private var width = 330.0
    @State private var from: Double?
    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 8).contentShape(.rect).pointerStyle(.columnResize)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in let f = from ?? width; from = f; width = min(620, max(260, f - g.translation.width)) }.onEnded { _ in from = nil })
                .accessibilityHidden(true)
            ChatPanel(w: w).frame(width: width).pane()
        }
    }
}

// MARK: Settings
struct AISettings: View {
    @Bindable private var ai = AI.shared
    @State private var key = ""
    @State private var tested = ""
    @State private var testing = false
    var body: some View {
        Form {
            Picker("Service", selection: $ai.service) {
                ForEach(AIService.allCases.filter { !$0.own && $0 != .apple }) { Text($0.name).tag($0) }
                Divider(); ForEach([AIService.apple, .ollama, .lmstudio, .custom]) { Text($0.name).tag($0) }
            }
            if ai.service == .apple {
                Text(ai.ready ? "Free and private, but a small model: fine for short answers, weaker at chess than the others." : "Turn on Apple Intelligence in System Settings to use it.").font(.callout).foregroundStyle(.secondary)
            } else {
                if ai.service.own { TextField("Address", text: $ai.address, prompt: Text("http://localhost:11434/v1")).onSubmit { Task { await ai.list() } } }
                if ai.key.isEmpty {
                    LabeledContent(ai.service.own ? "API key, if it needs one" : "API key") { HStack { SecureField("", text: $key, prompt: Text("Paste your key")).labelsHidden().onSubmit(save); Button("Save", action: save).disabled(key.isEmpty) } }
                } else { LabeledContent("API key") { HStack { Text("Kept in your keychain").foregroundStyle(.secondary); Button("Remove") { ai.keep(key: "") } } } }
                LabeledContent("Model") {
                    HStack {
                        TextField("", text: $ai.model, prompt: Text("Name of the model")).labelsHidden()
                        Menu("Choose") { ForEach(ai.models, id: \.self) { m in Button(m) { ai.model = m } } }.fixedSize().disabled(ai.models.isEmpty)
                    }
                }
                if let p = ai.problem { Text(p).font(.callout).foregroundStyle(Color.cbRed) }
            }
            LabeledContent("Connection") { HStack { Text(tested).foregroundStyle(.secondary).lineLimit(2); if testing { ProgressView().controlSize(.small) }; Button("Test", action: test).disabled(!ai.ready || testing) } }
            Toggle("Write the comments in Game Review", isOn: $ai.reviews)
            if !ai.atHome { Text("What you ask and the game it is about are sent to this service.").font(.callout).foregroundStyle(.secondary) }
        }.formStyle(.grouped).task(id: ai.service) { key = ""; tested = ""; if ai.service.own || !ai.key.isEmpty { await ai.list() } }
    }
    private func save() { ai.keep(key: key); key = "" }
    private func test() {
        testing = true; tested = ""
        Task { do { _ = try await ai.whole("Answer with one word.", "Say ready."); tested = "It works" } catch { tested = error.localizedDescription }; testing = false }
    }
}
