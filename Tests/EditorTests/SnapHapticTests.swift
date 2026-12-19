import AppKit
import Testing
import TestSupport
import Annotations
import SnaplineUI
@testable import Editor

@MainActor private func panelsEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.panels(), scale: 1, escCopies: true,
                                  actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint, command: Bool = false) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b, command: command))
}

/// A shape or crop let go near edges in the image lands on them with one haptic tap; one that
/// lands where it was drawn (nothing near, or ⌘ held) gives none.
@Test @MainActor func editorTapsOnceWhenAReleaseSnaps() {
    let perform = SLHaptics.perform
    defer { SLHaptics.perform = perform }
    var taps = 0
    SLHaptics.perform = { taps += 1 }
    let e = panelsEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 44, y: 34), CGPoint(x: 156, y: 106))           // a few px inside panel A
    #expect(e.editorDocument.annotations.last?.shape == .rect(TestImages.panelA) && taps == 1)
    drag(e, CGPoint(x: 205, y: 64), CGPoint(x: 256, y: 196), command: true)
    #expect(taps == 1)
    drag(e, CGPoint(x: 10, y: 150), CGPoint(x: 30, y: 200))            // plain page: nothing to snap to
    #expect(taps == 1)
    // Select & Crop on a fresh capture: the selection lands on the panel.
    let c = panelsEditor()
    c.currentTool = .crop
    drag(c, CGPoint(x: 43, y: 33), CGPoint(x: 157, y: 107))
    #expect(c.pendingCrop == TestImages.panelA && taps == 2)
}
