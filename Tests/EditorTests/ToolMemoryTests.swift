import AppKit
import Testing
import TestSupport
import Annotations
@testable import Editor

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1))
    if a != b { e.canvas.onMouse?(.dragged(b, shift: false)) }
    e.canvas.onMouse?(.up(b))
}

@MainActor private func type(_ e: EditorWindowController, at p: CGPoint, _ text: String) {
    e.canvas.onMouse?(.down(p, shift: false, clicks: 1))
    e.textEditorForTests?.textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
}

/// With the Text tool, a press on text just typed drags it; a click without a drag edits it.
@Test @MainActor func textToolDragsTextAndClickEditsIt() {
    let e = makeEditor()
    e.currentTool = .text
    type(e, at: CGPoint(x: 40, y: 40), "Hello")
    // Clicking away ends the typing and leaves the text selected.
    drag(e, CGPoint(x: 300, y: 250), CGPoint(x: 300, y: 250))
    #expect(e.textEditorForTests == nil && e.selectionRect() != nil)
    drag(e, CGPoint(x: 48, y: 48), CGPoint(x: 148, y: 98))
    guard case .text(let origin, "Hello")? = e.editorDocument.annotations.first?.shape else { Issue.record("no text"); return }
    #expect(origin == CGPoint(x: 140, y: 90) && e.editorDocument.annotations.count == 1 && e.textEditorForTests == nil)
    drag(e, CGPoint(x: 148, y: 98), CGPoint(x: 148, y: 98))
    #expect(e.textEditorForTests?.existing?.id == e.editorDocument.annotations.first?.id)
}

/// A press on another text while typing ends the typing and moves that text in the same gesture;
/// on a box, the Text tool starts a label in it.
@Test @MainActor func pressWhileTypingMovesTextAndLabelsBoxes() {
    let e = makeEditor()
    var filled = AnnotationStyle.default; filled.fill = .opaque
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 200, y: 200, width: 100, height: 60)), style: filled)))
    e.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 20, y: 120), string: "Other"), style: .default)))
    e.currentTool = .text
    type(e, at: CGPoint(x: 20, y: 20), "Hi")
    drag(e, CGPoint(x: 26, y: 128), CGPoint(x: 126, y: 138))
    let origins = e.editorDocument.annotations.compactMap { a -> CGPoint? in if case .text(let o, "Other") = a.shape { o } else { nil } }
    #expect(origins == [CGPoint(x: 120, y: 130)] && e.textEditorForTests == nil && e.editorDocument.annotations.count == 3)
    type(e, at: CGPoint(x: 230, y: 220), "Box")
    #expect(e.textEditorForTests?.existing == nil && e.textEditorForTests != nil)
}

/// Each tool keeps its own size; colour is one choice. Both outlive the editor once there's a store.
@Test @MainActor func toolOptionsAreRememberedPerToolAndAcrossEditors() {
    let suite = "t-toolmemory-\(UUID())"
    defer { UserDefaults().removePersistentDomain(forName: suite) }
    let memory = ToolStyleMemory(store: UserDefaults(suiteName: suite)!)
    let e = makeEditor()
    e.styleMemory = memory
    e.currentTool = .arrow
    var s = e.currentStyle; s.sizeStep = 6; s.color = .palette[2]
    e.currentStyle = s
    e.currentTool = .text
    #expect(e.currentStyle.sizeStep == 2 && e.currentStyle.color == .palette[2])
    s = e.currentStyle; s.sizeStep = 4
    e.currentStyle = s
    e.currentTool = .arrow
    #expect(e.currentStyle.sizeStep == 6)
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 100))
    // Selecting an older shape shows its options without making them the choice.
    e.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 10, y: 250), to: CGPoint(x: 200, y: 250)), style: .default)))
    drag(e, CGPoint(x: 100, y: 250), CGPoint(x: 100, y: 250))
    #expect(e.currentStyle.sizeStep == AnnotationStyle.default.sizeStep)
    drag(e, CGPoint(x: 300, y: 50), CGPoint(x: 390, y: 60))
    #expect(e.editorDocument.annotations.last?.style.sizeStep == 6)
    let next = makeEditor()
    next.styleMemory = ToolStyleMemory(store: UserDefaults(suiteName: suite)!)   // as after a relaunch
    #expect(next.style(for: .arrow).sizeStep == 6 && next.style(for: .text).sizeStep == 4 && next.style(for: .arrow).color == .palette[2])
}

/// Options changed while typing restyle the text at once; only spaces is no text.
@Test @MainActor func optionsWhileTypingRestyleTheTextAndBlankTextIsDropped() {
    let e = makeEditor()
    e.currentTool = .text
    type(e, at: CGPoint(x: 20, y: 20), "Big")
    var s = e.optionsBar.style; s.sizeStep = 6
    e.optionsBar.onStyleChange?(s)
    #expect(e.textEditorForTests?.style.sizeStep == 6)
    drag(e, CGPoint(x: 300, y: 250), CGPoint(x: 300, y: 250))    // ends the typing
    type(e, at: CGPoint(x: 300, y: 250), "   \n")
    e.finishTextEditing()
    #expect(e.editorDocument.annotations.map(\.style.sizeStep) == [6] && e.style(for: .text).sizeStep == 6)
}

/// A double-click on text edits it with any tool: the counter the first click placed goes again, and
/// options changed then are the Text tool's (not the highlighter's, say).
@Test @MainActor func doubleClickEditsTextWithAnyToolAndItsOptionsAreTexts() {
    let e = makeEditor()
    e.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 20, y: 120), string: "Label"), style: .default)))
    e.currentTool = .counter
    e.canvas.onMouse?(.down(CGPoint(x: 30, y: 128), shift: false, clicks: 1))
    e.canvas.onMouse?(.up(CGPoint(x: 30, y: 128)))
    #expect(e.editorDocument.annotations.count == 2)
    e.canvas.onMouse?(.down(CGPoint(x: 30, y: 128), shift: false, clicks: 2))
    #expect(e.editorDocument.annotations.count == 1 && e.textEditorForTests?.existing != nil)
    e.finishTextEditing()
    e.currentTool = .highlighter
    let color = e.highlighterColor
    e.canvas.onMouse?(.down(CGPoint(x: 30, y: 128), shift: false, clicks: 2))
    var s = e.optionsBar.style; s.sizeStep = 5
    e.optionsBar.onStyleChange?(s)
    #expect(e.textEditorForTests?.style.sizeStep == 5 && e.highlighterColor == color && e.style(for: .text).sizeStep == 5)
}
