import AppKit
import Testing
import TestSupport
import Annotations
@testable import Editor

/// What the app shell answers: the setting, and how each save goes.
@MainActor private final class Outputs {
    var closes = true
    var saveWorks = true
    var closedCount = 0
}

@MainActor private func makeEditor(_ o: Outputs) -> EditorWindowController {
    _ = NSApplication.shared
    let actions = EditorActions(copy: { _ in Task { true } },
                                save: { _ in let ok = o.saveWorks; return Task { ok } },
                                saveAs: { _ in nil },   // the panel was dismissed
                                pin: { _ in },
                                closesAfterOutput: { o.closes })
    let e = EditorWindowController(image: TestImages.solid(width: 300, height: 200, rgba: (255, 255, 255, 255)), scale: 1,
                                   preferences: EditorPreferences(escCopies: false), actions: actions)
    e.annotationPasteboard = NSPasteboard(name: NSPasteboard.Name("dev.snapline.tests.\(UUID().uuidString)"))
    e.onClose = { o.closedCount += 1 }
    return e
}

@Test func closesOnlyAfterAnOutputThatWorked() {
    typealias E = EditorWindowController
    #expect(E.closesAfterOutput(succeeded: true, enabled: true, alreadyClosed: false))
    #expect(!E.closesAfterOutput(succeeded: false, enabled: true, alreadyClosed: false))   // copy or save failed
    #expect(!E.closesAfterOutput(succeeded: true, enabled: false, alreadyClosed: false))   // setting off
    #expect(!E.closesAfterOutput(succeeded: true, enabled: true, alreadyClosed: true))     // Esc already closed it
}

/// Copy and Save close the editor through its usual close (`onClose`, once) when they worked and
/// the setting is on, read at the time; never for a failed save, a dismissed Save As, or an
/// annotation's copy.
@Test @MainActor func copyOrSaveClosesTheEditorWhenItWorked() async throws {
    let o = Outputs()
    let e = makeEditor(o)

    // The setting, read when the copy finishes: off, the editor stays.
    o.closes = false
    await e.copyImageThenClose()?.value
    #expect(!e.hasClosed && o.closedCount == 0)
    o.closes = true

    // A save that failed, and a Save As whose panel was dismissed, leave it open.
    o.saveWorks = false
    await e.saveThenClose(e.actions.save)?.value
    #expect(e.saveThenClose(e.actions.saveAs) == nil)
    #expect(!e.hasClosed)
    o.saveWorks = true

    // ⌘C with an annotation selected copies the annotation: the editor stays.
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(CGPoint(x: 10, y: 10), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 60, y: 40), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 60, y: 40)))
    let box = try #require(e.editorDocument.annotations.first)
    e.currentTool = .crop
    e.select(box)
    #expect(e.selectedID == box.id)
    e.copy(nil)
    try await Task.sleep(for: .milliseconds(300))   // the annotation's image is made by then
    #expect(!e.hasClosed && o.closedCount == 0)

    // ⌘C with nothing selected copies the image, and once it's on the clipboard the editor closes.
    e.select(nil)
    e.copy(nil)
    for _ in 0..<50 where !e.hasClosed { try await Task.sleep(for: .milliseconds(20)) }
    #expect(e.hasClosed && o.closedCount == 1)

    // A save that worked closes another.
    let saved = makeEditor(o)
    await saved.saveThenClose(saved.actions.save)?.value
    #expect(saved.hasClosed && o.closedCount == 2)
}
