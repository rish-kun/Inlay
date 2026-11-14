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
