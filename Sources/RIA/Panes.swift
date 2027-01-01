import AVFoundation
import SwiftUI

/// The parts of a board window that can stand left or right of the board or in a window of their own.
enum Pane: String, CaseIterable { case video = "Video", moves = "Notation", engines = "Engines" }
enum PaneSpot: String { case left, right, window }

/// Windows torn off a board window. A torn off window in front still gets the menus of its board.
@MainActor @Observable final class Floats: NSObject, NSWindowDelegate {
    static let shared = Floats()
    private(set) var front: WindowState?
    @ObservationIgnored private var all: [NSWindow: (w: WindowState, pane: Pane)] = [:]
    @ObservationIgnored private var dragging = false

    func open(_ w: WindowState, _ p: Pane, at point: NSPoint?) {
        let n = NSWindow(contentRect: NSRect(x: 0, y: 0, width: p == .video ? 720 : 460, height: p == .video ? 480 : 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        n.isReleasedWhenClosed = false; n.title = w.title(p); n.contentMinSize = NSSize(width: 320, height: 200); n.collectionBehavior = [.fullScreenPrimary]
        n.contentView = NSHostingView(rootView: BoardBody(w: w, only: p))
        let a = NSTitlebarAccessoryViewController(), v = NSHostingView(rootView: FloatButtons(w: w, pane: p)); v.frame.size = v.fittingSize; a.view = v; a.layoutAttribute = .trailing; n.addTitlebarAccessoryViewController(a)
        if !n.setFrameUsingName("Pane " + p.rawValue) { n.center() }
        if let point { n.setFrameTopLeftPoint(NSPoint(x: point.x - 80, y: point.y + 12)) }
        n.setFrameAutosaveName("Pane " + p.rawValue)
        n.level = UserDefaults.standard.bool(forKey: "floatOnTop") ? .floating : .normal
        all[n] = (w, p); n.delegate = self; n.makeKeyAndOrderFront(nil)
    }
    func window(_ w: WindowState, _ p: Pane) -> NSWindow? { all.first { $0.value.w === w && $0.value.pane == p }?.key }
    func owner(_ n: NSWindow?) -> WindowState? { n.flatMap { all[$0]?.w } }
    func drop(_ w: WindowState, _ p: Pane) { if let n = window(w, p) { all[n] = nil; n.delegate = nil; n.contentView = nil; n.close(); if front === w { front = nil } } }
    func drop(_ w: WindowState) { Pane.allCases.forEach { drop(w, $0) } }
    func onTop(_ on: Bool) { UserDefaults.standard.set(on, forKey: "floatOnTop"); all.keys.forEach { $0.level = on ? .floating : .normal } }

    func windowDidBecomeKey(_ n: Notification) { if let w = owner(n.object as? NSWindow) { front = w; Go.front = w } }
    func windowDidResignKey(_ n: Notification) { front = nil }
    /// The red button puts the pane back where it was.
    func windowShouldClose(_ n: NSWindow) -> Bool { if let x = all[n] { x.w.put(x.pane, x.w.docked(x.pane)) }; return false }
    /// Dragged to the left or right edge of its board window, a pane snaps back in there.
    func windowDidMove(_ n: Notification) {
        guard !dragging, let win = n.object as? NSWindow, let x = all[win], !win.inLiveResize, NSEvent.pressedMouseButtons & 1 == 1 else { return }
        dragging = true
        Task {
            while NSEvent.pressedMouseButtons & 1 == 1 { x.w.target = x.w.edge(NSEvent.mouseLocation, 70); try? await Task.sleep(for: .milliseconds(40)) }
            dragging = false
            if let t = x.w.target { x.w.target = nil; x.w.put(x.pane, t) }
        }
    }
}

extension WindowState {
    var away: Bool { small || Floats.shared.window(self, .video)?.isMiniaturized == true }
    func title(_ p: Pane) -> String { p == .video ? session.video?.url.deletingPathExtension().lastPathComponent ?? "Video" : p.rawValue }
    func exists(_ p: Pane) -> Bool { switch p { case .video: session.video != nil; case .moves: notes; case .engines: notes && !session.kibitzers.isEmpty } }
    func place(_ p: Pane) -> PaneSpot { places[p] ?? docked(p) }
    func docked(_ p: Pane) -> PaneSpot { UserDefaults.standard.string(forKey: "pane." + p.rawValue) == "left" ? .left : .right }
    func column(_ at: PaneSpot) -> [Pane] { Pane.allCases.filter { exists($0) && place($0) == at && !($0 == .video && small) } }
    func put(_ p: Pane, _ to: PaneSpot, at point: NSPoint? = nil) {
        if p == .video { small = false }
        if to == .window { guard places[p] != .window else { Floats.shared.window(self, p)?.makeKeyAndOrderFront(nil); return }; places[p] = .window; Floats.shared.open(self, p, at: point) }
        else { places[p] = nil; Floats.shared.drop(self, p); UserDefaults.standard.set(to.rawValue, forKey: "pane." + p.rawValue) }
    }
    /// A torn off window whose content is gone closes.
    func tidy() { for p in Pane.allCases where places[p] == .window { if exists(p) { Floats.shared.window(self, p)?.title = title(p) } else { places[p] = nil; Floats.shared.drop(self, p) } } }
    /// Which side of the board window a point is over, `within` points of its edge.
    func edge(_ m: NSPoint, _ within: CGFloat = .infinity) -> PaneSpot? {
        guard let f = window?.frame, f.contains(m) else { return nil }
        let l = m.x - f.minX, r = f.maxX - m.x; return min(l, r) > within ? nil : l < r ? .left : .right
    }
}

struct PaneChoices: View {
    let w: WindowState, pane: Pane
    var body: some View {
        Button("Snap to the Left", systemImage: "rectangle.lefthalf.filled") { w.put(pane, .left) }
        Button("Snap to the Right", systemImage: "rectangle.righthalf.filled") { w.put(pane, .right) }
        Button("In Its Own Window", systemImage: "macwindow.on.rectangle") { w.put(pane, .window) }
        if pane == .video { Button("Minimize, Keep Playing", systemImage: "arrow.down.right.and.arrow.up.left") { w.put(.video, w.docked(.video)); w.small = true } }
    }
}
/// The handle of a docked pane: drag it to a side, or out of the window; click it for the choices.
struct PaneHandle: View {
    let w: WindowState, pane: Pane
    @State private var choosing = false
    var body: some View {
        if w.place(pane) != .window {
            Image(systemName: "rectangle.3.group").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 24, height: 22).contentShape(.rect).pointerStyle(.grabIdle)
                .gesture(DragGesture(minimumDistance: 5).onChanged { _ in w.target = w.edge(NSEvent.mouseLocation) ?? .window }.onEnded { _ in
                    let m = NSEvent.mouseLocation; w.target = nil; if let s = w.edge(m) { w.put(pane, s) } else { w.put(pane, .window, at: m) }
                }).onTapGesture { choosing = true }
                .popover(isPresented: $choosing, arrowEdge: .bottom) { VStack(alignment: .leading, spacing: 8) { PaneChoices(w: w, pane: pane) }.buttonStyle(.borderless).padding(12) }
                .help("Drag to a side or out of the window, click for more").accessibilityLabel("Move \(pane.rawValue)").accessibilityAddTraits(.isButton).accessibilityAction { choosing = true }
        }
    }
}
private struct FloatButtons: View {
    let w: WindowState, pane: Pane
    @AppStorage("floatOnTop") private var top = false
    var body: some View {
        HStack(spacing: 2) {
            Quick(Act("Snap to the Left of the Board", "rectangle.lefthalf.filled") { w.put(pane, .left) }); Quick(Act("Snap to the Right of the Board", "rectangle.righthalf.filled") { w.put(pane, .right) })
            Quick(Act("Keep in Front", top ? "pin.fill" : "pin", lit: top) { Floats.shared.onTop(!top) })
        }.padding(.horizontal, 6).frame(height: 28)
    }
}
struct ArrangeMenu: View {
    let w: WindowState
    var body: some View {
        ForEach(Pane.allCases, id: \.self) { p in Menu(p.rawValue) { PaneChoices(w: w, pane: p) }.disabled(!w.exists(p)) }
        Divider(); Button("Put Everything Back") { w.layout("Standard") }
    }
}
