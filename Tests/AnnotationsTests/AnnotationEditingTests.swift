import CoreGraphics
import Foundation
import Testing
@testable import Annotations

private func make(_ shape: Shape, _ edit: (inout AnnotationStyle) -> Void = { _ in }) -> Annotation {
    var s = AnnotationStyle.default
    edit(&s)
    return Annotation(id: UUID(), shape: shape, style: s)
}

@Test func rectHasEightHandlesClockwise() {
    let a = make(.rect(CGRect(x: 10, y: 10, width: 100, height: 50)))
    let h = AnnotationEditing.handles(for: a)
    #expect(h.count == 8)
    #expect(h.first { $0.0 == .corner(0) }?.1 == CGPoint(x: 10, y: 10))
    #expect(h.first { $0.0 == .corner(2) }?.1 == CGPoint(x: 110, y: 60))
    #expect(h.first { $0.0 == .edge(1) }?.1 == CGPoint(x: 110, y: 35))
}

@Test func dragRectCornerResizes() {
    let a = make(.rect(CGRect(x: 10, y: 10, width: 100, height: 50)))
    let b = AnnotationEditing.reshaped(a, handle: .corner(2), to: CGPoint(x: 150, y: 80), constrain: false)
    #expect(b.shape == .rect(CGRect(x: 10, y: 10, width: 140, height: 70)))
    #expect(b.id == a.id)
}

@Test func dragEdgeMovesOneSide() {
    let a = make(.oval(CGRect(x: 10, y: 10, width: 100, height: 50)))
    let b = AnnotationEditing.reshaped(a, handle: .edge(0), to: CGPoint(x: 999, y: 0), constrain: false)
    #expect(b.shape == .oval(CGRect(x: 10, y: 0, width: 100, height: 60)))
}

@Test func dragPastOppositeEdgeNormalizes() {
    let a = make(.rect(CGRect(x: 10, y: 10, width: 100, height: 50)))
    let b = AnnotationEditing.reshaped(a, handle: .corner(0), to: CGPoint(x: 130, y: 70), constrain: false)
    #expect(b.shape == .rect(CGRect(x: 110, y: 60, width: 20, height: 10)))
}

@Test func constrainedCornerMakesSquare() {
    let a = make(.rect(CGRect(x: 0, y: 0, width: 100, height: 50)))
    let b = AnnotationEditing.reshaped(a, handle: .corner(2), to: CGPoint(x: 80, y: 30), constrain: true)
    #expect(b.shape == .rect(CGRect(x: 0, y: 0, width: 80, height: 80)))
}

@Test func lineEndpointsAndConstrain() {
    let a = make(.line(from: .zero, to: CGPoint(x: 100, y: 0)))
    #expect(AnnotationEditing.handles(for: a).map(\.0) == [.start, .end])
    let b = AnnotationEditing.reshaped(a, handle: .end, to: CGPoint(x: 100, y: 7), constrain: true)
    #expect(b.shape == .line(from: .zero, to: CGPoint(x: hypot(CGFloat(100), CGFloat(7)), y: 0)))
}

@Test func arrowControlHandleBends() {
    let a = make(.arrow(from: .zero, to: CGPoint(x: 100, y: 0), control: CGPoint(x: 50, y: 0)), { $0.arrow = .curved })
    #expect(AnnotationEditing.handles(for: a).map(\.0) == [.start, .end, .control])
    let b = AnnotationEditing.reshaped(a, handle: .control, to: CGPoint(x: 50, y: -40), constrain: false)
    #expect(b.shape == .arrow(from: .zero, to: CGPoint(x: 100, y: 0), control: CGPoint(x: 50, y: -40)))
    // A straight arrow has no bend handle.
    let straight = make(.arrow(from: .zero, to: CGPoint(x: 100, y: 0)))
    #expect(AnnotationEditing.handles(for: straight).map(\.0) == [.start, .end])
}

@Test func freehandAndTextHaveNoHandles() {
    #expect(AnnotationEditing.handles(for: make(.freehand([.zero, CGPoint(x: 9, y: 9)]))).isEmpty)
    #expect(AnnotationEditing.handles(for: make(.text(origin: .zero, string: "x"))).isEmpty)
}

@Test func movedShiftsEveryPoint() {
    let a = make(.arrow(from: .zero, to: CGPoint(x: 10, y: 0), control: CGPoint(x: 5, y: 5)))
    #expect(AnnotationEditing.moved(a, dx: 1, dy: 2).shape == .arrow(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 11, y: 2), control: CGPoint(x: 6, y: 7)))
}
