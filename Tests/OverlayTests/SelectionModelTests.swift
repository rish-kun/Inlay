import CoreGraphics
import Testing
@testable import Overlay

private func dragged(_ m: inout SelectionModel, _ a: CGPoint, _ b: CGPoint, shift: Bool = false) {
    m.mouseDown(at: a); m.mouseDragged(to: b, shift: shift); m.mouseUp(at: b)
}

@Test func dragCreatesRect() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
    dragged(&m, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 50))
    #expect(m.rect == CGRect(x: 100, y: 50, width: 200, height: 50))
}

@Test func tinyDragIsNotASelection() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 12, y: 11))
    #expect(m.rect == nil)
}

@Test func selectionClampsToStartDisplay() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
    dragged(&m, CGPoint(x: 1200, y: 800), CGPoint(x: 1500, y: 1000))
    #expect(m.rect == CGRect(x: 1200, y: 800, width: 80, height: 32))
}

@Test func shiftMakesSquare() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000))
    m.mouseDown(at: .zero); m.mouseDragged(to: CGPoint(x: 200, y: 50), shift: true)
    #expect(m.rect?.width == m.rect?.height)
}

@Test func dragBodyMovesWithinBounds() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    m.mouseDown(at: CGPoint(x: 50, y: 50)); m.mouseDragged(to: CGPoint(x: 1000, y: 50), shift: false)
    #expect(m.rect?.maxX == 500 && m.rect?.width == 100)
}

@Test func cornerHandleResizes() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    #expect(m.handle(at: CGPoint(x: 110, y: 110), tolerance: 5) == .topRight)
    dragged(&m, CGPoint(x: 110, y: 110), CGPoint(x: 160, y: 130))
    #expect(m.rect == CGRect(x: 10, y: 10, width: 150, height: 120))
}

@Test func nudgeResizeAndMove() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    m.nudge(dx: 1, dy: 0, resize: false); #expect(m.rect?.minX == 11)
    m.nudge(dx: 1, dy: 0, resize: true);  #expect(m.rect?.width == 101)
}

// Final review, Important 5: a near-straight drag must not commit a sliver.
@Test func sliverDragIsNotASelection() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
    dragged(&m, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 101))
    #expect(m.rect == nil)
    dragged(&m, CGPoint(x: 100, y: 100), CGPoint(x: 101, y: 300))
    #expect(m.rect == nil)
}

// Round 8: holding Space mid-drag moves the selection (as macOS's own tool does); releasing it resumes resizing.
@Test func spaceMidDragMovesThenResumesResizing() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1000, height: 800))
    m.mouseDown(at: CGPoint(x: 100, y: 100)); m.mouseDragged(to: CGPoint(x: 200, y: 50), shift: false)
    #expect(m.rect == CGRect(x: 100, y: 50, width: 100, height: 50))
    m.beginMove(at: CGPoint(x: 200, y: 50))
    #expect(m.isMoving)
    m.mouseDragged(to: CGPoint(x: 260, y: 80), shift: false)
    #expect(m.rect == CGRect(x: 160, y: 80, width: 100, height: 50))   // same size, followed the pointer
    m.endMove(at: CGPoint(x: 260, y: 80))
    #expect(!m.isMoving)
    m.mouseDragged(to: CGPoint(x: 300, y: 100), shift: false)          // resizing again, from the moved anchor
    #expect(m.rect == CGRect(x: 160, y: 100, width: 140, height: 30))
    m.mouseUp(at: CGPoint(x: 300, y: 100))
    #expect(m.rect == CGRect(x: 160, y: 100, width: 140, height: 30))
}

@Test func spaceMoveStaysInsideBoundsAndResumesFromTheClampedAnchor() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 110, y: 110), shift: false)
    m.beginMove(at: CGPoint(x: 110, y: 110))
    m.mouseDragged(to: CGPoint(x: 1000, y: 110), shift: false)
    #expect(m.rect == CGRect(x: 400, y: 10, width: 100, height: 100))
    m.endMove(at: CGPoint(x: 1000, y: 110))
    m.mouseDragged(to: CGPoint(x: 480, y: 120), shift: false)
    #expect(m.rect == CGRect(x: 400, y: 10, width: 80, height: 110))
}

@Test func spaceMoveWhileResizingAHandle() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    m.mouseDown(at: CGPoint(x: 110, y: 110)); m.mouseDragged(to: CGPoint(x: 160, y: 130), shift: false)
    #expect(m.rect == CGRect(x: 10, y: 10, width: 150, height: 120))
    m.beginMove(at: CGPoint(x: 160, y: 130))
    m.mouseDragged(to: CGPoint(x: 170, y: 130), shift: false)
    #expect(m.rect == CGRect(x: 20, y: 10, width: 150, height: 120))
    m.endMove(at: CGPoint(x: 170, y: 130))
    m.mouseDragged(to: CGPoint(x: 180, y: 140), shift: false)
    #expect(m.rect == CGRect(x: 20, y: 10, width: 160, height: 130))
}

@Test func spaceMoveBeforeTheDragIsBigEnoughMovesItsStart() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    m.mouseDown(at: CGPoint(x: 100, y: 100)); m.mouseDragged(to: CGPoint(x: 101, y: 101), shift: false)
    #expect(m.rect == nil)
    m.beginMove(at: CGPoint(x: 101, y: 101))
    m.mouseDragged(to: CGPoint(x: 151, y: 101), shift: false)
    #expect(m.rect == nil)
    m.endMove(at: CGPoint(x: 151, y: 101))
    m.mouseDragged(to: CGPoint(x: 200, y: 150), shift: false)
    #expect(m.rect == CGRect(x: 150, y: 100, width: 50, height: 50))
}

@Test func spaceWithoutADragDoesNothing() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    #expect(!m.isDragging)
    m.beginMove(at: CGPoint(x: 10, y: 10))
    #expect(!m.isMoving)
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    #expect(!m.isDragging)
    m.beginMove(at: CGPoint(x: 110, y: 110))
    #expect(!m.isMoving && m.rect == CGRect(x: 10, y: 10, width: 100, height: 100))
}

@Test func mouseUpWhileMovingEndsTheMove() {
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 110, y: 110), shift: false)
    m.beginMove(at: CGPoint(x: 110, y: 110))
    m.mouseDragged(to: CGPoint(x: 120, y: 110), shift: false)
    m.mouseUp(at: CGPoint(x: 120, y: 110))
    #expect(!m.isMoving && !m.isDragging && m.rect == CGRect(x: 20, y: 10, width: 100, height: 100))
}

// Round 8: arrows nudge 1 pt, ⌥ makes it 10 pt; Shift resizes instead of moving.
@Test func optionArrowNudgesTenPoints() {
    #expect(SelectionModel.nudgeStep(option: false) == 1)
    #expect(SelectionModel.nudgeStep(option: true) == 10)
    var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
    dragged(&m, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 110))
    let step = SelectionModel.nudgeStep(option: true)
    m.nudge(dx: step, dy: 0, resize: false); #expect(m.rect == CGRect(x: 20, y: 10, width: 100, height: 100))
    m.nudge(dx: 0, dy: -step, resize: false); #expect(m.rect == CGRect(x: 20, y: 0, width: 100, height: 100))
    m.nudge(dx: 0, dy: -step, resize: false); #expect(m.rect?.minY == 0)          // held at the edge
    m.nudge(dx: step, dy: step, resize: true); #expect(m.rect == CGRect(x: 20, y: 0, width: 110, height: 110))
    m.nudge(dx: -step, dy: 0, resize: true); #expect(m.rect?.width == 100)
    for _ in 0..<40 { m.nudge(dx: step, dy: 0, resize: false) }
    #expect(m.rect?.maxX == 500 && m.rect?.width == 100)
}

// Round 8: with ⌘ held the pointer's effective position moves at a quarter of the device's speed.
@Test func precisionPointerSlowsMovementWhileEngaged() {
    let b = CGRect(x: 0, y: 0, width: 500, height: 400)
    var p = PrecisionPointer()
    #expect(p.track(CGPoint(x: 100, y: 100), delta: CGVector(dx: 8, dy: 4), bounds: b) == CGPoint(x: 100, y: 100))   // off: as is
    p.engage(at: CGPoint(x: 100, y: 100))
    #expect(p.isEngaged)
    // The event's own position is ignored (the cursor warps); only the device's delta counts.
    #expect(p.track(CGPoint(x: 140, y: 60), delta: CGVector(dx: 40, dy: -40), bounds: b) == CGPoint(x: 110, y: 90))
    #expect(p.track(CGPoint(x: 112, y: 90), delta: CGVector(dx: 2, dy: 0), bounds: b) == CGPoint(x: 110.5, y: 90))
    #expect(p.track(.zero, delta: CGVector(dx: -10_000, dy: 10_000), bounds: b) == CGPoint(x: 0, y: 400))         // held on the display
    p.release()
    #expect(!p.isEngaged)
    #expect(p.track(CGPoint(x: 7, y: 9), delta: CGVector(dx: 3, dy: 3), bounds: b) == CGPoint(x: 7, y: 9))
}

// Shift while creating keeps the selection square, whichever way the drag goes, within the display.
@Test func shiftDragIsSquareInEveryDirection() {
    let b = CGRect(x: 0, y: 0, width: 500, height: 400)
    for (to, side) in [(CGPoint(x: 260, y: 230), 60.0), (CGPoint(x: 120, y: 190), 80.0), (CGPoint(x: 600, y: 200), 200.0)] as [(CGPoint, CGFloat)] {
        var m = SelectionModel(bounds: b)
        m.mouseDown(at: CGPoint(x: 200, y: 200)); m.mouseDragged(to: to, shift: true)
        #expect(m.rect?.width == side && m.rect?.height == side, "to \(to): \(String(describing: m.rect))")
        #expect(b.contains(m.rect!))
    }
}
