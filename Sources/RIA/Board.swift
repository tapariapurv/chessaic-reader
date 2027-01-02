import AppKit
import CBCore
import SceneKit
import SwiftUI

struct BoardTheme { let name: String, light: NSColor, dark: NSColor; var wood: (light: Int, dark: Int)? = nil }
let boardThemes: [BoardTheme] = [BoardTheme(name: "Wood", light: NSColor(hex: 0xe6c795), dark: NSColor(hex: 0xa5683c), wood: (0xe6c795, 0xa5683c))] + [
    ("Blue", 0xdee5ec, 0x7f9bb8), ("Walnut", 0xf0dcbc, 0xb1845c), ("Green", 0xeceed8, 0x779a5b), ("Grey", 0xe2e2e4, 0x9a9ca3), ("Ivory", 0xf6eedd, 0xcfae83),
].map { BoardTheme(name: $0.0, light: NSColor(hex: $0.1), dark: NSColor(hex: $0.2)) }
extension NSColor { convenience init(hex: Int) { self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) } }
func theme() -> BoardTheme { let n = UserDefaults.standard.string(forKey: "board"); return boardThemes.first { $0.name == n } ?? boardThemes[0] }

/// Piece shapes come from the chess characters of a system font.
enum Pieces {
    private static var cache: [Int: CGPath] = [:]
    /// Outline for the 3D pieces in a 1 x 1 box, y upwards.
    static func path(_ kind: Int) -> CGPath {
        if let p = cache[kind] { return p }
        let font = CTFontCreateWithName("AppleSymbols" as CFString, 1000, nil)
        func outline(_ k: Int) -> CGPath {
            var ch = [UniChar(0x265A + [0, 0, 1, 4, 3, 2, 5][k])], g = [CGGlyph(0)]
            CTFontGetGlyphsForCharacters(font, &ch, &g, 1)
            return CTFontCreatePathForGlyph(font, g[0], nil) ?? CGMutablePath()
        }
        let king = outline(Kind.king).boundingBoxOfPath, p = outline(kind), b = p.boundingBoxOfPath
        let s = 0.8 / max(king.height, king.width)
        var t = CGAffineTransform(translationX: 0.5 - b.midX * s, y: 0.1 - b.minY * s).scaledBy(x: s, y: s)
        let r = p.copy(using: &t)!
        cache[kind] = r
        return r
    }
    /// The outer contours only, to give the piece a solid body behind its cut-out lines.
    static func body(_ kind: Int) -> CGPath {
        let whole = path(kind), out = CGMutablePath()
        for c in whole.componentsSeparated() { out.addPath(c) }
        var solid = CGMutablePath(), sub = CGMutablePath(), subs: [CGPath] = []
        out.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: sub = CGMutablePath(); sub.move(to: p[0])
            case .addLineToPoint: sub.addLine(to: p[0])
            case .addQuadCurveToPoint: sub.addQuadCurve(to: p[1], control: p[0])
            case .addCurveToPoint: sub.addCurve(to: p[2], control1: p[0], control2: p[1])
            case .closeSubpath: sub.closeSubpath(); subs.append(sub)
            @unknown default: break
            }
        }
        solid = CGMutablePath()
        for s in subs { solid.addPath(s) }
        return solid
    }
    static func draw(_ piece: Int, in r: CGRect, _ c: CGContext) {
        guard piece > 0 else { return }
        let black = piece > 8, kind = black ? piece - 8 : piece
        guard (1...6).contains(kind), let art = PieceArt.image(kind, black: black, pixels: max(Int((r.width * 3).rounded()), 24)) else { return }
        c.saveGState()
        c.interpolationQuality = .high
        c.setShadow(offset: CGSize(width: 0, height: -r.width * 0.015), blur: r.width * 0.04, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        c.draw(art, in: r)
        c.restoreGState()
    }
    static func image(_ piece: Int, _ size: CGFloat = 32) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in draw(piece, in: r, NSGraphicsContext.current!.cgContext); return true }
    }
}

func markColor(_ c: Int) -> NSColor {
    switch c { case 2: .systemGreen; case 3: .systemYellow; case 4: .systemRed; case 7: .systemBlue; case 8: .systemCyan; case 9: .systemOrange; default: .systemGreen }
}

final class BoardNSView: NSView {
    var position = Position.start, last: Move?, turned = false, coordinates = true, showLast = true
    var squares: [(color: Int, square: Int)] = [], arrows: [(color: Int, from: Int, to: Int)] = []
    var hints: [Move] = []     // the best move and the best answer
    var badge: (kind: Review.Class, square: Int)?
    var canMove = true
    var frozen: Position?      // calculation training: the pieces stay, the moves go on
    var onMove: (Int, Int) -> Void = { _, _ in }, onMark: (Int, Int, Int) -> Void = { _, _, _ in }, onScroll: (Int) -> Void = { _ in }
    var onSquare: ((Int, Bool) -> Void)?      // position setup: a click places a piece
    var onKey: (NSEvent) -> Bool = { _ in false }
    override func keyDown(with e: NSEvent) { if !onKey(e) { super.keyDown(with: e) } }
    private var selected: Int?, drag: (from: Int, at: CGPoint)?, targets: Set<Int> = [], marking: (from: Int, to: Int)?, wheel: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var frame_: CGFloat { max(10, (min(bounds.width, bounds.height) / 22).rounded()) }
    private var side: CGFloat { max(8, floor((min(bounds.width, bounds.height) - frame_ * 2) / 8)) * 8 }
    private var origin: CGPoint { CGPoint(x: ((bounds.width - side) / 2).rounded(), y: ((bounds.height - side) / 2).rounded()) }
    private func rect(_ s: Int) -> CGRect {
        let c = side / 8, f = turned ? 7 - s / 8 : s / 8, r = turned ? 7 - s % 8 : s % 8
        return CGRect(x: origin.x + CGFloat(f) * c, y: origin.y + CGFloat(r) * c, width: c, height: c)
    }
    private func square(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil), c = side / 8
        let f = Int(floor((p.x - origin.x) / c)), r = Int(floor((p.y - origin.y) / c))
        guard (0..<8).contains(f), (0..<8).contains(r) else { return nil }
        return turned ? (7 - f) * 8 + 7 - r : f * 8 + r
    }
    override func viewDidMoveToWindow() { DispatchQueue.main.async { [weak self] in if let self, onSquare == nil { window?.makeFirstResponder(self) } } } // the arrow keys work at once
    private var at: [AnyHashable] = [], look: [AnyHashable] = []
    /// Draws again only when something on the board has changed; a piece in the hand stays there while an engine reports.
    func update() {
        let d = UserDefaults.standard, a: [AnyHashable] = [position, turned, canMove, frozen]
        let l: [AnyHashable] = [last, coordinates, showLast, squares.flatMap { [$0.color, $0.square] }, arrows.flatMap { [$0.color, $0.from, $0.to] }, hints, badge.map { [$0.kind.rawValue, $0.square] }, d.string(forKey: "board"), d.string(forKey: "pieces")]
        if a != at { at = a; selected = nil; drag = nil; targets = []; setAccessibilityLabel(spoken) } else if l == look { return }
        look = l; needsDisplay = true
    }
    private var spoken: String {
        let names = ["", "king", "queen", "knight", "bishop", "rook", "pawn"]
        return "Chess board. " + (0..<64).filter { position.board[$0] > 0 }.map { "\(position.board[$0] > 8 ? "Black" : "White") \(names[Int(position.board[$0]) & 7]) \(squareName($0))" }.joined(separator: ", ")
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }

    override func draw(_ dirty: NSRect) {
        let c = NSGraphicsContext.current!.cgContext, t = theme(), cell = side / 8
        let all = CGRect(origin: origin, size: CGSize(width: side, height: side)), f = frame_, rim = all.insetBy(dx: -f, dy: -f)
        c.saveGState()
        c.addPath(CGPath(roundedRect: rim, cornerWidth: 4, cornerHeight: 4, transform: nil)); c.clip()
        c.draw(Wood.image(0x5c1f18), in: CGRect(x: rim.minX, y: rim.minY, width: 512, height: 512), byTiling: true)
        c.restoreGState()
        c.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor); c.setLineWidth(1.5); c.stroke(all.insetBy(dx: -0.75, dy: -0.75))
        for s in 0..<64 {
            let r = rect(s), dark = (s / 8 + s % 8) % 2 == 0
            if let w = t.wood {
                // Each square shows its own part of the plank.
                let i = Wood.image(dark ? w.dark : w.light), part = CGRect(x: s * 37 % 300, y: s * 83 % 300, width: 200, height: 200)
                c.draw(i.cropping(to: part)!, in: r)
            } else { c.setFillColor((dark ? t.dark : t.light).cgColor); c.fill(r) }
            if s == selected { c.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.4).cgColor); c.fill(r) }
        }
        for m in squares { c.setFillColor(markColor(m.color).withAlphaComponent(0.55).cgColor); c.fill(rect(m.square)) }
        if coordinates {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(8, f * 0.58), weight: .semibold), .foregroundColor: NSColor(hex: 0xf3e9dc)]
            for i in 0..<8 {
                let l = "\(Character(UnicodeScalar(UInt8(65 + (turned ? 7 - i : i)))))" as NSString, n = "\(turned ? 8 - i : i + 1)" as NSString
                let ls = l.size(withAttributes: a), ns = n.size(withAttributes: a), m = (CGFloat(i) + 0.5) * cell
                for y in [all.minY - f / 2, all.maxY + f / 2] { l.draw(at: CGPoint(x: origin.x + m - ls.width / 2, y: y - ls.height / 2), withAttributes: a) }
                for x in [all.minX - f / 2, all.maxX + f / 2] { n.draw(at: CGPoint(x: x - ns.width / 2, y: origin.y + m - ns.height / 2), withAttributes: a) }
            }
        }
        let position = frozen ?? position, drag = frozen == nil ? drag : nil
        for s in 0..<64 where drag?.from != s { Pieces.draw(Int(position.board[s]), in: rect(s), c) }
        for s in frozen == nil ? targets : [] {
            c.setFillColor(NSColor.black.withAlphaComponent(0.22).cgColor)
            let r = rect(s)
            if position.board[s] == 0 { c.fillEllipse(in: r.insetBy(dx: cell * 0.36, dy: cell * 0.36)) }
            else { c.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor); c.setLineWidth(cell * 0.07); c.strokeEllipse(in: r.insetBy(dx: cell * 0.06, dy: cell * 0.06)) }
        }
        if showLast, frozen == nil, let l = last, !l.isNull { arrow(c, Int(l.from), Int(l.to), NSColor(hex: 0xc62828)) }
        for (m, hue) in zip(hints, [NSColor.systemBlue, .systemOrange]).reversed() { arrow(c, Int(m.from), Int(m.to), hue) }
        for a in arrows { arrow(c, a.from, a.to, markColor(a.color)) }
        if let b = badge, frozen == nil {
            // In the square's upper outer corner, kept on the board.
            let d = cell * 0.4, r = rect(b.square), o = CGRect(x: min(r.maxX - d * 0.65, all.maxX - d), y: isFlipped ? max(r.minY - d * 0.35, all.minY) : min(r.maxY - d * 0.65, all.maxY - d), width: d, height: d)
            let hue = b.kind.hue, tile = CGPath(roundedRect: o, cornerWidth: d * 0.3, cornerHeight: d * 0.3, transform: nil)
            c.setFillColor(.white); c.addPath(tile); c.fillPath(); c.setStrokeColor(hue.cgColor); c.setLineWidth(d * 0.07); c.addPath(tile); c.strokePath()
            if let n = b.kind.icon, let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: d * (b.kind == .good ? 0.26 : 0.5), weight: .bold).applying(.init(paletteColors: [hue]))) {
                i.draw(in: CGRect(x: o.midX - i.size.width / 2, y: o.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                let t = NSAttributedString(string: b.kind.mark, attributes: [.font: NSFont.systemFont(ofSize: d * 0.6, weight: .heavy), .foregroundColor: hue]), z = t.size()
                t.draw(at: CGPoint(x: o.midX - z.width / 2, y: o.midY - z.height / 2))
            }
        }
        if let m = marking, m.from != m.to { arrow(c, m.from, m.to, .systemGreen) }
        if let d = drag { Pieces.draw(Int(position.board[d.from]), in: CGRect(x: d.at.x - cell * 0.55, y: d.at.y - cell * 0.55, width: cell * 1.1, height: cell * 1.1), c) }
    }
    private func arrow(_ c: CGContext, _ f: Int, _ t: Int, _ color: NSColor) {
        guard f != t else { return }
        let a = CGPoint(x: rect(f).midX, y: rect(f).midY), b = CGPoint(x: rect(t).midX, y: rect(t).midY), w = side / 8
        let ang = atan2(b.y - a.y, b.x - a.x), len = hypot(b.x - a.x, b.y - a.y), h = w * 0.36
        var m = CGAffineTransform(translationX: a.x, y: a.y).rotated(by: ang)
        let p = CGMutablePath()
        p.addLines(between: [CGPoint(x: w * 0.2, y: w * 0.08), CGPoint(x: len - h, y: w * 0.08), CGPoint(x: len - h, y: w * 0.21), CGPoint(x: len, y: 0), CGPoint(x: len - h, y: -w * 0.21), CGPoint(x: len - h, y: -w * 0.08), CGPoint(x: w * 0.2, y: -w * 0.08)], transform: m)
        p.closeSubpath(); m = .identity
        c.addPath(p); c.setFillColor(color.withAlphaComponent(0.78).cgColor); c.fillPath()
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let s = square(e) else { return }
        if let onSquare { return onSquare(s, false) }
        guard canMove else { return }
        if let f = selected, targets.contains(s) { targets = []; selected = nil; onMove(f, s); return }
        let p = position.board[s]
        if p > 0, (p > 8) == position.black {
            selected = s; targets = Set(position.legalMoves(from: s).map { Int($0.to) }); drag = (s, convert(e.locationInWindow, from: nil))
        } else { selected = nil; targets = [] }
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) { if drag != nil { drag!.at = convert(e.locationInWindow, from: nil); needsDisplay = true } }
    override func mouseUp(with e: NSEvent) {
        guard let d = drag else { return }
        drag = nil; needsDisplay = true
        if let s = square(e), s != d.from { selected = nil; targets = []; onMove(d.from, s) }
    }
    override func rightMouseDown(with e: NSEvent) { if let s = square(e) { if let onSquare { onSquare(s, true) } else { marking = (s, s) } } }
    override func rightMouseDragged(with e: NSEvent) { if let s = square(e), marking != nil { marking!.to = s; needsDisplay = true } }
    override func rightMouseUp(with e: NSEvent) {
        guard let m = marking else { return }
        marking = nil; needsDisplay = true
        onMark(m.from, m.to, e.modifierFlags.contains(.shift) ? 4 : e.modifierFlags.contains(.option) ? 3 : 2)
    }
    override func scrollWheel(with e: NSEvent) {
        guard e.momentumPhase.isEmpty else { return }
        wheel += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 24 : e.scrollingDeltaY
        if abs(wheel) >= 1 { onScroll(wheel > 0 ? -1 : 1); wheel = 0 }
    }
}

struct BoardView: NSViewRepresentable {
    @Bindable var session: Session
    @AppStorage("board") var theme = "Wood"
    @AppStorage("pieces") var pieces = "Classic"
    @AppStorage("coordinates") var coordinates = true
    @AppStorage("showLast") var showLast = true
    func makeNSView(context: Context) -> BoardNSView { BoardNSView() }
    func updateNSView(_ v: BoardNSView, context: Context) {
        let s = session, n = s.game.nodes[s.node]
        v.position = s.position; v.turned = s.flipped; v.last = s.node > 0 ? n.move : nil; v.coordinates = coordinates; v.showLast = showLast; v.frozen = s.frozen
        v.squares = []; v.arrows = []; v.badge = nil; v.hints = Array(s.bestMoves)
        if s.owner?.tab == "Review", let r = s.reviewed, let i = s.reviewIndex { v.badge = (r.entries[i].kind, Int(r.entries[i].move.to)) }
        for a in n.notes { if case .squares(let l) = a { v.squares += l }; if case .arrows(let l) = a { v.arrows += l } }
        v.onMove = { s.drop($0, $1) }; v.onMark = { s.mark($0, $1, color: $2) }; v.onScroll = { $0 > 0 ? s.forward() : s.back() }
        v.onKey = { boardKey($0, s) }
        _ = (theme, pieces)
        v.update()
    }
}

/// The same position in space; drag to turn it.
struct Board3D: NSViewRepresentable {
    @Bindable var session: Session
    @AppStorage("board") var name = "Wood"
    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(), s = SCNScene(), cam = SCNNode(), key = SCNNode(), fill = SCNNode()
        v.scene = s; v.allowsCameraControl = true; v.backgroundColor = .clear; v.antialiasingMode = .multisampling4X; v.rendersContinuously = false
        cam.name = "camera"; cam.camera = SCNCamera(); cam.camera!.fieldOfView = 42; cam.camera!.projectionDirection = .horizontal; s.rootNode.addChildNode(cam); v.pointOfView = cam
        key.light = SCNLight(); key.light!.type = .directional; key.light!.castsShadow = true; key.light!.shadowRadius = 6; key.light!.shadowColor = NSColor.black.withAlphaComponent(0.4); key.light!.intensity = 850
        key.position = SCNVector3(4, 12, 6); key.look(at: SCNVector3(0, 0, 0)); s.rootNode.addChildNode(key)
        fill.light = SCNLight(); fill.light!.type = .ambient; fill.light!.intensity = 450; s.rootNode.addChildNode(fill)
        return v
    }
    func updateNSView(_ v: SCNView, context: Context) {
        let root = v.scene!.rootNode, t = theme()
        let key = "\(session.position.hashValue)\(session.flipped)\(name)"
        guard root.name != key else { return }
        root.name = key; root.childNode(withName: "all", recursively: false)?.removeFromParentNode()
        let cam = root.childNode(withName: "camera", recursively: false)!
        cam.position = SCNVector3(0, 12.2, session.flipped ? -9.6 : 9.6); cam.look(at: SCNVector3(0, 0, session.flipped ? -0.2 : 0.2))
        v.pointOfView = cam
        let all = SCNNode(); all.name = "all"
        func mat(_ c: NSColor, _ rough: CGFloat) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = c; m.roughness.contents = rough; return m }
        let frame = SCNBox(width: 8.7, height: 0.3, length: 8.7, chamferRadius: 0.12); frame.materials = [mat(t.dark.blended(withFraction: 0.55, of: .black)!, 0.5)]
        let fn = SCNNode(geometry: frame); fn.position.y = -0.26; all.addChildNode(fn)
        let boxes = [t.dark, t.light].map { c in let b = SCNBox(width: 1, height: 0.2, length: 1, chamferRadius: 0); b.materials = [mat(c, 0.45)]; return b }
        let tone = [mat(NSColor(hex: 0xf4efe2), 0.35), mat(NSColor(hex: 0x2b2e33), 0.35)]
        var shapes: [Int: SCNGeometry] = [:]
        for s in 0..<64 {
            let x = CGFloat(s / 8) - 3.5, z = 3.5 - CGFloat(s % 8)
            let b = SCNNode(geometry: boxes[(s / 8 + s % 8) % 2]); b.position = SCNVector3(x, -0.1, z); all.addChildNode(b)
            let p = Int(session.position.board[s])
            guard p > 0 else { continue }
            if shapes[p] == nil {
                let path = NSBezierPath(cgPath: Pieces.body(p & 7)); path.windingRule = .nonZero; path.flatness = 0.004
                let g = SCNShape(path: path, extrusionDepth: 0.22); g.chamferRadius = 0.05; g.materials = [tone[p > 8 ? 1 : 0]]
                shapes[p] = g
            }
            let n = SCNNode(geometry: shapes[p]); n.scale = SCNVector3(1.15, 1.35, 1.15); n.position = SCNVector3(x - 0.575, -0.13, z)
            all.addChildNode(n)
        }
        root.addChildNode(all)
    }
}
