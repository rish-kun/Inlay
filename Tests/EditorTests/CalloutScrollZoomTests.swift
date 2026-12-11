import AppKit
import Testing
import TestSupport
import Annotations
@testable import Editor

// ⌥-scrolling with a magnifier selected changes its zoom, within its range, as one undo step per
// gesture; with nothing that zooms selected, the scroll is left to the canvas.

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.noise(width: 400, height: 300), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

private func zoom(_ a: Annotation?) -> CGFloat? {
    if case .magnifier(_, _, let z, _)? = a?.shape { return z }
    return nil
}

@Test @MainActor func optionScrollZoomsTheSelectedCalloutAsOneUndoStep() throws {
    let e = makeEditor()
    // Nothing selected: the canvas scrolls.
    #expect(!e.zoomSelectedMagnifier(delta: 4, precise: true, phase: .began, momentum: [], time: 0))
    let callout = Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 300, y: 200), radius: 40, zoom: 2,
                                                           callout: MagnifierCallout(source: CGPoint(x: 100, y: 100))),
                             style: AnnotationStyle(color: RGBAColor.palette[0], sizeStep: 2, line: .solid, fill: .none))
    e.apply(.add(callout))
    e.select(callout)
    let depth = e.editorDocument.undoDepth

    // A trackpad gesture: began, several changes, momentum (ignored), ended.
    #expect(e.zoomSelectedMagnifier(delta: 0, precise: true, phase: .began, momentum: [], time: 1))
    for t in 1...6 { #expect(e.zoomSelectedMagnifier(delta: 10, precise: true, phase: .changed, momentum: [], time: 1 + Double(t) / 60)) }
    let afterGesture = try #require(zoom(e.selected))
    #expect(e.zoomSelectedMagnifier(delta: 30, precise: true, phase: [], momentum: .changed, time: 1.2))
    #expect(e.zoomSelectedMagnifier(delta: 0, precise: true, phase: .ended, momentum: [], time: 1.3))
    #expect(afterGesture > 2 && afterGesture < 8 && zoom(e.selected) == afterGesture)
    #expect(e.editorDocument.undoDepth == depth + 1, "one gesture, one undo step")
    // The lens kept its size: it shows a smaller detail, larger.
    if case .magnifier(let c, let r, _, _)? = e.selected?.shape { #expect(c == CGPoint(x: 300, y: 200) && r == 40) }

    // Undo takes the whole gesture back.
    _ = e.editorDocument.undo()
    e.documentChanged()
    #expect(zoom(e.editorDocument.annotations.first) == 2)
    e.select(e.editorDocument.annotations.first)

    // A wheel: notches in quick succession are one step; one after a pause is another. Far past
    // the range, the zoom stops at 8×.
    for t in 0..<40 { e.zoomSelectedMagnifier(delta: 3, precise: false, phase: [], momentum: [], time: 10 + Double(t) * 0.05) }
    #expect(zoom(e.selected) == 8 && e.editorDocument.undoDepth == depth + 1)
    e.zoomSelectedMagnifier(delta: -2, precise: false, phase: [], momentum: [], time: 20)
    let out = try #require(zoom(e.selected))
    #expect(out < 8 && e.editorDocument.undoDepth == depth + 2)
    // Down to the bottom of the range.
    for t in 0..<60 { e.zoomSelectedMagnifier(delta: -3, precise: false, phase: [], momentum: [], time: 30 + Double(t) * 0.05) }
    #expect(zoom(e.selected) == 1.5)

    // A lift keeps its detail: its card grows with the zoom, within a lift's gentle range.
    let lift = Shape.magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 1.2,
                               callout: { var k = MagnifierCallout(source: CGPoint(x: 50, y: 50), lens: .rounded); k.look = .lift; return k }())
    let up = try #require(MagnifierCallout.zoomed(lift, by: 10))
    if case .magnifier(_, let r, let z, _) = up { #expect(z == AnnotationStyle.liftZooms.last && abs(r - 20 * z / 1.2) < 0.001) }
    #expect(MagnifierCallout.zoomed(.rect(CGRect(x: 0, y: 0, width: 4, height: 4)), by: 2) == nil)
}
