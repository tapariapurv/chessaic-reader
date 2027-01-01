import AppKit
import CBCore
import SwiftUI
import WebKit

let symbolText: [Int: String] = [
    1: "!", 2: "?", 3: "!!", 4: "??", 5: "!?", 6: "?!", 7: "□", 8: "□", 10: "=", 11: "=", 12: "=", 13: "∞", 14: "⩲", 15: "⩱", 16: "±", 17: "∓", 18: "+−", 19: "−+", 20: "+−", 21: "−+",
    22: "⨀", 23: "⨀", 26: "○", 27: "○", 32: "⟳", 33: "⟳", 36: "↑", 37: "↑", 40: "→", 41: "→", 44: "⯹", 45: "⯹", 132: "⇆", 133: "⇆", 138: "⊕", 139: "⊕", 140: "∆", 141: "∇", 142: "⌓", 143: "≤", 145: "RR", 146: "N",
]
let symbolNames: [(Int, String)] = [
    (1, "Good move"), (2, "Mistake"), (3, "Very good move"), (4, "Blunder"), (5, "Interesting move"), (6, "Dubious move"), (8, "Only move"),
    (10, "Equal"), (13, "Unclear"), (14, "White is slightly better"), (15, "Black is slightly better"), (16, "White is better"), (17, "Black is better"), (18, "White is winning"), (19, "Black is winning"),
    (36, "Initiative"), (40, "Attack"), (44, "Compensation"), (132, "Counterplay"), (138, "Time trouble"), (22, "Zugzwang"), (140, "With the idea"), (142, "Better is"), (146, "Novelty"),
]
extension NSAttributedString.Key { static let node = NSAttributedString.Key("node"), medium = NSAttributedString.Key("medium") }

/// Lays a game out as text; each move remembers its node.
struct Notation {
    let out = NSMutableAttributedString()
    var ranges: [Int: NSRange] = [:]
    private let game: Game, size: CGFloat, figurines: Bool, hideAfter: Int?

    init(_ g: Game, size: CGFloat = 14, figurines: Bool = true, hideAfter: Int? = nil) {
        game = g; self.size = size; self.figurines = figurines; self.hideAfter = hideAfter
        notes(0, 0)
        line(0, g.start, 0, true)
        if g.nodes.count > 1 || g.header.result != "*" { add(" " + g.header.result, .systemFont(ofSize: size, weight: .bold)) }
        let p = NSMutableParagraphStyle(); p.lineSpacing = 4; p.paragraphSpacing = 6
        out.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: out.length))
    }
    private func add(_ s: String, _ f: NSFont, _ c: NSColor = .labelColor, _ extra: [NSAttributedString.Key: Any] = [:]) {
        out.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c].merging(extra) { $1 }))
    }
    private var plain: NSFont { .systemFont(ofSize: size - 1) }

    private mutating func line(_ from: Int, _ start: Position, _ level: Int, _ first: Bool) {
        var n = from, pos = start, number = first
        while n != hideAfter, let c = game.nodes[n].children.first {
            move(c, pos, level, number)
            number = notes(c, level)
            for v in game.nodes[n].children.dropFirst() {
                add(level > 0 ? " (" : out.string.hasSuffix("\n") ? "[" : "\n[", plain, .soft)
                move(v, pos, level + 1, true)
                let interrupted = notes(v, level + 1)
                line(v, pos.after(game.nodes[v].move), level + 1, interrupted)
                add(level == 0 ? " ]\n" : " )", plain, .soft)
                number = true
            }
            pos.apply(game.nodes[c].move); n = c
        }
    }
    private mutating func move(_ n: Int, _ p: Position, _ level: Int, _ number: Bool) {
        let node = game.nodes[n]
        for t in texts(node.notes, before: true) { comment(t, level) }
        if out.length > 0, !out.string.hasSuffix("\n") { add(" ", plain) }
        let f = level == 0 ? NSFont.systemFont(ofSize: size, weight: .semibold) : plain
        let c: NSColor = level == 0 ? .labelColor : level == 1 ? .shade(light: 0.2, dark: 0.86) : .soft
        let at = out.length
        if !p.black { add("\(p.fullmove).", f, c) } else if number { add("\(p.fullmove)...", f, c) }
        add(node.move.isNull ? "--" : p.san(node.move, figurines: figurines), f, c)
        for case .symbols(let l) in node.notes { add(l.map { symbolText[$0] ?? "$\($0)" }.joined(separator: ""), f, l.contains { $0 < 7 } ? .systemRed : c) }
        ranges[n] = NSRange(location: at, length: out.length - at)
        out.addAttribute(.node, value: n, range: ranges[n]!)
    }
    private func comment(_ t: String, _ level: Int) {
        // 0x04 and 0x9e stand for a diagram.
        let s = t.replacingOccurrences(of: "\u{4}", with: "").replacingOccurrences(of: "\u{9e}", with: "")
        if s.isEmpty { return }
        add((out.length == 0 || out.string.hasSuffix("\n") ? "" : " ") + s, plain, level == 0 ? NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: 0x9ec1e8) : NSColor(hex: 0x2b5c8f) } : .soft)
    }
    /// Comments after a move; true when something was printed.
    @discardableResult private func notes(_ n: Int, _ level: Int) -> Bool {
        let at = out.length
        for t in texts(game.nodes[n].notes, before: false) { comment(t, level) }
        let small = NSFont.systemFont(ofSize: size - 3)
        for a in game.nodes[n].notes {
            switch a {
            case .eval(let v, let k, let d): add(k == 1 ? " #\(v)/\(d)" : String(format: " %+.2f/%d", Double(v) / 100, d), small, .soft)
            case .spent(let h, let m, let s): add(h > 0 ? " (\(h):\(String(format: "%02d", m)))" : " (\(m):\(String(format: "%02d", s)))", small, .soft)
            case .clock(let w, let c): add(" \(w ? "W" : "B") \(c / 360000):\(String(format: "%02d", c / 6000 % 60))", small, .soft)
            case .media(_, let p) where !p.isEmpty: add(" ▶ \(p.split(whereSeparator: { "\\/".contains($0) }).last ?? "")", small, .controlAccentColor, [.medium: p])
            case .link(let u, let t): if let url = URL(string: u), ["http", "https"].contains(url.scheme) { add(" \(t.isEmpty ? u : t)", small, .controlAccentColor, [.link: url]) }
            case .medals(let m): add(" [\(medalList(m).joined(separator: ", "))]", small, .systemOrange)
            case .critical: add(" ◆", small, .systemRed)
            case .training: add(" ?▸", small, .systemPurple)
            default: break
            }
        }
        return out.length > at
    }
}

final class NotationText: NSTextView {
    var onNode: (Int) -> Void = { _ in }, onMedium: (String) -> Void = { _ in }, menuFor: () -> NSMenu? = { nil }, onKey: (NSEvent) -> Bool = { _ in false }
    private func value(_ k: NSAttributedString.Key, _ e: NSEvent) -> Any? {
        let p = convert(e.locationInWindow, from: nil), i = characterIndexForInsertion(at: p)
        for j in [i, i - 1] where j >= 0 && j < (textStorage?.length ?? 0) { if let v = textStorage!.attribute(k, at: j, effectiveRange: nil) { return v } }
        return nil
    }
    override func mouseDown(with e: NSEvent) {
        if let p = value(.medium, e) as? String { return onMedium(p) }
        if let n = value(.node, e) as? Int { window?.makeFirstResponder(self); return onNode(n) }
        super.mouseDown(with: e)
    }
    override func menu(for e: NSEvent) -> NSMenu? { if let n = value(.node, e) as? Int { onNode(n) }; return menuFor() }
    override func keyDown(with e: NSEvent) { if !onKey(e) { super.keyDown(with: e) } }
}

struct NotationView: NSViewRepresentable {
    @Bindable var session: Session
    var onMedium: (String) -> Void
    @AppStorage("figurines") var figurines = true
    @AppStorage("textSize") var size = 14.0
    @AppStorage("language") var language = 0
    final class Holder { var key = 0, ranges: [Int: NSRange] = [:], lit: NSRange? }
    func makeCoordinator() -> Holder { Holder() }
    func makeNSView(context: Context) -> NSScrollView {
        let v = NotationText(frame: .zero)
        v.isEditable = false; v.isSelectable = true; v.drawsBackground = false; v.textContainerInset = NSSize(width: 14, height: 12)
        v.isVerticallyResizable = true; v.autoresizingMask = .width; v.textContainer?.widthTracksTextView = true
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let s = NSScrollView(); s.documentView = v; s.hasVerticalScroller = true; s.drawsBackground = false; s.autohidesScrollers = true
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let v = s.documentView as! NotationText, h = context.coordinator
        v.onNode = { session.go($0) }; v.onMedium = onMedium
        v.onKey = { e in boardKey(e, session) }
        v.menuFor = { MoveMenu.shared.make(session) }
        var hash = Hasher()
        hash.combine(session.revision); hash.combine(figurines); hash.combine(size); hash.combine(language); let hide = session.quiz != nil || session.training; hash.combine(hide ? session.node : -1)
        let key = hash.finalize(), store = v.textStorage!
        if key != h.key {
            let n = Notation(session.game, size: size, figurines: figurines, hideAfter: hide ? session.node : nil)
            store.setAttributedString(n.out); h.key = key; h.ranges = n.ranges; h.lit = nil
        }
        // White on black, as in ChessBase; the other way round in dark mode. Drawn on top, so the text keeps its colours.
        if let l = h.lit, l.upperBound <= store.length { v.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: l); v.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: l) }
        h.lit = h.ranges[session.node]
        if let l = h.lit { v.layoutManager?.addTemporaryAttributes([.backgroundColor: NSColor.labelColor, .foregroundColor: NSColor.textBackgroundColor], forCharacterRange: l); v.scrollRangeToVisible(l) } else { v.scroll(.zero) }
    }
}

/// Pieces as figurines or as letters, the reader’s choice, wherever moves are written.
var showFigurines: Bool { UserDefaults.standard.bool(forKey: "figurines") }

/// ChessBase's keys, on the board and in the notation alike. Its Ctrl shortcuts work with Ctrl here and with Command in the menus.
@MainActor func boardKey(_ e: NSEvent, _ s: Session) -> Bool {
    let f = e.modifierFlags, shift = f.contains(.shift)
    if f.contains(.command) { return false }
    // In the review the arrows go from the summary into the moves.
    if s.owner?.tab == "Review", s.reviewed != nil, [123, 124, 125, 126, 115, 119].contains(e.keyCode) { s.walking = true }
    if f.contains(.control) {
        switch e.keyCode {
        case 109: if s.mayLeave() { s.neighbour(-1) }; return true
        case 124: s.toEnd(); return true
        case 123: s.toStart(); return true
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "f": s.flipped.toggle()
        case "g": s.owner?.dialog = .goto
        case "a": s.owner?.dialog = shift ? .before : .after
        case "y": shift ? s.clearAll() : s.deleteVariation()
        case "s", "r": s.save()
        case "z": s.undoEdit()
        case "c": copyText(PGN.write(s.game))
        case "v": s.owner?.paste()
        case "p": s.owner?.printGame()
        default: return false
        }
        return true
    }
    switch e.keyCode {
    case 124: s.forward(); case 123: s.back(); case 125: for _ in 0..<5 { s.forward() }; case 126: for _ in 0..<5 { s.back() }
    case 115: s.toStart(); case 119: s.toEnd()
    case 109: if s.mayLeave() { s.neighbour(1) }
    case 120 where f.contains(.option): s.toggleKibitzer()
    case 48: s.owner?.nextTab()
    default:
        switch e.characters?.lowercased() {
        case "*": s.autoplay.toggle()
        case "t": s.back()
        case "m": s.leaveVariation()
        case "[": s.deletePrevious()
        case "]": s.deleteRemaining()
        case "!": s.toggle(symbol: 1)
        case "?": s.toggle(symbol: 2)
        case "+": s.moreLines(1)
        case "-": s.moreLines(-1)
        default: return false
        }
    }
    return true
}
@MainActor func copyText(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }

@MainActor final class MoveMenu: NSObject {
    static let shared = MoveMenu()
    private weak var session: Session?
    private var runs: [() -> Void] = []
    func make(_ s: Session) -> NSMenu {
        session = s; runs = []
        let m = NSMenu(), marks = NSMenu(), judge = NSMenu(), moved = s.node > 0
        func add(_ t: String, _ on: Bool = true, _ r: @escaping () -> Void) { let i = NSMenuItem(title: t, action: on ? #selector(run) : nil, keyEquivalent: ""); i.tag = runs.count; i.target = self; runs.append(r); m.addItem(i) }
        for (n, name) in symbolNames { let i = NSMenuItem(title: "\(symbolText[n] ?? "")   \(name)", action: #selector(symbol), keyEquivalent: ""); i.tag = n; i.target = self; (n < 10 ? marks : judge).addItem(i) }
        if let w = s.owner { add("Text After Move…") { w.dialog = .after }; add("Text Before Move…", moved) { w.dialog = .before } }
        for (t, sub) in [("Annotate Move", marks), ("Evaluation", judge)] { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.submenu = sub; m.addItem(i) }
        m.addItem(.separator())
        add("Promote Variation", moved) { s.promote() }; add("Delete Variation", moved) { s.deleteVariation() }
        add("Delete Remaining Moves", s.game.next(s.node) != nil) { s.deleteRemaining() }; add("Delete Previous Moves", moved) { s.deletePrevious() }
        m.addItem(.separator())
        add("Delete All Variations") { s.clearVariations() }; add("Delete All Commentary") { s.clearNotes() }
        return m
    }
    @objc private func symbol(_ i: NSMenuItem) { session?.toggle(symbol: i.tag) }
    @objc private func run(_ i: NSMenuItem) { runs[i.tag]() }
}

/// Database texts. Pages come from the DVD, so they run no scripts and load nothing from the network.
struct GuideView: NSViewRepresentable {
    let text: GuidingText, folder: URL
    var onLink: (String) -> Void
    final class Web: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        var html = "", folder = URL(fileURLWithPath: "/"), onLink: (String) -> Void = { _ in }, shown = ""
        func webView(_ w: WKWebView, start t: WKURLSchemeTask) {
            let u = t.request.url!, path = String(u.path.dropFirst())
            var data = Data(), mime = "text/html"
            if path == "index" { data = Data(html.utf8) }
            else if let f = try? safePath(path, in: folder), let d = try? Data(contentsOf: f, options: .mappedIfSafe) {
                data = d; mime = ["jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "bmp": "image/bmp", "css": "text/css"][f.pathExtension.lowercased()] ?? "application/octet-stream"
            }
            let head = ["Content-Type": "\(mime); charset=utf-8", "Content-Security-Policy": "default-src 'none'; img-src cb: data:; style-src cb: 'unsafe-inline'"]
            t.didReceive(HTTPURLResponse(url: u, statusCode: 200, httpVersion: nil, headerFields: head)!); t.didReceive(data); t.didFinish()
        }
        func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler d: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let u = a.request.url else { return d(.cancel) }
            if u.scheme == "cb" { return d(.allow) }
            d(.cancel)
            if a.navigationType == .linkActivated {
                if u.scheme == "cblink" { onLink(String(u.absoluteString.dropFirst(7)).removingPercentEncoding ?? "") }
                else if ["http", "https"].contains(u.scheme) { NSWorkspace.shared.open(u) }
            }
        }
    }
    func makeCoordinator() -> Web { Web() }
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(context.coordinator, forURLScheme: "cb")
        c.defaultWebpagePreferences.allowsContentJavaScript = false; c.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: c); w.navigationDelegate = context.coordinator; w.allowsMagnification = true
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) {
        let c = context.coordinator; c.onLink = onLink; c.folder = folder
        guard c.shown != text.title + text.body else { return }
        c.shown = text.title + text.body; c.html = Self.page(text)
        w.load(URLRequest(url: URL(string: "cb://db/index")!))
    }
    static func page(_ t: GuidingText) -> String {
        // Own writing has headings, lists and bold; it says so by its marks.
        if !t.isHTML, t.body.range(of: "(^|\n)(#{1,3} |- )|\\*\\*", options: .regularExpression) != nil { return t.page }
        if !t.isHTML {
            func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
            return "<style>:root{color-scheme:light dark}body{font:14px/1.6 -apple-system;margin:28px auto;max-width:640px;padding:0 24px;white-space:pre-wrap}</style><h2>\(esc(t.title))</h2>\(esc(t.body))"
        }
        // Script links become plain addresses that the app handles itself.
        var out = "", rest = Substring(t.page)
        while let r = rest.range(of: "javascript:CBLink(", options: .caseInsensitive) {
            out += rest[..<r.lowerBound]; rest = rest[r.upperBound...]
            let end = rest.firstIndex { "\"'>".contains($0) } ?? rest.endIndex
            let arg = String(rest[..<end]).replacingOccurrences(of: "&amp;", with: "&")
            out += "cblink:" + (arg.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""); rest = rest[end...]
        }
        out += rest
        // Image paths use the Windows separator.
        let re = try! NSRegularExpression(pattern: "src\\s*=\\s*\"([^\"]*)\"", options: .caseInsensitive), ns = NSMutableString(string: out)
        for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let p = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "\\", with: "/")
            ns.replaceCharacters(in: m.range(at: 1), with: p.removingPercentEncoding?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p)
        }
        return ns as String
    }
}

private extension NSColor {
    static func shade(light: CGFloat, dark: CGFloat) -> NSColor { NSColor(name: nil) { NSColor(white: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light, alpha: 1) } }
    static let soft = shade(light: 0.36, dark: 0.74)  // nested lines, comments and brackets: readable on both backgrounds
}
