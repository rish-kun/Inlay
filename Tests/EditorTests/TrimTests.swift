import AppKit
import Testing
import TestSupport
import Annotations
@testable import Editor

@MainActor private func tallEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: 1200, height: 12000, rgba: (240, 240, 240, 255)), scale: 2,
                                  escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b))
}

@Test func cropEdgesAreHitNearTheEdgeOnly() {
    let r = CGRect(x: 0, y: 0, width: 1200, height: 12000)
    #expect(CropEdges.hit(r, at: CGPoint(x: 600, y: 3), tolerance: 10) == .top)
    #expect(CropEdges.hit(r, at: CGPoint(x: 600, y: 12008), tolerance: 10) == .bottom)
    #expect(CropEdges.hit(r, at: CGPoint(x: 1195, y: 11995), tolerance: 10) == [.bottom, .right])
    #expect(CropEdges.hit(r, at: CGPoint(x: 600, y: 600), tolerance: 10).isEmpty)
    #expect(CropEdges.hit(r, at: CGPoint(x: 600, y: 12030), tolerance: 10).isEmpty)
}

@Test func movedEdgesNeverCrossOver() {
    let r = CGRect(x: 0, y: 0, width: 100, height: 100)
    #expect(CropEdges.top.moved(r, dx: 50, dy: 30) == CGRect(x: 0, y: 30, width: 100, height: 70))
    #expect(CropEdges.bottom.moved(r, dx: 0, dy: -500) == CGRect(x: 0, y: 0, width: 100, height: CropEdges.minimumSide))
    #expect(CropEdges([.top, .left]).moved(r, dx: 10, dy: 20) == CGRect(x: 10, y: 20, width: 90, height: 80))
}

/// A scrolling capture trimmed in the editor: the whole image selected, the top edge dragged
/// down past a header, the bottom edge up past the end, Return; undo and Reset Crop bring it back,
/// and the crop travels with the document kept in the capture history.
@Test @MainActor func trimATallCaptureAtBothEndsThenReset() throws {
    let e = tallEditor()
    e.beginTrim()
    #expect(e.currentTool == .crop)
    #expect(e.pendingCrop == CGRect(x: 0, y: 0, width: 1200, height: 12000))
    drag(e, CGPoint(x: 600, y: 2), CGPoint(x: 600, y: 160))          // top edge, below the header
    drag(e, CGPoint(x: 600, y: 11998), CGPoint(x: 600, y: 9000))     // bottom edge, before the extra at the end
    #expect(e.pendingCrop == CGRect(x: 0, y: 158, width: 1200, height: 8844))
    #expect(e.handleKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!))
    let cropped = e.editorDocument.cropRect
    #expect(cropped == CGRect(x: 0, y: 158, width: 1200, height: 8844))

    // Kept with the capture's history entry and brought back with it.
    let state = e.historyState()
    let restored = tallEditor()
    restored.restore(state.document, images: state.images)
    #expect(restored.editorDocument.cropRect == cropped)

    e.editorUndo(nil)
    #expect(e.editorDocument.cropRect.size == CGSize(width: 1200, height: 12000))
    e.editorRedo(nil)
    e.resetCrop(nil)
    #expect(e.editorDocument.cropRect == CGRect(x: 0, y: 0, width: 1200, height: 12000))
}

/// A tall capture fitted to its width opens at its top, not its middle (where a zoom centres it).
@Test @MainActor func tallCaptureScrollsToItsTop() throws {
    let e = tallEditor()
    let window = try #require(e.window)
    window.setFrame(CGRect(x: 0, y: 0, width: 616, height: 935), display: false)
    e.setZoom(1)
    e.scrollToTop()
    let clip = e.scrollView.contentView
    let top = e.canvas.imagePoint(fromView: e.canvas.convert(CGPoint(x: 0, y: clip.documentVisibleRect.maxY), from: clip))
    // The image's first row is in view, with at most the canvas margin above it (in pixels at 2x).
    #expect(top.y <= 0 && top.y >= -2 * EditorWindowSizing.margin - 1)
}
