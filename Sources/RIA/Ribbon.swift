import AppKit
import SwiftUI

// The window parts: title strip, ribbon, panes, status bar. The structure of a Windows ribbon program in Mac clothes.

extension Color {
    init(light: Int, dark: Int) { self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }) }
    static let cbRibbon = Color(light: 0xffffff, dark: 0x2b2c2f)
    static let cbLine = Color(light: 0xe0e2e6, dark: 0x3d3f43)
    static let cbPaper = Color(light: 0xffffff, dark: 0x1e1f21)
}

struct Act: Identifiable {
    let id: String, icon: String, tint: Color, on: Bool, lit: Bool, run: () -> Void
    init(_ t: String, _ i: String, _ c: Color = .cbIcon, on: Bool = true, lit: Bool = false, _ r: @escaping () -> Void) { id = t; icon = i; tint = c; self.on = on; self.lit = lit; run = r }
}
extension Color {
    static let cbIcon = Color(light: 0x3c6fb4, dark: 0x8db4ea), cbRed = Color(light: 0xc0392b, dark: 0xf0776a), cbGreen = Color(light: 0x3b8a3e, dark: 0x7cc97f), cbGold = Color(light: 0xb7791f, dark: 0xe7b45a), cbGrey = Color(light: 0x5f6670, dark: 0xb4bac3)
}

struct RibbonStyle: ButtonStyle {
    var lit: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.opacity(enabled ? 1 : 0.38).contentShape(.rect)
            .background((c.isPressed ? Color.cbIcon.opacity(0.34) : over && enabled ? Color.cbIcon.opacity(0.18) : lit ? Color.cbIcon.opacity(0.24) : .clear), in: .rect(cornerRadius: 6)).onHover { over = $0 }
    }
}
private struct BigFace: View {
    let title: String, icon: String, tint: Color; var drop = false
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 22)).symbolRenderingMode(.hierarchical).foregroundStyle(tint).frame(height: 30)
            Text(title).font(.system(size: 11)).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            if drop { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary).padding(.top, -10) }
        }.frame(minWidth: 50, maxWidth: 78).padding(.horizontal, 3).padding(.top, 4)
    }
}
struct Big: View {
    let a: Act
    init(_ a: Act) { self.a = a }
    var body: some View { Button(action: a.run) { BigFace(title: a.id, icon: a.icon, tint: a.tint) }.buttonStyle(RibbonStyle(lit: a.lit)).disabled(!a.on).help(a.id).accessibilityLabel(a.id) }
}
struct BigMenu<C: View>: View {
    let title: String, icon: String, tint: Color; @ViewBuilder var items: C
    var body: some View { Menu { items } label: { BigFace(title: title, icon: icon, tint: tint, drop: true) }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RibbonStyle(lit: false)).fixedSize().help(title) }
}
/// Up to three small buttons on top of each other.
struct Small: View {
    let acts: [Act]
    init(_ a: Act...) { acts = a }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(acts) { a in
                Button(action: a.run) {
                    HStack(spacing: 6) { Image(systemName: a.icon).font(.system(size: 12)).symbolRenderingMode(.hierarchical).foregroundStyle(a.tint).frame(width: 18); Text(a.id).font(.system(size: 11)).lineLimit(1).fixedSize() }.padding(.horizontal, 5).frame(height: 21)
                }.buttonStyle(RibbonStyle(lit: a.lit)).disabled(!a.on).help(a.id)
            }
        }.frame(maxHeight: .infinity, alignment: .top).padding(.top, 4)
    }
}
struct Group_<C: View>: View {
    let title: String; @ViewBuilder var items: C
    init(_ t: String, @ViewBuilder _ i: () -> C) { title = t; items = i() }
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 2) { items }.frame(height: 72)
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary).frame(height: 16)
            }.padding(.horizontal, 6)
            Rectangle().fill(Color.cbLine).frame(width: 1).padding(.vertical, 6)
        }
    }
}

/// Switches stacked on top of each other.
struct Switches<C: View>: View {
    @ViewBuilder var items: C
    var body: some View { VStack(alignment: .trailing, spacing: 5) { items }.toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).lineLimit(1).fixedSize().padding(.horizontal, 5).padding(.top, 6) }
}

/// Title strip, tabs and the open ribbon tab. A click on the open tab folds the ribbon away.
struct Ribbon<Q: View, F: View, C: View>: View {
    let title: String, tabs: [String]
    @Binding var tab: String
    @Binding var folded: Bool
    var board: WindowState? = nil
    @AppStorage("simple") private var simple = false
    @ViewBuilder var quick: Q
    @ViewBuilder var file: F
    @ViewBuilder var content: C
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var line
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(active ? .primary : .secondary).lineLimit(1).truncationMode(.middle).padding(.horizontal, 230)
                HStack(spacing: 2) { Spacer(); HStack(spacing: 0) { quick }.padding(.horizontal, 4).frame(height: 28).glassEffect(.regular, in: .capsule) }.padding(.trailing, 12)
            }.frame(height: 46).frame(maxWidth: .infinity).contentShape(.rect).gesture(WindowDragGesture()).navigationTitle(title)
            if simple { SimpleBar(board: board) } else { HStack(spacing: 2) {
                Menu { file } label: { Text("File").font(.system(size: 13)).padding(.horizontal, 11).frame(height: 26).contentShape(.rect) }.menuStyle(.button).buttonStyle(RibbonStyle(lit: false)).menuIndicator(.hidden).fixedSize().tour("File")
                ForEach(tabs, id: \.self) { t in
                    let on = t == tab && !folded
                    Button { if t == tab { withAnimation(still ? nil : .snappy(duration: 0.22, extraBounce: 0)) { folded.toggle() } } else { withAnimation(still ? nil : .snappy(duration: 0.16, extraBounce: 0)) { tab = t; folded = false } } } label: {
                        Text(t).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color.accentColor : .primary).padding(.horizontal, 11).frame(height: 26)
                            .overlay(alignment: .bottom) { if on { Capsule().fill(Color.accentColor).frame(height: 2.5).padding(.horizontal, 11).matchedGeometryEffect(id: "line", in: line) } }.contentShape(.rect)
                    }.buttonStyle(RibbonStyle(lit: false)).accessibilityAddTraits(on ? .isSelected : []).help(t == tab ? "Click to fold or unfold the ribbon" : t).tour(t)
                }
                Spacer(minLength: 8)
                SearchPill()
                Button { simple = true } label: { Text("Simple").font(.system(size: 13)).padding(.horizontal, 9).frame(height: 26).contentShape(.rect) }.buttonStyle(RibbonStyle(lit: false)).fixedSize().help("Only Play, Review, Openings and My Games").tour("Simple")
                HelpButton()
            }.padding(.horizontal, 10).padding(.bottom, 6) }
            if !folded && !simple {
                ScrollView(.horizontal) { HStack(spacing: 0) { content }.transaction { $0.animation = nil } }.scrollIndicators(.never).frame(height: 94).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cbRibbon, in: .rect(cornerRadius: 14)).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.cbLine) }
                    .padding(.horizontal, 8).padding(.bottom, 8).transition(.move(edge: .top).combined(with: .opacity))
            }
        }.clipped()
    }
}
struct Quick: View {
    let a: Act
    init(_ a: Act) { self.a = a }
    var body: some View { Button(action: a.run) { Image(systemName: a.icon).font(.system(size: 13)).frame(width: 26, height: 24).contentShape(.rect) }.buttonStyle(RibbonStyle(lit: a.lit)).disabled(!a.on).help(a.id).accessibilityLabel(a.id) }
}
private struct HelpButton: View {
    @State private var show = false
    var body: some View {
        Button { show = true } label: { Image(systemName: "questionmark.circle").foregroundStyle(.secondary).frame(width: 30, height: 26).contentShape(.rect) }.buttonStyle(.plain).help("Keyboard shortcuts")
            .popover(isPresented: $show, arrowEdge: .bottom) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                    ForEach([("← →", "Play through the moves"), ("↑ ↓", "Five moves back, on"), ("Home  End", "Start, end of the game"), ("*", "Replay"), ("F10   Ctrl-F10", "Next, previous game"), ("Ctrl-F", "Flip board"), ("Ctrl-G", "Go to move number"), ("Ctrl-A   Ctrl-Shift-A", "Text after, before move"), ("!   ?", "Good move, mistake"), ("Ctrl-Y", "Delete variation"), ("Ctrl-Shift-Y", "Delete all variations and commentary"), ("[   ]", "Cut previous, remaining moves"), ("T", "Take back and enter a variation"), ("Ctrl-S   Ctrl-R", "Save, replace"), ("+   −", "More, fewer engine lines"), ("Alt-F2", "Start or stop the engine"), ("Tab", "Next notation tab")], id: \.0) { k, t in
                        GridRow { Text(k).font(.system(size: 12, weight: .semibold)); Text(t).font(.system(size: 12)) }
                    }
                }.padding(16)
            }
    }
}

struct PaneHeader<M: View>: View {
    let title: String; var close: (() -> Void)?; var handle: PaneHandle?; @ViewBuilder var menu: M
    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1); Spacer(); handle
            Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 20, height: 20).contentShape(.rect) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("\(title) options")
            if let close { Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20).contentShape(.rect) }.buttonStyle(.plain).help("Close").accessibilityLabel("Close \(title)") }
        }.padding(.leading, 8).padding(.trailing, 4).frame(height: 26).background(Color.cbRibbon).overlay(alignment: .bottom) { Color.cbLine.frame(height: 1) }
    }
}
struct TabRow: View {
    let tabs: [String]; @Binding var tab: String
    var body: some View {
        ScrollViewReader { r in ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(tabs, id: \.self) { t in
                    Button { tab = t } label: { Text(t).font(.system(size: 12, weight: t == tab ? .semibold : .regular)).foregroundStyle(t == tab ? Color.accentColor : .primary).padding(.horizontal, 10).frame(height: 22).background(t == tab ? Color.accentColor.opacity(0.14) : .clear, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).accessibilityAddTraits(t == tab ? .isSelected : [])
                }
            }.padding(.horizontal, 6)
        }.scrollIndicators(.never).onChange(of: tab, initial: true) { r.scrollTo(tab) } }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 30).background(Color.cbRibbon).overlay(alignment: .bottom) { Color.cbLine.frame(height: 1) }
    }
}
struct StatusBar<C: View>: View {
    @ViewBuilder var items: C
    var body: some View { HStack(spacing: 14) { items }.font(.system(size: 11)).lineLimit(1).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary).frame(height: 24) }
}

/// Two parts with a divider whose place the layout buttons can set.
struct Split<A: View, B: View>: View {
    let across: Bool
    @Binding var at: Double
    @ViewBuilder var a: A
    @ViewBuilder var b: B
    var body: some View {
        GeometryReader { g in
            let all = max(1, (across ? g.size.width : g.size.height) - 5), one = all * min(max(at, 0.12), 0.88)
            let l = across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            l {
                a.frame(width: across ? one : nil, height: across ? nil : one).clipped()
                Color.cbLine.frame(width: across ? 5 : nil, height: across ? nil : 5).contentShape(.rect).pointerStyle(across ? .columnResize : .rowResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split")).onChanged { at = min(max((across ? $0.location.x : $0.location.y) / all, 0.12), 0.88) })
                b.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }.coordinateSpace(.named("split"))
        }
    }
}

/// Wood drawn from noise: long wavy growth rings with fine pores.
@MainActor enum Wood {
    private static var cache: [Int: CGImage] = [:]
    static func image(_ hex: Int) -> CGImage {
        if let i = cache[hex] { return i }
        let w = 512, h = 512, r = Double(hex >> 16 & 255), g = Double(hex >> 8 & 255), b = Double(hex & 255)
        var px = [UInt8](repeating: 255, count: w * h * 4), seed = UInt32(truncatingIfNeeded: hex) | 1
        var pore = (0..<h).map { _ in 0.0 }
        for y in 0..<h { seed = seed &* 1664525 &+ 1013904223; pore[y] = Double(seed >> 16 & 255) / 255 - 0.5 }
        // Whole periods across the tile, so that its edges meet.
        for y in 0..<h { for x in 0..<w {
            let u = Double(x) / Double(w) * 2 * .pi, v = Double(y) / Double(h) * 2 * .pi
            let ring = sin(v * 9 + 1.6 * sin(u) + 0.7 * sin(u * 2 + v * 2)), fine = sin(v * 41 + 2.2 * sin(u + 1) + sin(v * 3))
            let k = 1 + 0.075 * ring + 0.035 * fine + 0.07 * pore[(y + Int(2 * sin(u * 2)) + h) % h], o = (y * w + x) * 4
            px[o] = UInt8(min(max(r * k, 0), 255)); px[o + 1] = UInt8(min(max(g * k, 0), 255)); px[o + 2] = UInt8(min(max(b * k, 0), 255))
        } }
        let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        cache[hex] = i; return i
    }
    /// The table the board lies on.
    static var table: some View { Image(decorative: image(0x4a2f20), scale: 1).resizable(resizingMode: .tile) }
}
