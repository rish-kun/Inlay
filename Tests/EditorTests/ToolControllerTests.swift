import CoreGraphics
import Foundation
import Testing
import Annotations
@testable import Editor

@Test @MainActor func dragCreatesArrow() {
    let t = ToolController(tool: .arrow, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil); _ = t.mouseDragged(CGPoint(x: 100, y: 10), shift: false)
    guard case .add(let a)? = t.mouseUp(CGPoint(x: 100, y: 10)), case .arrow(let f, let to, _) = a.shape else { Issue.record(); return }
    #expect(f == CGPoint(x: 10, y: 10) && to == CGPoint(x: 100, y: 10))
}

@Test @MainActor func clickWithoutDragAddsNothing() {
    let t = ToolController(tool: .rectangle, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil)
    #expect(t.mouseUp(CGPoint(x: 11, y: 10)) == nil)
}

@Test @MainActor func draggingExistingAnnotationMovesIt() {
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
    let t = ToolController(tool: .arrow, style: .default)
    _ = t.mouseDown(CGPoint(x: 5, y: 5), shift: false, hit: a); _ = t.mouseDragged(CGPoint(x: 25, y: 15), shift: false)
    guard case .update(let old, let new)? = t.mouseUp(CGPoint(x: 25, y: 15)), case .rect(let r) = new.shape else { Issue.record(); return }
    #expect(old == a && r.origin == CGPoint(x: 20, y: 10))
}

@Test @MainActor func clickOnExistingAnnotationOnlySelects() {
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
    let t = ToolController(tool: .rectangle, style: .default)
    _ = t.mouseDown(CGPoint(x: 5, y: 5), shift: false, hit: a)
    #expect(t.mouseUp(CGPoint(x: 5, y: 5)) == nil)
}

@Test @MainActor func shiftConstrainsLineTo45Degrees() {
    let t = ToolController(tool: .line, style: .default)
    _ = t.mouseDown(.zero, shift: true, hit: nil); _ = t.mouseDragged(CGPoint(x: 100, y: 8), shift: true)
    guard case .add(let a)? = t.mouseUp(CGPoint(x: 100, y: 8)), case .line(_, let to) = a.shape else { Issue.record(); return }
    #expect(to.y == 0)
}

@Test @MainActor func shiftMakesSquareRect() {
    let t = ToolController(tool: .rectangle, style: .default)
    _ = t.mouseDown(.zero, shift: true, hit: nil); _ = t.mouseDragged(CGPoint(x: 50, y: 20), shift: true)
    guard case .add(let a)? = t.mouseUp(CGPoint(x: 50, y: 20)), case .rect(let r) = a.shape else { Issue.record(); return }
    #expect(r.width == r.height && r.width == 50)
}

@Test @MainActor func freehandCollectsPoints() {
    let t = ToolController(tool: .freehand, style: .default)
    _ = t.mouseDown(.zero, shift: false, hit: nil)
    for x in stride(from: 5, through: 50, by: 5) { _ = t.mouseDragged(CGPoint(x: CGFloat(x), y: CGFloat(x) / 2), shift: false) }
    guard case .add(let a)? = t.mouseUp(CGPoint(x: 50, y: 25)), case .freehand(let pts) = a.shape else { Issue.record(); return }
    #expect(pts.count >= 10 && pts.first == .zero)
}

@Test @MainActor func cropDragLeavesPendingCropNotAnOp() {
    let t = ToolController(tool: .crop, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil)
    guard case .cropPreview(let r) = t.mouseDragged(CGPoint(x: 60, y: 40), shift: false) else { Issue.record(); return }
    #expect(r == CGRect(x: 10, y: 10, width: 50, height: 30))
    #expect(t.mouseUp(CGPoint(x: 60, y: 40)) == nil && t.pendingCrop == r)
}

@Test @MainActor func newAnnotationsUseCurrentStyle() {
    var style = AnnotationStyle.default; style.sizeStep = 6; style.color = .palette[2]
    let t = ToolController(tool: .oval, style: style)
    _ = t.mouseDown(.zero, shift: false, hit: nil); _ = t.mouseDragged(CGPoint(x: 30, y: 30), shift: false)
    guard case .add(let a)? = t.mouseUp(CGPoint(x: 30, y: 30)) else { Issue.record(); return }
    #expect(a.style == style)
}

@Test @MainActor func previewAndCommitShareOneID() {
    let t = ToolController(tool: .rectangle, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil)
    guard case .preview(let a) = t.mouseDragged(CGPoint(x: 50, y: 50), shift: false),
          case .preview(let b) = t.mouseDragged(CGPoint(x: 60, y: 60), shift: false),
          case .add(let c)? = t.mouseUp(CGPoint(x: 70, y: 70)) else { Issue.record(); return }
    #expect(a.id == b.id && b.id == c.id)
}

@Test @MainActor func reshapeProducesUpdate() {
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
    let t = ToolController(tool: .crop, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: a, handle: (a, .corner(2)))
    guard case .moving(let live) = t.mouseDragged(CGPoint(x: 30, y: 20), shift: false) else { Issue.record(); return }
    #expect(live.shape == .rect(CGRect(x: 0, y: 0, width: 30, height: 20)))
    guard case .update(let old, let new)? = t.mouseUp(CGPoint(x: 30, y: 20)) else { Issue.record(); return }
    #expect(old == a && new.shape == .rect(CGRect(x: 0, y: 0, width: 30, height: 20)))
}

@Test @MainActor func flatSpotlightIsNotCreated() {
    let t = ToolController(tool: .spotlight, style: .default)
    _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil)
    _ = t.mouseDragged(CGPoint(x: 60, y: 11), shift: false)
    #expect(t.mouseUp(CGPoint(x: 60, y: 11)) == nil)
}
