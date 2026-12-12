import AppKit
import Annotations
import Capture
import Editor
import Overlay
import Testing
import TestSupport
@testable import AppShell

/// Restore Previous Capture through the coordinator: captures delivered, edited, closed, restored
/// and stepped through, with the store in a temporary folder.
@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let history = CaptureHistory(directory: FileManager.default.temporaryDirectory.appending(path: "snapline-flow-\(UUID().uuidString)"),
                                 freeSpace: { _ in 10_000_000_000 })
    let coordinator: CaptureCoordinator
    /// What the coordinator asked to show: each new editor's restored frame, or "forward" for one already open.
    var shown: [String] = []

    init(presentation: AreaPresentation = .editor) {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.history = history
        coordinator.runOutputs = { _, _, _, _ in }
        // Editors stay off screen: showing one activates the app, which other tests running alongside would feel.
        coordinator.presentEditor = { [unowned self] _, frame, open in shown.append(open ? "forward" : frame.map { "\($0)" } ?? "sized") }
        settings.areaPresentation = presentation
    }

    /// Delivers an area capture `width` pixels wide.
    func capture(width: Int) async { await coordinator.deliver(TestImages.solid(width: width, height: 60, rgba: (0, 0, 200, 255)), scale: 1, kind: .area) }

    var editors: [(editor: EditorWindowController, historyID: String?)] { coordinator.openEditors }

    /// Waits for every write asked for so far, and for the main-thread hand-offs before it.
    func settle() async {
        await withCheckedContinuation { c in history.load(.neighbour(of: nil, older: false)) { _ in c.resume() } }
    }

    func entries() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: history.directory.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    func tearDown() {
        for e in editors { e.editor.close() }
        ThumbnailPanel.dismiss()
        history.drain(timeout: 5)
        try? FileManager.default.removeItem(at: history.directory)
    }
}

/// Adds an arrow to what `editor` shows.
@MainActor private func annotate(_ editor: EditorWindowController) {
    var d = EditorDocument(restoring: editor.editorDocument.snapshot)
    d.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 30, y: 30)), style: .default)))
    editor.restore(d.snapshot, images: [:])
}

@Test @MainActor func restoreBringsBackTheLastCaptureAsEditedAndWhereItsWindowWas() async {
    let rig = Rig()
    defer { rig.tearDown() }
    // Nothing kept yet: nothing opens.
    rig.coordinator.restorePreviousCapture()
    await rig.settle()
    #expect(rig.editors.isEmpty)
    await rig.capture(width: 120)
    guard let first = rig.editors.first, let id = first.historyID, let window = first.editor.window else { Issue.record("no editor"); return }
    annotate(first.editor)
    let moved = CGRect(x: 31, y: 17, width: 640, height: 420)
    window.setFrame(moved, display: false)
    first.editor.close()
    await rig.settle()
    #expect(rig.editors.isEmpty)
    rig.coordinator.restorePreviousCapture()
    await rig.settle()
    let restored = rig.editors.first
    #expect(rig.editors.count == 1 && restored?.historyID == id)
    #expect(restored?.editor.editorDocument.annotations.count == 1)
    // A capture opens sized to its image; restored, at its window's last frame.
    #expect(rig.shown == ["sized", "\(moved)"])
    // Already open: it comes forward; no second editor.
    rig.coordinator.restorePreviousCapture()
    await rig.settle()
    #expect(rig.editors.count == 1 && rig.shown.last == "forward")
}

@Test @MainActor func steppingWalksTheCapturesInPlace() async {
    let rig = Rig()
    defer { rig.tearDown() }
    for w in [100, 110, 120] { await rig.capture(width: w) }
    await rig.settle()
    let ids = rig.entries()
    #expect(ids.count == 3 && rig.editors.count == 3)
    // Keep only the newest open, then walk back and forth.
    for e in rig.editors where e.historyID != ids[2] { e.editor.close() }
    await rig.settle()
    func step(_ older: Bool) async {
        guard let e = rig.editors.first?.editor else { return }
        rig.coordinator.stepHistory(from: e, older: older)
        await rig.settle()
    }
    await step(true)
    #expect(rig.editors.map(\.historyID) == [ids[1]])
    await step(true)
    #expect(rig.editors.map(\.historyID) == [ids[0]])
    await step(true)   // nothing earlier: the editor stays
    #expect(rig.editors.map(\.historyID) == [ids[0]])
    // A pruned entry is skipped; so is a corrupt one, which is removed.
    rig.history.remove(ids[1])
    await step(false)
    #expect(rig.editors.map(\.historyID) == [ids[2]])
    await rig.capture(width: 130)
    await rig.settle()
    let newest = rig.entries().last!
    for e in rig.editors where e.historyID == newest { e.editor.close() }
    await rig.settle()
    try? Data([0x89]).write(to: rig.history.directory.appending(path: newest).appending(path: "capture.png"))
    await step(false)
    #expect(rig.editors.map(\.historyID) == [ids[2]])
    #expect(!rig.entries().contains(newest))
}

@Test @MainActor func steppingFromAnEditorWithNoCaptureKeepsItOpen() async {
    let rig = Rig()
    defer { rig.tearDown() }
    await rig.capture(width: 100)
    await rig.settle()
    for e in rig.editors { e.editor.close() }
    await rig.settle()
    // Opened from a file: ⌘] does nothing, ⌘[ opens the newest capture beside it.
    let file = rig.coordinator.openEditor(TestImages.solid(width: 90, height: 50, rgba: (9, 9, 9, 255)), scale: 1)
    annotate(file)
    rig.coordinator.stepHistory(from: file, older: false)
    await rig.settle()
    #expect(rig.editors.count == 1)
    rig.coordinator.stepHistory(from: file, older: true)
    await rig.settle()
    #expect(rig.editors.count == 2 && rig.editors.contains { $0.editor === file } && file.editorDocument.annotations.count == 1)
    #expect(rig.editors.contains { $0.historyID == rig.entries().first })
}

@Test @MainActor func withTheSettingOffNothingIsKept() async {
    let rig = Rig()
    defer { rig.tearDown() }
    rig.settings.keepCaptureHistory = false
    await rig.capture(width: 100)
    #expect(rig.editors.count == 1 && rig.editors.first?.historyID == nil)
    rig.editors.first?.editor.close()
    rig.coordinator.restorePreviousCapture()
    await rig.settle()
    #expect(rig.entries().isEmpty && rig.editors.isEmpty)
}

@Test @MainActor func clearingForgetsEverythingAndOpenEditorsWriteNothingBack() async {
    let rig = Rig()
    defer { rig.tearDown() }
    await rig.capture(width: 100)
    await rig.capture(width: 110)
    await rig.settle()
    #expect(rig.entries().count == 2)
    rig.coordinator.clearCaptureHistory()
    for e in rig.editors { e.editor.close() }
    await rig.settle()
    #expect(rig.entries().isEmpty)
}

@Test @MainActor func aCardClosedWithEscBeforeAnyActionKeepsNothing() async {
    let rig = Rig(presentation: .thumbnail)
    defer { rig.tearDown() }
    rig.coordinator.pasteboard = NSPasteboard(name: .init("t-\(UUID())"))
    let image = TestImages.solid(width: 100, height: 60, rgba: (0, 0, 200, 255))
    // Esc (or the close badge) on a fresh card: the capture goes.
    let dropped = rig.history.add(image, scale: 1)
    rig.coordinator.cardActions(image, scale: 1, historyID: dropped).close()
    // Copied first, then closed: it stays.
    let copied = rig.history.add(image, scale: 1)
    let card = rig.coordinator.cardActions(image, scale: 1, historyID: copied)
    card.copy()
    card.close()
    await rig.settle()
    #expect(rig.entries() == [copied])
}

@Test @MainActor func quittingKeepsWhatOpenEditorsShow() async {
    let rig = Rig()
    defer { rig.tearDown() }
    await rig.capture(width: 100)
    guard let e = rig.editors.first else { Issue.record("no editor"); return }
    annotate(e.editor)
    rig.coordinator.keepOpenEditorsForQuit()
    let entry = await withCheckedContinuation { c in rig.history.load(.newest) { c.resume(returning: $0) } }
    #expect(entry?.document?.annotations.count == 1 && entry?.frame == e.editor.window?.frame)
}

/// Loads held on the history's queue (`hold`) come back only after what the user did meanwhile.
@Test @MainActor func aRestoreThatComesBackAfterAClearOrTurnOffOpensNothing() async {
    let rig = Rig()
    defer { rig.tearDown() }
    await rig.capture(width: 100)
    for e in rig.editors { e.editor.close() }
    await rig.settle()
    // Cleared while Restore Previous reads: the read finds the capture, but nothing opens.
    var release = rig.history.hold()
    rig.coordinator.restorePreviousCapture()
    rig.coordinator.clearCaptureHistory()
    release()
    await rig.settle()
    #expect(rig.editors.isEmpty)
    // Turned off while it reads.
    await rig.capture(width: 110)
    for e in rig.editors { e.editor.close() }
    await rig.settle()
    release = rig.history.hold()
    rig.coordinator.restorePreviousCapture()
    rig.settings.keepCaptureHistory = false
    release()
    await rig.settle()
    #expect(rig.editors.isEmpty)
    // A newer Restore wins over an older one still reading: one editor, not two answers.
    rig.settings.keepCaptureHistory = true
    release = rig.history.hold()
    rig.coordinator.restorePreviousCapture()
    rig.coordinator.restorePreviousCapture()
    release()
    await rig.settle()
    #expect(rig.editors.count == 1 && rig.shown.filter { $0 == "forward" }.isEmpty)
}

@Test @MainActor func aStepThatComesBackAfterItsEditorClosedOpensNothing() async {
    let rig = Rig()
    defer { rig.tearDown() }
    for w in [100, 110] { await rig.capture(width: w) }
    await rig.settle()
    let ids = rig.entries()
    for e in rig.editors where e.historyID != ids[1] { e.editor.close() }
    await rig.settle()
    guard let source = rig.editors.first?.editor else { Issue.record("no editor"); return }
    annotate(source)
    // ⌘[ then ⌘W before the read comes back: the closed editor's capture is kept as edited, and
    // the step neither closes nor opens anything.
    let release = rig.history.hold()
    rig.coordinator.stepHistory(from: source, older: true)
    source.close()
    release()
    await rig.settle()
    #expect(rig.editors.isEmpty)
    let newest = await withCheckedContinuation { c in rig.history.load(.newest) { c.resume(returning: $0) } }
    #expect(newest?.id == ids[1] && newest?.document?.annotations.count == 1)
    // Cleared while a step reads: its editor stays as it is.
    await rig.capture(width: 120)
    guard let open = rig.editors.first?.editor else { Issue.record("no editor"); return }
    let hold = rig.history.hold()
    rig.coordinator.stepHistory(from: open, older: true)
    rig.coordinator.clearCaptureHistory()
    hold()
    await rig.settle()
    #expect(rig.editors.count == 1 && rig.editors.first?.editor === open)
}

@Test @MainActor func quittingRightAfterTurningHistoryOffStillFinishesDeleting() async {
    let rig = Rig()
    defer { rig.tearDown() }
    await rig.capture(width: 100)
    await rig.settle()
    // Writes of large noisy captures (over a second's encoding in all) are still queued when the
    // setting goes off and the app quits.
    let release = rig.history.hold()
    for seed in 1...3 { _ = rig.history.add(TestImages.noise(width: 3600, height: 2200, seed: UInt64(seed)), scale: 2) }
    rig.settings.keepCaptureHistory = false
    rig.coordinator.clearCaptureHistory()
    release()
    // The quit's own wait: the queued writes are skipped, so the deletion is done within it.
    rig.coordinator.keepOpenEditorsForQuit()
    #expect(!FileManager.default.fileExists(atPath: rig.history.directory.path))
    #expect(!FileManager.default.fileExists(atPath: rig.history.clearMarker.path))
}

@Test @MainActor func aCardAlreadyCopiedSavedOrDraggedOutKeepsItsCaptureOnEsc() async {
    let rig = Rig(presentation: .thumbnail)
    defer { rig.tearDown() }
    let image = TestImages.solid(width: 100, height: 60, rgba: (0, 0, 200, 255))
    // Copied or saved automatically after the capture: the card starts out used.
    let automatic = rig.history.add(image, scale: 1)
    rig.coordinator.cardActions(image, scale: 1, historyID: automatic, used: true).close()
    // Dragged out of the card as a file.
    let dragged = rig.history.add(image, scale: 1)
    let card = rig.coordinator.cardActions(image, scale: 1, historyID: dragged)
    card.dragOut()
    card.close()
    // Nobody used it: it goes.
    let unused = rig.history.add(image, scale: 1)
    rig.coordinator.cardActions(image, scale: 1, historyID: unused).close()
    await rig.settle()
    #expect(rig.entries() == [automatic, dragged])
}

/// Opening the app again with no window showing brings back the last capture; with none kept, the fallback (Settings) runs.
@Test @MainActor func reopeningTheAppShowsTheLastCapture() async {
    let rig = Rig()
    defer { rig.tearDown() }
    var fallbacks = 0
    rig.coordinator.reopenLastCapture { fallbacks += 1 }
    await rig.settle()
    #expect(fallbacks == 1 && rig.editors.isEmpty)
    await rig.capture(width: 120)
    guard let first = rig.editors.first, let id = first.historyID else { Issue.record("no editor"); return }
    first.editor.close()
    await rig.settle()
    rig.coordinator.reopenLastCapture { fallbacks += 1 }
    await rig.settle()
    #expect(fallbacks == 1 && rig.editors.map(\.historyID) == [id])
}

/// With history off, the newest capture alone is kept: opening the app again still brings it back.
@Test @MainActor func reopeningWithHistoryOffShowsTheLastCapture() async {
    let rig = Rig()
    let last = CaptureHistory(directory: FileManager.default.temporaryDirectory.appending(path: "snapline-last-\(UUID().uuidString)"), limit: 1,
                              freeSpace: { _ in 10_000_000_000 })
    defer { rig.tearDown(); last.drain(timeout: 5); try? FileManager.default.removeItem(at: last.directory) }
    rig.coordinator.lastCapture = last
    rig.settings.keepCaptureHistory = false
    for w in [100, 120] { await rig.capture(width: w) }
    for e in rig.editors { e.editor.close() }
    await withCheckedContinuation { c in last.load(.newest) { _ in c.resume() } }
    #expect(rig.entries().isEmpty)
    var fallbacks = 0
    rig.coordinator.reopenLastCapture { fallbacks += 1 }
    await withCheckedContinuation { c in last.load(.newest) { _ in c.resume() } }
    await withCheckedContinuation { c in last.load(.newest) { _ in c.resume() } }
    #expect(fallbacks == 0 && rig.editors.map { $0.editor.baseImage.width } == [120])
}

/// A capture kept while history was off stays in that store: turning history on before its editor
/// closes still saves its edits there.
@Test @MainActor func turningHistoryOnKeepsAnOpenCaptureInItsOwnStore() async {
    let rig = Rig()
    let last = CaptureHistory(directory: FileManager.default.temporaryDirectory.appending(path: "snapline-last-\(UUID().uuidString)"), limit: 1,
                              freeSpace: { _ in 10_000_000_000 })
    defer { rig.tearDown(); last.drain(timeout: 5); try? FileManager.default.removeItem(at: last.directory) }
    rig.coordinator.lastCapture = last
    rig.settings.keepCaptureHistory = false
    await rig.capture(width: 100)
    guard let editor = rig.editors.first?.editor else { Issue.record("no editor"); return }
    rig.settings.keepCaptureHistory = true
    annotate(editor)
    editor.close()
    let kept = await withCheckedContinuation { c in last.load(.newest) { c.resume(returning: $0?.document?.annotations.count) } }
    #expect(kept == 1 && rig.entries().isEmpty)
}
