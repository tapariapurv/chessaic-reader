import AVFoundation
import CBCore
import SwiftUI

/// Films the speaker and notes what the board shows at every moment, in ChessBase's own format beside the video.
@MainActor @Observable final class Recorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    enum Stage: Equatable { case ready, recording, paused, saving, saved(URL) }
    let db: DatabaseModel
    var stage = Stage.ready
    var problem: String?
    var name = ""
    var camera = UserDefaults.standard.string(forKey: "camera") ?? "" { didSet { UserDefaults.standard.set(camera, forKey: "camera"); connect() } }
    var mic = UserDefaults.standard.string(forKey: "microphone") ?? "" { didSet { UserDefaults.standard.set(mic, forKey: "microphone"); connect() } }
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var mics: [AVCaptureDevice] = []
    @ObservationIgnored nonisolated(unsafe) let capture = AVCaptureSession()
    @ObservationIgnored private let output = AVCaptureMovieFileOutput()
    @ObservationIgnored private var log = SyncLog()
    @ObservationIgnored private var seen = -1
    @ObservationIgnored private var closing = false
    @ObservationIgnored private let queue = DispatchQueue(label: "recorder")
    var busy: Bool { stage == .recording || stage == .paused || stage == .saving }
    var seconds: Double { output.recordedDuration.seconds.finite }

    init(_ db: DatabaseModel, name: String) { self.db = db; self.name = name; super.init(); Task { await open() } }
    private func open() async {
        let see = await AVCaptureDevice.requestAccess(for: .video), hear = await AVCaptureDevice.requestAccess(for: .audio)
        if !see && !hear { problem = "Allow the camera and microphone for ChessAic Reader in System Settings, Privacy & Security."; return }
        if see { cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera], mediaType: .video, position: .unspecified).devices }
        if hear { mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices }
        if capture.canAddOutput(output) { capture.addOutput(output) }
        connect()
    }
    /// An empty choice is the Mac's default, "none" leaves the picture or the sound out.
    private func connect() {
        guard !busy else { return }
        problem = nil; capture.beginConfiguration(); capture.inputs.forEach(capture.removeInput)
        for (l, id, kind) in [(cameras, camera, AVMediaType.video), (mics, mic, .audio)] where id != "none" {
            guard let d = l.first(where: { $0.uniqueID == id }) ?? AVCaptureDevice.default(for: kind) ?? l.first, let i = try? AVCaptureDeviceInput(device: d), capture.canAddInput(i) else { continue }
            capture.addInput(i)
        }
        capture.sessionPreset = capture.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        capture.commitConfiguration()
        if let c = output.connection(with: .video) { output.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: c) }
        if capture.inputs.isEmpty { problem = "No camera or microphone was found." }
        queue.async { [capture] in if !capture.isRunning { capture.startRunning() } }
    }
    func start(_ s: Session) {
        guard !capture.inputs.isEmpty, !busy else { return }
        log = SyncLog(); seen = -1; note(s); stage = .recording
        output.startRecording(to: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov"), recordingDelegate: self)
    }
    /// The board changed: the whole game when it was edited, else only the move it shows.
    func note(_ s: Session) {
        guard seen < 0 || stage == .recording || stage == .paused else { return }
        log.add(ms: seen < 0 ? 0 : Int(seconds * 1000), game: s.revision == seen ? nil : s.game, node: s.node); seen = s.revision
    }
    func pause() { if stage == .paused { output.resumeRecording(); stage = .recording } else { output.pauseRecording(); stage = .paused } }
    func stop() { if stage == .recording || stage == .paused { stage = .saving; output.stopRecording() } }
    /// Ends the recorder; a recording that runs is saved first.
    func close() { closing = true; stop(); if stage != .saving { queue.async { [capture] in capture.stopRunning() } } }

    nonisolated func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo u: URL, from: [AVCaptureConnection], error: Error?) {
        let good = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true, say = error?.localizedDescription
        Task { @MainActor in
            stage = .saving
            do {
                guard good else { throw CBError(say ?? "The recording failed.") }
                try FileManager.default.createDirectory(at: db.side, withIntermediateDirectories: true)
                let base = fileName(name.trimmingCharacters(in: .whitespaces).isEmpty ? "Video" : name); var to = db.side.appendingPathComponent(base + ".mp4"), n = 2
                while FileManager.default.fileExists(atPath: to.path) { to = db.side.appendingPathComponent("\(base) \(n).mp4"); n += 1 }
                guard let x = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetPassthrough) else { throw CBError("The video could not be saved.") }
                x.shouldOptimizeForNetworkUse = true; try await x.export(to: to, as: .mp4)
                try log.write(beside: to); try? FileManager.default.removeItem(at: u); db.findVideos(); stage = .saved(to)
            } catch {
                stage = .ready; problem = error.localizedDescription
                if closing { Library.shared.error = "The recording was not saved. " + error.localizedDescription }
            }
            if closing { queue.async { [capture] in capture.stopRunning() } }
        }
    }
}
private struct CBError: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

extension WindowState {
    /// Opens the recorder below the board; the video goes beside `m`, the game's own database, or My Games.
    func record(into m: DatabaseModel? = nil) {
        if let r = recorder { if !r.busy { r.close(); recorder = nil }; return }
        guard let db = [m, session.database, model].compactMap({ $0 }).first(where: \.writable) ?? Library.shared.model(Library.myGames) else { return }
        let h = session.game.header; recorder = Recorder(db, name: h.white.isEmpty && h.black.isEmpty ? "" : gameTitle(h))
    }
}

/// The recorder's controls, below the board.
struct RecordBar: View {
    @Bindable var r: Recorder
    let w: WindowState
    @FocusState private var naming: Bool
    private var s: Session { w.session }
    var body: some View {
        HStack(spacing: 14) {
            CameraView(capture: r.capture).frame(width: 142, height: 80).background(.black).clipShape(.rect(cornerRadius: 10)).accessibilityLabel("Camera")
            VStack(alignment: .leading, spacing: 8) {
                switch r.stage {
                case .ready:
                    TextField("Title", text: $r.name, prompt: Text("Title of the video")).textFieldStyle(.roundedBorder).frame(maxWidth: 340).focused($naming)
                    HStack {
                        Picker("Camera", selection: $r.camera) { Text("Default Camera").tag(""); ForEach(r.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }; Text("No Camera").tag("none") }
                        Picker("Microphone", selection: $r.mic) { Text("Default Microphone").tag(""); ForEach(r.mics, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }; Text("No Microphone").tag("none") }
                    }.labelsHidden().fixedSize()
                case .recording, .paused:
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        let t = Int(r.seconds)
                        HStack(spacing: 8) { Circle().fill(r.stage == .paused ? Color.secondary : .red).frame(width: 10, height: 10); Text(String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)).font(.system(size: 20, weight: .semibold)).monospacedDigit() }
                    }
                    Text(r.stage == .paused ? "Paused" : "Moves, comments and arrows are recorded as you make them.").foregroundStyle(.secondary)
                case .saving: HStack { ProgressView().controlSize(.small); Text("Saving the video") }
                case .saved(let u): Text(u.deletingPathExtension().lastPathComponent).font(.headline); Text("Saved with \(r.db.title)").foregroundStyle(.secondary)
                }
                if let p = r.problem { Text(p).foregroundStyle(.red).lineLimit(2) }
            }.font(.system(size: 12))
            Spacer(minLength: 0)
            HStack {
                switch r.stage {
                case .ready: Button("Record", systemImage: "record.circle") { naming = false; r.start(s) }.buttonStyle(.borderedProminent).tint(.red)
                case .recording, .paused:
                    Button(r.stage == .paused ? "Resume" : "Pause", systemImage: r.stage == .paused ? "play.fill" : "pause.fill") { r.pause() }
                    Button("Stop", systemImage: "stop.fill") { r.stop() }.buttonStyle(.borderedProminent).tint(.red)
                case .saving: EmptyView()
                case .saved(let u): Button("Play", systemImage: "play.fill") { Go.board(BoardRequest(db: r.db.id, video: u)) }; Button("Record Another") { r.name = ""; r.stage = .ready }
                }
                if !r.busy { Button("Close", systemImage: "xmark") { w.record() }.labelStyle(.iconOnly) }
            }.controlSize(.large).buttonBorderShape(.capsule)
        }.padding(10).pane().padding(.horizontal, 8).padding(.top, 4)
            .onChange(of: [s.revision, s.node]) { r.note(s) }
    }
}
private struct CameraView: NSViewRepresentable {
    let capture: AVCaptureSession
    func makeNSView(context: Context) -> NSView { let v = NSView(), l = AVCaptureVideoPreviewLayer(session: capture); l.videoGravity = .resizeAspectFill; v.layer = l; v.wantsLayer = true; return v }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// Finds a game or video to link to from a text.
struct LinkButton: View {
    let title: String, items: () -> [(title: String, link: String)], pick: (String, String) -> Void
    @State private var open = false
    @State private var all: [(title: String, link: String)] = []
    @State private var find = ""
    var body: some View {
        Button(title) { all = items(); find = ""; open = true }.popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                TextField("Search", text: $find, prompt: Text("Search")).textFieldStyle(.roundedBorder)
                let l = all.filter { find.isEmpty || $0.title.localizedStandardContains(find) }
                if l.isEmpty { Text("Nothing here yet").foregroundStyle(.secondary).frame(maxHeight: .infinity) }
                else { ScrollView { LazyVStack(alignment: .leading, spacing: 2) { ForEach(Array(l.enumerated()), id: \.offset) { _, x in Button { open = false; pick(x.title, x.link) } label: { Text(x.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(.rect) }.buttonStyle(.plain) } } } }
            }.padding(12).frame(width: 300, height: 280)
        }
    }
}
