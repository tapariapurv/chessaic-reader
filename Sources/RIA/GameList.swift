import AppKit
import CBCore
import SwiftUI
import UniformTypeIdentifiers

/// The game list. NSTableView reads only the rows on screen, so size does not matter.
struct GameList: NSViewRepresentable {
    @Bindable var model: DatabaseModel
    var current: Int?
    var size = 13.0
    var open: (Int) -> Void
    var select: ([Int]) -> Void = { _ in }
    static let columns: [(String, CGFloat)] = [("Number", 52), ("White", 170), ("White Elo", 68), ("Black", 170), ("Black Elo", 68), ("Result", 54), ("Moves", 50), ("ECO", 46), ("Event", 210), ("Date", 82), ("VCS", 40), ("Round", 46), ("Medals", 70), ("Annotator", 130)]

    final class Table: NSTableView {
        var enter: () -> Void = {}
        override func keyDown(with e: NSEvent) { if e.keyCode == 36 || e.keyCode == 76 { enter() } else { super.keyDown(with: e) } }
    }
    @MainActor final class Holder: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var model: DatabaseModel?, rows: [Int] = [], open: (Int) -> Void = { _ in }, select: ([Int]) -> Void = { _ in }, current: Int?, size = 13.0
        weak var table: NSTableView?
        func numberOfRows(in t: NSTableView) -> Int { rows.count }
        func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
            let id = c!.identifier
            let v = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
                let v = NSTableCellView(), f = NSTextField(labelWithString: "")
                f.lineBreakMode = .byTruncatingTail; f.translatesAutoresizingMaskIntoConstraints = false
                if ["Number", "White Elo", "Black Elo", "Moves", "Round"].contains(id.rawValue) { f.alignment = .right }
                v.addSubview(f); v.textField = f; v.identifier = id
                NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2), f.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -2), f.centerYAnchor.constraint(equalTo: v.centerYAnchor)])
                return v
            }()
            guard let model, rows.indices.contains(row) else { return v }
            let h = model.db.header(rows[row])
            v.textField!.stringValue = cell(h, id.rawValue)
            let name = id.rawValue == "White" || id.rawValue == "Black"
            v.textField!.font = id.rawValue == "Event" ? NSFontManager.shared.convert(.systemFont(ofSize: size), toHaveTrait: .italicFontMask) : .monospacedDigitSystemFont(ofSize: size, weight: name ? .semibold : .regular)
            v.textField!.textColor = id.rawValue == "Medals" ? .systemYellow : rows[row] == current ? .controlAccentColor : h.isDeleted ? .tertiaryLabelColor : name ? .labelColor : .secondaryLabelColor
            v.toolTip = id.rawValue == "Medals" ? medalList(h.medals).joined(separator: ", ") : nil
            return v
        }
        func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            if let s = t.sortDescriptors.first { model?.sort = (s.key!, s.ascending) }
        }
        func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard let g = try? model?.db.game(rows[row]) else { return nil }
            let i = NSPasteboardItem(); i.setString(PGN.write(g), forType: .string); return i
        }
        func tableViewSelectionDidChange(_ n: Notification) { select(table?.selectedRowIndexes.filter { rows.indices.contains($0) }.map { rows[$0] } ?? []) }
        @objc func double() { if let t = table, rows.indices.contains(t.clickedRow) { open(rows[t.clickedRow]) } }
        func enter() { if let t = table, rows.indices.contains(t.selectedRow) { open(rows[t.selectedRow]) } }

        private var picked: [Int] {
            guard let t = table else { return [] }
            let s = t.clickedRow >= 0 && !t.selectedRowIndexes.contains(t.clickedRow) ? IndexSet(integer: t.clickedRow) : t.selectedRowIndexes
            return s.filter { rows.indices.contains($0) }.map { rows[$0] }
        }
        func menuNeedsUpdate(_ m: NSMenu) {
            m.removeAllItems()
            guard !picked.isEmpty else { return }
            func add(_ t: String, _ a: Selector) { let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; m.addItem(i) }
            add("Open", #selector(openPicked)); m.addItem(.separator())
            add("Copy to Clip Database", #selector(clip)); add("Copy to My Games", #selector(mine)); add("Copy as PGN", #selector(copyText))
            let other = Library.shared.writable.dropFirst(2)
            if !other.isEmpty {
                let i = NSMenuItem(title: "Copy to Database", action: nil, keyEquivalent: ""), sub = NSMenu(); i.submenu = sub; m.addItem(i)
                for u in other { let x = NSMenuItem(title: u.deletingPathExtension().lastPathComponent, action: #selector(copyOver), keyEquivalent: ""); x.target = self; x.representedObject = u; sub.addItem(x) }
            }
            add("Export PGN…", #selector(export)); m.addItem(.separator())
            if picked.count > 1 { add("Merge into One Game", #selector(merge)) }
            add("Add Openings to White Repertoire", #selector(whiteLines)); add("Add Openings to Black Repertoire", #selector(blackLines))
            if picked.count == 1, let h = model?.db.header(picked[0]), !h.isText {
                for n in [h.white, h.black] where !n.isEmpty { let i = NSMenuItem(title: "Report on \(n)", action: #selector(player), keyEquivalent: ""); i.target = self; i.representedObject = n; m.addItem(i) }
            }
            if model?.db is PGNDatabase { m.addItem(.separator()); add("Delete…", #selector(remove)) }
        }
        private func games() -> [Game] { guard let db = model?.db else { return [] }; return picked.compactMap { try? db.game($0) } }
        private func add(to u: URL) { Library.shared.copy(games(), to: u) }
        @objc private func copyOver(_ i: NSMenuItem) { if let u = i.representedObject as? URL { add(to: u) } }
        /// The first twelve moves of each game.
        @objc private func whiteLines() { Repertoires.add(games(), black: false, plies: 24) }
        @objc private func blackLines() { Repertoires.add(games(), black: true, plies: 24) }
        @objc private func merge() { if let g = Game.merged(games()) { Go.board(g) } else { Library.shared.error = "These games start from different positions." } }
        @objc private func player(_ i: NSMenuItem) { if let u = model?.id, let n = i.representedObject as? String { Go.report(.player(db: u, name: n)) } }
        @objc private func openPicked() { if let i = picked.first { open(i) } }
        @objc private func clip() { add(to: Library.clip) }
        @objc private func mine() { add(to: Library.myGames) }
        @objc private func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(games().map(PGN.write).joined(separator: "\n"), forType: .string) }
        @objc private func export() { savePanel(games().map(PGN.write).joined(separator: "\n"), name: "\(model?.title ?? "Games").pgn") }
        @objc private func remove() {
            guard let p = model?.db as? PGNDatabase else { return }
            let l = picked, a = NSAlert()
            a.messageText = l.count == 1 ? "Delete this game?" : "Delete \(l.count) games?"
            a.informativeText = "They are removed from “\(p.name)”. You can’t undo this."
            a.addButton(withTitle: "Delete").hasDestructiveAction = true; a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            do { try p.delete(Set(l)) } catch { Library.shared.error = error.localizedDescription }
            model?.reload()
        }
    }
    func makeCoordinator() -> Holder { Holder() }
    func makeNSView(context: Context) -> NSScrollView {
        let t = Table(), h = context.coordinator
        for (n, w) in Self.columns {
            let c = NSTableColumn(identifier: .init(n)); c.width = w; c.minWidth = 36
            c.title = ["White Elo": "Elo W", "Black Elo": "Elo B", "Event": "Tournament"][n] ?? n
            c.sortDescriptorPrototype = NSSortDescriptor(key: n, ascending: !["Date", "White Elo", "Black Elo"].contains(n)); t.addTableColumn(c)
        }
        t.dataSource = h; t.delegate = h; t.target = h; t.doubleAction = #selector(Holder.double); t.rowHeight = 20
        t.usesAlternatingRowBackgroundColors = true; t.allowsMultipleSelection = true; t.style = .fullWidth; t.columnAutoresizingStyle = .noColumnAutoresizing
        t.autosaveName = "games2"; t.autosaveTableColumns = true
        t.enter = { h.enter() }; h.table = t
        let m = NSMenu(); m.delegate = h; t.menu = m
        let s = NSScrollView(); s.documentView = t; s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let h = context.coordinator, t = s.documentView as! NSTableView
        h.open = open; h.select = select
        if h.size != size { h.size = size; t.rowHeight = size + 8; t.reloadData() }
        if h.model !== model || h.rows != model.rows { h.model = model; h.rows = model.rows; t.reloadData() }
        if h.current != current {
            h.current = current; t.reloadData()
            if let c = current, let r = h.rows.firstIndex(of: c) { t.selectRowIndexes([r], byExtendingSelection: false); t.scrollRowToVisible(r) }
        }
    }
}

@MainActor func savePanel(_ text: String, name: String, type: UTType? = nil) {
    let p = NSSavePanel(); p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
    if let type { p.allowedContentTypes = [type] }
    guard p.runModal() == .OK, let u = p.url else { return }
    do { try text.write(to: u, atomically: true, encoding: .utf8) } catch { Library.shared.error = error.localizedDescription }
}
