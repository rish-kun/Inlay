import CoreGraphics
import Foundation
import Testing
@testable import Annotations

@Test func hitTestLineWithTolerance() {
    let a = Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 100, y: 0)), style: .default)
    #expect(AnnotationGeometry.hitTest(a, CGPoint(x: 50, y: 4), tolerance: 5))
    #expect(!AnnotationGeometry.hitTest(a, CGPoint(x: 50, y: 20), tolerance: 5))
}

@Test func boundsIncludeArrowHead() {
    let a = Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 0, y: 50), to: CGPoint(x: 100, y: 50)), style: .default)
    #expect(AnnotationGeometry.bounds(a).height > AnnotationStyle.default.strokeWidth)
    #expect(AnnotationGeometry.bounds(a).maxX >= 100)
}

@Test func unfilledRectHitsOnlyNearOutline() {
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 100, height: 100)), style: .default)
    #expect(AnnotationGeometry.hitTest(a, CGPoint(x: 1, y: 50), tolerance: 3))
    #expect(!AnnotationGeometry.hitTest(a, CGPoint(x: 50, y: 50), tolerance: 3))
}

@Test func arrowShaftStopsAtHeadBase() {
    let a = Annotation(id: UUID(), shape: .arrow(from: .zero, to: CGPoint(x: 100, y: 0)), style: .default)
    let shaft = AnnotationGeometry.strokePath(a)!.boundingBoxOfPath
    #expect(shaft.maxX < 100)
    #expect(AnnotationGeometry.fillPath(a)!.boundingBoxOfPath.maxX == 100)
}

@Test func fillPathOnlyWhenFilled() {
    let open = Annotation(id: UUID(), shape: .oval(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
    var filled = open; filled.style.fill = .translucent
    #expect(AnnotationGeometry.fillPath(open) == nil && AnnotationGeometry.fillPath(filled) != nil)
    let text = Annotation(id: UUID(), shape: .text(origin: .zero, string: "Hi"), style: .default)
    #expect(AnnotationGeometry.strokePath(text) == nil && AnnotationGeometry.bounds(text).width > 0)
}
