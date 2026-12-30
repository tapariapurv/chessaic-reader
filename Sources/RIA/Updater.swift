import AppKit
import CryptoKit

/// Looks for a newer release on GitHub, and puts it in the place of this one when the user agrees.
@MainActor enum Updater {
    private struct Release: Decodable { let tag_name: String, html_url: URL, assets: [Asset] }
    private struct Asset: Decodable { let name: String, browser_download_url: URL, size: Int, digest: String? }
    private struct Problem: LocalizedError { let errorDescription: String? }
    private static var busy = false
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Once a day, silent unless there is something new.
    static func daily() async {
        let d = UserDefaults.standard
        guard d.bool(forKey: "autoUpdate"), Date.now.timeIntervalSince1970 - d.double(forKey: "updateCheck") > 86400 else { return }
        await check(quiet: true)
    }
    static func check(quiet: Bool = false) async {
        guard !busy else { return }; var quiet = quiet; busy = true; defer { busy = false }
        var page = URL(string: "https://github.com/tapariapurv/chessaic-reader/releases/latest")!
        do {
            let (d, r) = try await URLSession.shared.data(from: URL(string: "https://api.github.com/repos/tapariapurv/chessaic-reader/releases/latest")!)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(errorDescription: "The update server did not answer. Try again later.") }
            let new = try JSONDecoder().decode(Release.self, from: d), v = String(new.tag_name.drop { $0 == "v" })
            page = new.html_url
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "updateCheck")
            guard version.compare(v, options: .numeric) == .orderedAscending else {
                if !quiet { _ = ask("You have the newest version", "ChessAic Reader \(version)", ["OK"]) }
                return
            }
            switch ask("ChessAic Reader \(v) is available", "You have \(version). The app closes, updates and opens again. Your games stay as they are.", ["Install and Reopen", "Later", "What’s New"]) {
            case .alertFirstButtonReturn: quiet = false; try await install(new, v)
            case .alertThirdButtonReturn: NSWorkspace.shared.open(page)
            default: break
            }
        } catch {
            if !quiet, ask("The update did not work", error.localizedDescription, ["Open Download Page", "Cancel"]) == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
        }
    }
    private static func ask(_ t: String, _ s: String, _ b: [String]) -> NSApplication.ModalResponse {
        let a = NSAlert(); a.messageText = t; a.informativeText = s; b.forEach { a.addButton(withTitle: $0) }; return a.runModal()
    }
    private static func install(_ r: Release, _ v: String) async throws {
        guard let a = r.assets.first(where: { $0.name == "ChessAic-Reader.dmg" }), let sum = a.digest, sum.hasPrefix("sha256:") else { throw Problem(errorDescription: "This release has no download for the Mac.") }
        let (file, _) = try await URLSession.shared.download(from: a.browser_download_url)
        let app = Bundle.main.bundleURL, id = Bundle.main.bundleIdentifier, fm = FileManager.default
        defer { try? fm.removeItem(at: file) }
        try await Task.detached {
            let d = try Data(contentsOf: file, options: .mappedIfSafe)
            guard d.count == a.size, "sha256:" + SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == sum else { throw Problem(errorDescription: "The download was damaged. Try again.") }
            let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
            defer { try? fm.removeItem(at: dir) }
            let disk = dir.appendingPathComponent("disk"), new = dir.appendingPathComponent("new.app")
            try fm.createDirectory(at: disk, withIntermediateDirectories: true)
            try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", disk.path, file.path)
            defer { try? run("/usr/bin/hdiutil", "detach", "-force", disk.path) }
            try run("/usr/bin/ditto", disk.appendingPathComponent("ChessAic Reader.app").path, new.path)
            try run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
            guard let i = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist")), i["CFBundleIdentifier"] as? String == id, i["CFBundleShortVersionString"] as? String == v else { throw Problem(errorDescription: "The download is not the expected app.") }
            _ = try fm.replaceItemAt(app, withItemAt: new)
        }.value
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open \"$1\"", "\(getpid())", app.path]
        try p.run(); NSApp.terminate(nil)
    }
    nonisolated private static func run(_ tool: String, _ args: String...) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw Problem(errorDescription: "The update could not be put in place. You can download it yourself.") }
    }
}
