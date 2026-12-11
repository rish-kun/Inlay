import AppKit
import Annotations
import Capture
import Editor
import Imaging
import InlayProtocol
import Overlay
import Testing
import TestSupport
@testable import AppShell

// Per-app styles: where a capture came from, learning from finished documents, the store, applying
// a style to a new capture as one undo step, and the command line's prefs and `style_applied`.

private let safari = SourceApp(bundleID: "com.apple.Safari", name: "Safari")
private let notes = SourceApp(bundleID: "com.apple.Notes", name: "Notes")

private func coral(padding: CGFloat = 48) -> AppStyle {
    var b = Backdrop.default
    b.padding = padding
    return AppStyle(backdrop: b, effects: [ImageEffect(.grain)])
}

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let styles: AppStyles
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-styles-\(UUID().uuidString)")
    let handlers = CLIHandlers.merged().handlers
    var toasts: [String] = []

    init() {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.runOutputs = { _, _, _, _ in }
        coordinator.presentEditor = { _, _, _ in }
        coordinator.screenCaptureGranted = { true }
        styles = AppStyles(file: dir.appending(path: "AppStyles.json"))
        coordinator.styles = styles
        sessions = CLISessions(coordinator: coordinator)
        ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func editor(from app: SourceApp?) -> EditorWindowController {
        coordinator.openEditor(TestImages.solid(width: 120, height: 80, rgba: (90, 160, 220, 255)), scale: 1, historyID: nil, source: app)
    }

    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        guard let h = handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    func tearDown() {
        for e in coordinator.openEditors { e.editor.close() }
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: - Where a capture came from

@Test @MainActor func aWindowCaptureIsItsOwnersAndAnAreaTheFrontWindowUnderItsMiddle() {
    let me: pid_t = 1
    let names: [pid_t: SourceApp] = [2: safari, 3: notes]
    // Front to back: Inlay's own overlay, a menu-bar item (layer 25), Safari's window, Notes' bigger one behind.
    let windows = [
        WindowCandidate(id: 10, cgFrame: CGRect(x: 0, y: 0, width: 2000, height: 1200), layer: 0, ownerPID: me, alpha: 1),
        WindowCandidate(id: 11, cgFrame: CGRect(x: 0, y: 0, width: 2000, height: 30), layer: 25, ownerPID: 3, alpha: 1),
        WindowCandidate(id: 12, cgFrame: CGRect(x: 100, y: 100, width: 600, height: 400), layer: 0, ownerPID: 2, alpha: 1),
        WindowCandidate(id: 13, cgFrame: CGRect(x: 0, y: 0, width: 1500, height: 1000), layer: 0, ownerPID: 3, alpha: 1),
    ]
    let app = { (pid: pid_t) in names[pid] }
    // A window capture: the window's owner, though Notes' window lies under (and Inlay over) it.
    #expect(CaptureCoordinator.sourceApp(ofWindow: 12, in: windows, app: app) == safari)
    #expect(CaptureCoordinator.sourceApp(ofWindow: 13, in: windows, app: app) == notes)
    // An area: the frontmost normal window under its middle, Inlay's own and other layers aside.
    #expect(CaptureCoordinator.sourceApp(under: CGPoint(x: 400, y: 300), in: windows, ownPID: me, app: app) == safari)
    #expect(CaptureCoordinator.sourceApp(under: CGPoint(x: 1200, y: 15), in: windows, ownPID: me, app: app) == notes)
    #expect(CaptureCoordinator.sourceApp(under: CGPoint(x: 1800, y: 1100), in: windows, ownPID: me, app: app) == nil, "only Inlay is there")
    // Inlay itself is never a source.
    #expect(CaptureCoordinator.sourceApp(pid: ProcessInfo.processInfo.processIdentifier) == nil)
}

// MARK: - Learning

@Test @MainActor func twoFinishesTheSameWayMakeAPatternAndADifferentOneResetsIt() {
    let s = AppStyles(file: nil)
    s.recordFinish(coral(), for: safari, doc: UUID())
    #expect(s.style(for: safari) == nil, "one finish is not a pattern")
    s.recordFinish(coral(), for: safari, doc: UUID())
    #expect(s.style(for: safari)?.style.sameLook(as: coral()) == true && s.style(for: safari)?.source == .learned)
    // Something else once: no longer confident; twice: the new look.
    s.recordFinish(coral(padding: 90), for: safari, doc: UUID())
    #expect(s.style(for: safari) == nil)
    s.recordFinish(coral(padding: 90), for: safari, doc: UUID())
    #expect(s.style(for: safari)?.style.sameLook(as: coral(padding: 90)) == true)
    // Finishing plain twice is a pattern with nothing to apply.
    s.recordFinish(AppStyle(backdrop: nil, effects: []), for: safari, doc: UUID())
    s.recordFinish(AppStyle(backdrop: nil, effects: []), for: safari, doc: UUID())
    #expect(s.style(for: safari) == nil && s.record(for: safari)?.learned?.isPlain == true)
    // The same document finished twice counts once, with its latest look.
    let doc = UUID()
    s.recordFinish(coral(), for: notes, doc: doc)
    s.recordFinish(coral(), for: notes, doc: doc)
    #expect(s.style(for: notes) == nil && s.record(for: notes)?.finishes.count == 1)
    // The global switch off leaves only pinned rules.
    s.recordFinish(coral(), for: notes, doc: UUID())
    #expect(s.style(for: notes, learning: true) != nil && s.style(for: notes, learning: false) == nil)
}

@Test @MainActor func aPinnedRuleBeatsWhatWasLearnedAndDontLearnStopsLearning() {
    let s = AppStyles(file: nil)
    s.recordFinish(coral(), for: safari, doc: UUID())
    s.recordFinish(coral(), for: safari, doc: UUID())
    let rule = AppStyle(backdrop: Backdrop(fill: Backdrop.solidPresets[0]), effects: [])
    s.pin(rule, for: safari)
    #expect(s.style(for: safari)?.style == rule && s.style(for: safari)?.source == .pinned)
    #expect(s.style(for: safari, learning: false)?.source == .pinned, "pinned rules apply with learning off")
    s.pin(nil, for: safari)
    #expect(s.style(for: safari)?.source == .learned)
    s.setLearns(false, for: safari)
    #expect(s.style(for: safari) == nil && s.record(for: safari)?.finishes.isEmpty == true)
    s.recordFinish(coral(), for: safari, doc: UUID())
    #expect(s.record(for: safari)?.finishes.isEmpty == true, "nothing is recorded for an app that doesn't learn")
    s.forget(safari)
    #expect(s.record(for: safari) == nil)
    // Found by bundle id or name, in any case.
    s.pin(rule, for: notes)
    #expect(s.find("com.apple.notes")?.app == notes && s.find("NOTES")?.app == notes && s.find("nope") == nil)
}

@Test @MainActor func theStoreRoundTripsAndStaysSmall() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-styles-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "AppStyles.json")
    var clock = Date(timeIntervalSince1970: 1_000_000)
    let s = AppStyles(file: file, now: { clock })
    for i in 0..<10 { s.recordFinish(coral(padding: CGFloat(i)), for: safari, doc: UUID()); clock += 1 }
    #expect(s.record(for: safari)?.finishes.count == AppStyles.finishLimit, "a few finishes per app")
    s.pin(coral(), for: notes)
    clock += 1
    let back = AppStyles(file: file)
    #expect(back.records == s.records, "everything comes back from the file")
    // Past the app limit, the app used longest ago goes, pinned ones last.
    for i in 0..<(AppStyles.appLimit + 5) {
        s.recordFinish(coral(), for: SourceApp(bundleID: "test.app\(i)", name: "App \(i)"), doc: UUID())
        clock += 1
    }
    #expect(s.records.count == AppStyles.appLimit && s.record(for: notes) != nil && s.record(for: safari) == nil)
    #expect(try Data(contentsOf: file).count < 200_000)
    // A file this version can't read starts empty rather than failing.
    try Data("not json".utf8).write(to: file)
    #expect(AppStyles(file: file).records.isEmpty)
}

// MARK: - In the editor

@Test @MainActor func aNewCaptureGetsItsAppsStyleAsOneUndoStepUnlessItHasOne() {
    let rig = Rig()
    defer { rig.tearDown() }
    rig.styles.pin(coral(), for: safari)
    let e = rig.editor(from: safari)
    let applied = rig.coordinator.autoApplyStyle(to: e, announce: false)
    #expect(applied?.app == safari && applied?.source == .pinned)
    #expect(e.appStyle.sameLook(as: coral()))
    _ = e.scriptUndo(steps: 1)
    #expect(e.appStyle.isPlain, "one undo takes the backdrop and the effects back")
    // The user already chose a backdrop for this capture: theirs stays.
    e.scriptSetBackdrop(Backdrop(fill: Backdrop.solidPresets[1]))
    #expect(rig.coordinator.autoApplyStyle(to: e, announce: false) == nil && e.editorDocument.backdrop?.fill == Backdrop.solidPresets[1])
    // No source app (a file, the clipboard), or an app with no style: nothing.
    #expect(rig.coordinator.autoApplyStyle(to: rig.editor(from: nil), announce: false) == nil)
    #expect(rig.coordinator.autoApplyStyle(to: rig.editor(from: notes), announce: false) == nil)
    // The toast's Undo takes back only the style, and only while it's the last change.
    let f = rig.editor(from: safari)
    rig.coordinator.autoApplyStyle(to: f, announce: false)
    #expect(f.undoAppStyle(coral()) && f.appStyle.isPlain)
    #expect(!f.undoAppStyle(coral()))
}

@Test @MainActor func finishingTwoDocumentsTeachesTheThirdItsLook() {
    let rig = Rig()
    defer { rig.tearDown() }
    for _ in 0..<2 {
        let e = rig.editor(from: safari)
        e.applyAppStyle(coral())
        e.onFinish?()   // Copy, Save, a drag-out: each finishes the document
        e.onFinish?()
    }
    #expect(rig.styles.record(for: safari)?.finishes.count == 2)
    let third = rig.editor(from: safari)
    #expect(rig.coordinator.autoApplyStyle(to: third, announce: false)?.source == .learned)
    // Closing a capture that only got its style teaches nothing; one closed with edits does.
    third.close()
    #expect(rig.styles.record(for: safari)?.finishes.count == 2)
    let fourth = rig.editor(from: notes)
    fourth.applyAppStyle(coral(padding: 10))
    fourth.close()
    #expect(rig.styles.record(for: notes)?.finishes.count == 1)
    // With the switch off, nothing is learned.
    rig.settings.learnAppStyles = false
    let fifth = rig.editor(from: notes)
    fifth.applyAppStyle(coral(padding: 10))
    fifth.onFinish?()
    #expect(rig.styles.record(for: notes)?.finishes.count == 1)
}

// MARK: - Command line

@Test @MainActor func agentsListPinGetAndForgetAppStyles() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let url = rig.dir.appending(path: "in.png")
    try ImageEncoder.write(TestImages.solid(width: 120, height: 80, rgba: (90, 160, 220, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
    let d = try await rig.run("open", ["file": .string(url.path)])["doc"]?.string ?? ""
    _ = try await rig.run("doc.backdrop", ["doc": .string(d), "preset": "mint", "padding": 64])
    // A file has no source app: --app names one.
    await #expect(throws: CLIError.self) { _ = try await rig.run("prefs.pin", ["from_doc": .string(d)]) }
    let pinned = try await rig.run("prefs.pin", ["from_doc": .string(d), "app": "com.apple.Safari"])
    #expect(pinned["app"]?["status"]?.string == "pinned" && pinned["app"]?["style"]?["backdrop"]?["padding"]?.double == 64)
    let list = try await rig.run("prefs.list", [:])
    #expect(list["learning"] == true && list["apps"]?.array?.count == 1)
    #expect(try await rig.run("prefs.get", ["app": "com.apple.Safari"])["app"]?["status"]?.string == "pinned")
    // doc style apply puts the app's style on another document, as one undo step.
    let e = try await rig.run("open", ["file": .string(url.path)])["doc"]?.string ?? ""
    let applied = try await rig.run("doc.style", ["action": "apply", "doc": .string(e), "app": "com.apple.Safari"])
    #expect(applied["style_applied"]?["source"]?.string == "pinned" && applied["style"]?["backdrop"]?["padding"]?.double == 64)
    _ = try await rig.run("doc.undo", ["doc": .string(e)])
    #expect(try await rig.run("doc.style", ["action": "get", "doc": .string(e)])["style"]?["backdrop"] == .null)
    let forgot = try await rig.run("prefs.forget", ["app": "Safari"])
    #expect(forgot["forgot"] == true)
    await #expect(throws: CLIError.self) { _ = try await rig.run("prefs.get", ["app": "Safari"]) }
    #expect(try await rig.run("prefs.forget", ["app": "Safari"])["forgot"] == false)
}

@Test @MainActor func aCommandLineCaptureReportsTheStyleItGotAndNoStyleSkipsIt() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let shown = CLIScreenCapture.region
    defer { CLIScreenCapture.region = shown }
    CLIScreenCapture.region = { rect, d, _, _ throws(CaptureError) in
        TestImages.solid(width: Int(rect.width * d.scale), height: Int(rect.height * d.scale), rgba: (255, 255, 255, 255))
    }
    rig.coordinator.sourceAppIn = { _ in safari }   // the fake screen shows Safari
    rig.styles.recordFinish(coral(), for: safari, doc: UUID())
    rig.styles.recordFinish(coral(), for: safari, doc: UUID())
    let r = try await rig.run("capture.area", ["rect": [10, 20, 100, 50], "display": 1, "history": false, "file": false])
    #expect(r["source_app"]?["bundle_id"]?.string == "com.apple.Safari")
    #expect(r["style_applied"]?["source"]?.string == "learned" && r["style_applied"]?["app"]?.string == "Safari")
    let info = try await rig.run("doc.style", ["action": "get", "doc": r["doc"]!])
    #expect(info["style"]?["effects"]?.array?.count == 1 && info["app_style"]?["source"]?.string == "learned")
    let plain = try await rig.run("capture.area", ["rect": [10, 20, 100, 50], "display": 1, "history": false, "file": false, "style": false])
    #expect(plain["style_applied"] == .null && plain["source_app"]?["app"]?.string == "Safari")
    // Its finish still teaches: the agent exporting it plain is a finish.
    let out = rig.dir.appending(path: "plain.png").path
    _ = try await rig.run("doc.export", ["doc": plain["doc"]!, "out": .string(out)])
    #expect(rig.styles.record(for: safari)?.finishes.last?.style.isPlain == true)
}

// Review fix: the photos styles name (pinned rules and learned finishes), from any thread, so the
// background store never prunes one a style would draw; they come back with the file.
@Test @MainActor func stylesNameThePhotosTheyUse() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-styles-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "AppStyles.json")
    func photo(_ id: String) -> AppStyle {
        var b = Backdrop.default
        b.fill = .photo(BackgroundPhoto(id: id, width: 10, height: 10))
        return AppStyle(backdrop: b, effects: [])
    }
    let s = AppStyles(file: file)
    let source = s.photoSource
    #expect(source().isEmpty)
    s.pin(photo("pinned"), for: notes)
    s.recordFinish(photo("learned"), for: safari, doc: UUID())
    s.recordFinish(coral(), for: safari, doc: UUID())
    #expect(source() == ["pinned", "learned"])
    #expect(await Task.detached { source() }.value == ["pinned", "learned"])
    #expect(AppStyles(file: file).photoSource() == ["pinned", "learned"])
    s.forget(notes)
    #expect(source() == ["learned"])
}
