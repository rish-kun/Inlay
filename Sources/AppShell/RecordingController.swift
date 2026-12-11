import AppKit
import AVFoundation
import Capture
import Editor
import Imaging
import Overlay
import Recording
import SnaplineUI

/// Screen recording in the app: one recording at a time, started by the human (the Record hotkey,
/// the menu, All-in-One's Record mode) or by an agent (`inlay record start`).
///
/// The human's recording shows the control pill (and an outline round an area); when it stops, the
/// file goes to the save folder under the file-name template and the result card comes up. An
/// agent's recording is quiet, as other command-line actions are (no pill, sound or focus change
/// unless `--show`), but the menu-bar icon always shows that something is being recorded. A
/// recording that ends before the agent collects it (the human stopped it, its time limit, a
/// failure) waits for `record stop ID`. Recordings never go into capture history.
@MainActor
final class RecordingController {
    enum Origin: String, Sendable { case user, agent }
    /// Why a recording ended: `record stop` reports it.
    enum EndReason: String, Sendable { case agent, user, maxSeconds = "max-seconds" }

    struct Active {
        let id: String
        let session: RecordingSession
        let origin: Origin
        let target: RecordingTarget
        let options: RecordingOptions
        let started: Date
        var pill: RecordingControlPill?
        var outline: RecordingRegionOutline?
        var input: RecordingInputMonitor?
        var warnings: [String]
    }

    /// A recording that ended and hasn't been collected.
    struct Finished {
        let id: String
        let origin: Origin
        let result: Result<RecordingResult, RecordingError>
        let reason: EndReason
        let started: Date
    }

    enum StartError: Error, Equatable {
        case busy(String)
        case permission
        case failed(String)
    }

    private static var byCoordinator: [ObjectIdentifier: RecordingController] = [:]

    /// The coordinator's recorder, made on first use.
    static func of(_ coordinator: CaptureCoordinator) -> RecordingController {
        let key = ObjectIdentifier(coordinator)
        if let r = byCoordinator[key] { return r }
        let r = RecordingController(coordinator: coordinator)
        byCoordinator[key] = r
        return r
    }

    unowned let coordinator: CaptureCoordinator
    var settings: Settings { coordinator.settings }
    private(set) var active: Active?
    private var finished: [Finished] = []
    /// Recordings whose files are being closed (they ended by themselves or from the menu): an
    /// agent asking for one meanwhile waits for it instead of hearing it doesn't exist.
    private var closing: [String: Task<Finished, Never>] = [:]
    /// Closing recordings an agent has already taken, so they aren't also kept for later.
    private var claimed: Set<String> = []
    private var nextNumber = 1
    private var starting = false
    private weak var statusMenu: StatusMenu?
    private var menuTimer: Timer?
    /// Told when a recording starts or ends: the app shows the menu-bar icon for as long as one
    /// runs, even with "Hide menu bar icon" on (`menuBarIconShows`).
    var onRecordingChanged: (@MainActor () -> Void)?
    private var reportedRecording = false

    /// Whether the menu-bar icon is shown: always while anything records, so the human can see
    /// that the screen is being recorded and stop it from there, whatever Settings says.
    nonisolated static func menuBarIconShows(hiddenInSettings: Bool, recording: Bool) -> Bool {
        !hiddenInSettings || recording
    }

    // Seams: tests record from a synthetic source, without permissions or the screen.
    var makeSource: @MainActor (RecordingTarget, RecordingOptions) async throws -> any RecordingSource = { target, options in
        try await ScreenRecordingSource.make(target: target, options: options, excludingPID: getpid())
    }
    var screenGranted: @MainActor () -> Bool = { Permissions.screenCaptureGranted }
    var accessibilityTrusted: @MainActor () -> Bool = { AXIsProcessTrusted() }
    /// Asks for the microphone only when a recording wants it: the system's prompt the first time.
    var microphoneAllowed: @MainActor () async -> Bool = {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
    /// Tests keep the pill and the outline off the screen.
    var presentsControls = true
    /// Where recordings are written while they run (moved to their place when they stop).
    var workDirectory = FileManager.default.temporaryDirectory.appending(path: "Inlay-Recordings", directoryHint: .isDirectory)

    private init(coordinator: CaptureCoordinator) {
        self.coordinator = coordinator
    }

    var isRecording: Bool { active != nil }
    var isPaused: Bool { active?.session.isPaused ?? false }
    var elapsed: Double { active?.session.elapsed ?? 0 }
    /// Recordings that ended and wait for `record stop ID`, oldest first.
    var waitingIDs: [String] { finished.map(\.id) + closing.keys.sorted() }

    // MARK: Starting

    /// Starts recording `target`. The human's recordings (and an agent's with `show`) get the
    /// control pill; an area also gets its outline. What the recording can't have (keystrokes
    /// without Accessibility, the microphone without access) is left out and said in `warnings`.
    func start(_ target: RecordingTarget, options requested: RecordingOptions, origin: Origin, show: Bool = false)
        async throws(StartError) -> (id: String, options: RecordingOptions, geometry: RecordingGeometry, warnings: [String]) {
        if let a = active { throw .busy(a.origin == .user ? "The user is recording (\(a.id))." : "Recording \(a.id) is running.") }
        guard !starting else { throw .busy("A recording is starting.") }
        guard screenGranted() else { throw .permission }
        starting = true
        defer { starting = false }
        var options = requested
        var warnings: [String] = []
        let visible = (origin == .user || show) && presentsControls
        if options.keystrokes, !accessibilityTrusted() {
            options.keystrokes = false
            warnings.append("Keystrokes need Accessibility permission (inlay permissions request accessibility); this recording has none.")
            if origin == .user {
                Toast.show("Keystrokes need Accessibility, so this recording shows none", kind: .warning,
                           action: Toast.Action("Open Settings", spokenHint: "Turn on Inlay in Privacy and Security, Accessibility") {
                               AccessibilityPrompt.openSettings()
                           })
            }
        }
        if options.audio.microphone, !(await microphoneAllowed()) {
            options.audio = options.audio.system ? .system : .none
            warnings.append("Inlay may not use the microphone (System Settings ▸ Privacy & Security ▸ Microphone); this recording has no microphone sound.")
            if origin == .user {
                Toast.show("Microphone access is off for Inlay, so this recording has no microphone", kind: .warning,
                           action: Toast.Action("Open Settings") { Self.openMicrophoneSettings() })
            }
        }
        let id = "r\(nextNumber)"
        nextNumber += 1
        // The pill is up before the capture is set up: Inlay then has a window on screen, so
        // ScreenCaptureKit lists it and its windows are left out of the video.
        var pill: RecordingControlPill?
        if visible {
            let p = makePill()
            p.show(on: Self.screen(for: target) ?? NSScreen.main ?? NSScreen.screens[0], region: Self.appKitRegion(target))
            pill = p
        }
        do {
            let source = try await makeSource(target, options)
            try? FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            let url = workDirectory.appending(path: "\(id)-\(UUID().uuidString.prefix(8)).mp4")
            let session = try RecordingSession(url: url, options: options, source: source, style: .current)
            session.onEnd = { [weak self] message in
                Task { @MainActor in self?.ended(id: id, message: message) }
            }
            try await session.start()
            var outline: RecordingRegionOutline?
            if visible, case .area = target, let region = Self.appKitRegion(target) {
                outline = RecordingRegionOutline(region: region)
                outline?.show()
            }
            var input: RecordingInputMonitor?
            if options.clickHighlights || options.keystrokes {
                input = RecordingInputMonitor(clicks: options.clickHighlights, keys: options.keystrokes,
                                              onClick: { [weak session] p in session?.addClick(atGlobal: p) },
                                              onKey: { [weak session] label in session?.addKey(label) })
            }
            active = Active(id: id, session: session, origin: origin, target: target, options: options, started: .now, pill: pill,
                            outline: outline, input: input, warnings: warnings)
            stateChanged()
            return (id, options, session.geometry, warnings)
        } catch {
            pill?.close(animated: false)
            throw .failed((error as? RecordingError)?.message ?? error.localizedDescription)
        }
    }

    private func makePill() -> RecordingControlPill {
        RecordingControlPill(actions: .init(pause: { [weak self] in self?.pause() }, resume: { [weak self] in self?.resume() },
                                            stop: { [weak self] in self?.stopFromUser() }, cancel: { [weak self] in self?.cancelFromUser() }),
                             elapsed: { [weak self] in self?.elapsed ?? 0 })
    }

    /// The Record hotkey: stops the recording running, or lets the human choose what to record.
    func hotkey() {
        guard !starting else { return }   // a second press while it starts does nothing
        if active != nil { stopFromUser() } else { Task { await recordInteractively() } }
    }

    /// The overlay, as for an area capture: drag an area, or press Space and click a window.
    func recordInteractively() async {
        guard active == nil, await coordinator.beginCapture() else { return }
        let result = await coordinator.selectOnScreen(.area, false, .now, false)
        coordinator.busy = false
        switch result {
        case .area(_, let d, let local, _):
            await startForUser(.area(CaptureCoordinator.globalRect(local, on: d), display: d.id))
        case .window(let id):
            await startForUser(.window(id))
        case .cancelled:
            break
        case .failed(let e):
            coordinator.handle(e)
        }
    }

    /// The whole display with the pointer, at once.
    func recordScreen() async {
        guard active == nil, await coordinator.beginCapture() else { return }
        coordinator.busy = false
        await startForUser(.display(DisplayInfo.containingMouse().id))
    }

    /// Starts the human's recording with the settings' options, saying what went wrong if it can't.
    func startForUser(_ target: RecordingTarget) async {
        do {
            _ = try await start(target, options: settings.recordingOptions, origin: .user)
        } catch {
            switch error {
            case .permission: OnboardingWindow.show()
            case .busy(let why): Toast.show(why, kind: .info)
            case .failed(let why): Toast.show("Couldn't start recording: \(why)", kind: .error)
            }
        }
    }

    // MARK: While recording

    func pause() {
        guard let a = active else { return }
        a.session.pause()
        a.pill?.setPaused(true)
        stateChanged()
    }

    func resume() {
        guard let a = active else { return }
        a.session.resume()
        a.pill?.setPaused(false)
        stateChanged()
    }

    /// Stop from the pill, the menu or the hotkey. The human's recording is saved and its card shown;
    /// an agent's waits for `record stop`.
    func stopFromUser() {
        Task {
            guard let f = await stopActive(.user) else { return }
            if f.origin == .user { await deliver(f) } else if claimed.remove(f.id) == nil { keep(f) }
        }
    }

    /// Cancel from the pill or the menu: nothing is kept. An agent's `record stop` then hears that.
    func cancelFromUser() {
        Task {
            guard let a = await cancelActive() else { return }
            if a.origin == .agent {
                keep(Finished(id: a.id, origin: .agent, result: .failure(RecordingError("The user cancelled the recording.")), reason: .user,
                              started: a.started))
            }
        }
    }

    /// The session ended by itself: its time limit (`message` nil) or a failure.
    private func ended(id: String, message: String?) {
        guard let a = active, a.id == id else { return }
        Task {
            if let message {
                _ = await cancelActive()
                if a.origin == .user { Toast.show("Recording stopped: \(message)", kind: .error) } else {
                    keep(Finished(id: id, origin: a.origin, result: .failure(RecordingError(message)), reason: .agent, started: a.started))
                }
            } else if let f = await stopActive(.maxSeconds) {
                if f.origin == .user { await deliver(f) } else if claimed.remove(f.id) == nil { keep(f) }
            }
        }
    }

    /// Ends the running recording and closes its file.
    private func stopActive(_ reason: EndReason) async -> Finished? {
        guard let a = active else { return nil }
        active = nil
        tearDown(a)
        stateChanged()
        let task = Task { @MainActor () -> Finished in
            let result: Result<RecordingResult, RecordingError>
            do {
                result = .success(try await a.session.stop())
            } catch {
                result = .failure((error as? RecordingError) ?? RecordingError(error.localizedDescription))
            }
            return Finished(id: a.id, origin: a.origin, result: result, reason: reason, started: a.started)
        }
        closing[a.id] = task
        let f = await task.value
        closing[a.id] = nil
        return f
    }

    private func cancelActive() async -> Active? {
        guard let a = active else { return nil }
        active = nil
        tearDown(a)
        stateChanged()
        await a.session.cancel()
        return a
    }

    private func tearDown(_ a: Active) {
        a.input?.stop()
        a.outline?.close()
        a.pill?.close()
    }

    /// A recording handed back (its file couldn't go where `record stop` asked): it waits again.
    func putBack(_ f: Finished) { finished.append(f) }

    private func keep(_ f: Finished) {
        finished.append(f)
        // A few at most: an agent that never collects its recordings doesn't fill the disk.
        while finished.count > 8 {
            if case .success(let r) = finished.removeFirst().result { try? FileManager.default.removeItem(at: r.url) }
        }
    }

    // MARK: For agents

    /// `record stop`: ends the agent's recording (or takes one that already ended) and hands it over.
    /// The human's own recordings are never stopped or taken by an agent.
    func collect(_ id: String?) async throws(CLIError) -> Finished {
        if let a = active, a.origin == .agent, id == nil || id == a.id {
            guard let f = await stopActive(.agent) else { throw .invalidState("Nothing is being recorded.") }
            return f
        }
        try refuseUsers(id, "stop")
        // One whose file is still being closed: wait for it.
        if let key = id.flatMap({ closing[$0] != nil ? $0 : nil }) ?? (id == nil ? closing.keys.sorted().last : nil), let task = closing[key] {
            claimed.insert(key)
            let f = await task.value
            if f.origin == .agent { return f }
            claimed.remove(key)
        }
        let index = id.map { id in finished.firstIndex { $0.id == id } } ?? finished.lastIndex { $0.origin == .agent }
        if let index { return finished.remove(at: index) }
        if let id { throw .notFound("No recording \(id).", hint: "inlay record status") }
        try refuseUsers(active?.id, "stop")
        throw .invalidState("Nothing is being recorded.", hint: "inlay record start")
    }

    /// `record cancel`: ends the agent's recording without keeping it, or drops one that ended.
    /// Nil when there was nothing to cancel.
    func cancelForAgent(_ id: String?) async throws(CLIError) -> String? {
        if let a = active, a.origin == .agent, id == nil || id == a.id {
            _ = await cancelActive()
            return a.id
        }
        try refuseUsers(id, "cancel")
        if let id, let i = finished.firstIndex(where: { $0.id == id }) {
            if case .success(let r) = finished.remove(at: i).result { try? FileManager.default.removeItem(at: r.url) }
            return id
        }
        if let id { throw .notFound("No recording \(id).", hint: "inlay record status") }
        return nil
    }

    /// The human's own recording is never stopped, cancelled or taken by an agent.
    private func refuseUsers(_ id: String?, _ verb: String) throws(CLIError) {
        guard let a = active, a.origin == .user, id == a.id else { return }
        throw .invalidState("The user is recording (\(a.id)); Inlay doesn't \(verb) the user's recordings for an agent.")
    }

    // MARK: The human's result

    /// Puts the file in the save folder, named by the template, and shows its card.
    private func deliver(_ f: Finished) async {
        let r: RecordingResult
        switch f.result {
        case .failure(let e):
            Toast.show("Couldn't save the recording: \(e.message)", kind: .error)
            return
        case .success(let ok): r = ok
        }
        let name = FileNameTemplate.render(settings.fileNameTemplate, date: f.started, timeZone: .current)
        let fm = FileManager.default
        var dest = Self.unique(in: settings.saveFolder, name: name, ext: "mp4")
        do {
            try fm.createDirectory(at: settings.saveFolder, withIntermediateDirectories: true)
            try fm.moveItem(at: r.url, to: dest)
        } catch {
            // The save folder can't take it (gone, read-only): the Movies folder keeps it instead.
            let movies = fm.urls(for: .moviesDirectory, in: .userDomainMask).first ?? fm.homeDirectoryForCurrentUser
            dest = Self.unique(in: movies, name: name, ext: "mp4")
            do {
                try fm.moveItem(at: r.url, to: dest)
                Toast.show("Save folder unavailable, recording saved to Movies instead", kind: .warning)
            } catch {
                Toast.show("Couldn't save the recording", kind: .error)
                return
            }
        }
        await showCard(for: dest, duration: r.duration, pixelSize: CGSize(width: r.pixelWidth, height: r.pixelHeight))
    }

    func showCard(for url: URL, duration: Double, pixelSize: CGSize) async {
        let poster = await Self.poster(url)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        RecordingResultCard.show(video: url, poster: poster, duration: duration, pixelSize: pixelSize, on: screen, actions: .init(
            copy: { [weak self] in self?.copy(url) },
            save: { [weak self] in self?.saveCopy(url) },
            trim: { [weak self] in self?.openTrim(url) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
    }

    /// Copy: the file itself, as Finder copies it, so it pastes into Messages, Slack or a folder.
    func copy(_ url: URL) {
        let pb = coordinator.pasteboard
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        Toast.show("Copied")
    }

    /// Save: a copy somewhere else (the recording is already in the save folder).
    private func saveCopy(_ url: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = url.lastPathComponent
        panel.directoryURL = url.deletingLastPathComponent()
        panel.canCreateDirectories = true
        NSApp.activate()
        guard panel.runModal() == .OK, let dest = panel.url, dest.standardizedFileURL != url.standardizedFileURL else { return }
        do {
            // Copied beside it first, so a failed copy leaves a file already there as it was.
            try AtomicFile.writeNow(to: dest) { temp in try FileManager.default.copyItem(at: url, to: temp) }
            Toast.show("Saved")
        } catch {
            Toast.show("Couldn't save the recording", kind: .error)
        }
    }

    func openTrim(_ url: URL, format: RecordingTrimWindow.Format = .mp4) {
        let defaults = RecordingTrimWindow.Defaults(format: format, gifFPS: settings.gifFPS, gifWidth: settings.gifWidth,
                                                    folder: url.deletingLastPathComponent(), name: url.deletingPathExtension().lastPathComponent)
        Task {
            guard let w = await RecordingTrimWindow.show(video: url, defaults: defaults) else {
                Toast.show("Couldn't open the recording", kind: .error)
                return
            }
            w.onExported = { out, format in
                Toast.show(format == .gif ? "Saved GIF" : "Saved video", kind: .success,
                           action: Toast.Action("Show") { NSWorkspace.shared.activateFileViewerSelecting([out]) })
            }
        }
    }

    // MARK: Menu bar

    /// The menu-bar icon follows the recording: the record mark and the time while one runs
    /// (whoever started it, so the human always knows the screen is being recorded).
    func attach(_ menu: StatusMenu) {
        statusMenu = menu
        menu.recordingRows = { [weak self] in self?.menuRows() }
        stateChanged()
    }

    private func stateChanged() {
        // First, so a menu-bar icon shown just for this recording is attached before it's updated.
        if isRecording != reportedRecording {
            reportedRecording = isRecording
            onRecordingChanged?()
        }
        menuTimer?.invalidate()
        menuTimer = nil
        guard let a = active else {
            statusMenu?.showRecording(nil)
            return
        }
        statusMenu?.showRecording(.init(time: RecordingTimeline.clock(a.session.elapsed), paused: a.session.isPaused, agent: a.origin == .agent))
        guard statusMenu != nil, !a.session.isPaused else { return }
        // Once a second, only while recording.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let a = self.active else { return }
                self.statusMenu?.showRecording(.init(time: RecordingTimeline.clock(a.session.elapsed), paused: false, agent: a.origin == .agent))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        menuTimer = t
    }

    /// The dropdown while recording: just the recording's own commands.
    func menuRows() -> [SLMenuPanel.Row]? {
        guard let a = active else { return nil }
        let stopKey = settings.hotkeys[.record]?.displayString
        let paused = a.session.isPaused
        return [
            .item(title: a.origin == .agent ? "Stop Agent's Recording" : "Stop Recording", shortcut: stopKey, checked: nil) { [weak self] in
                self?.stopFromUser()
            },
            .item(title: paused ? "Resume Recording" : "Pause Recording", shortcut: nil, checked: nil) { [weak self] in
                paused ? self?.resume() : self?.pause()
            },
            .separator,
            .item(title: "Cancel Recording", shortcut: nil, checked: nil) { [weak self] in self?.cancelFromUser() },
        ]
    }

    // MARK: Helpers

    static func screen(for target: RecordingTarget) -> NSScreen? {
        let id: CGDirectDisplayID?
        switch target {
        case .display(let d), .area(_, let d): id = d
        case .window:
            let frame = appKitRegion(target)
            return frame.flatMap { f in NSScreen.screens.first { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) } }
        }
        return NSScreen.screens.first { DisplayInfo(screen: $0).id == id }
    }

    /// What's recorded, in global AppKit points (nil for a whole display).
    static func appKitRegion(_ target: RecordingTarget) -> CGRect? {
        switch target {
        case .display: return nil
        case .area(let r, _): return ScreenGeometry.cgToAppKit(r, primaryHeight: DisplayInfo.primaryHeight)
        case .window(let id):
            guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
                  let b = list.first?[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return ScreenGeometry.cgToAppKit(r, primaryHeight: DisplayInfo.primaryHeight)
        }
    }

    static func unique(in folder: URL, name: String, ext: String) -> URL {
        var url = folder.appending(path: "\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) \(n).\(ext)")
            n += 1
        }
        return url
    }

    /// The first frame, for the card.
    static func poster(_ url: URL) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.maximumSize = CGSize(width: 480, height: 480)
        g.appliesPreferredTrackTransform = true
        return try? await g.image(at: .zero).image
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
    }
}

extension CaptureCoordinator {
    /// Screen recording (RecordingController.swift).
    var recorder: RecordingController { RecordingController.of(self) }
}
