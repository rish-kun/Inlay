import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

private func white(_ w: Int = 100, _ h: Int = 100) -> CGImage { TestImages.solid(width: w, height: h, rgba: (255, 255, 255, 255)) }

@Test func counterNumbersIncrement() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    #expect(d.nextCounterNumber == 1)
    d.apply(.add(Annotation(id: UUID(), shape: .counter(center: .zero, number: 1), style: .default)))
    d.apply(.add(Annotation(id: UUID(), shape: .counter(center: .zero, number: 3), style: .default)))
    #expect(d.nextCounterNumber == 4)
}

@Test func spotlightDimsOutsideOnly() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .spotlight(CGRect(x: 25, y: 25, width: 50, height: 50), oval: false), style: .default)))
    let out = Exporter.render(base: white(), document: d, scale: 1)!
    let outside = PixelReader.color(out, at: CGPoint(x: 10, y: 10))!
    #expect(abs(Int(outside.r) - 128) <= 3 && outside.r == outside.b)
    #expect(PixelReader.color(out, at: CGPoint(x: 50, y: 50)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}

@Test func spotlightDarknessIsUndoable() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    #expect(d.spotlightDarkness == 5)
    d.apply(.spotlightDarkness(old: 5, new: 8))
    #expect(d.spotlightDarkness == 8)
    d.undo()
    #expect(d.spotlightDarkness == 5)
    d.redo()
    #expect(d.spotlightDarkness == 8)
}

@Test func highlightMultiplies() {
    var style = AnnotationStyle.default
    style.color = RGBAColor.highlighterPalette[0]   // #FFF68D
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .highlight(CGRect(x: 0, y: 0, width: 50, height: 100)), style: style)))
    d.apply(.add(Annotation(id: UUID(), shape: .highlight(CGRect(x: 50, y: 0, width: 50, height: 100)), style: style)))
    let blueRight = TestImages.solid(width: 100, height: 100, rgba: (0, 0, 255, 255))
    let onWhite = Exporter.render(base: white(), document: d, scale: 1)!
    #expect(PixelReader.color(onWhite, at: CGPoint(x: 20, y: 50)) == RGBA8(r: 255, g: 246, b: 141, a: 255))
    let onBlue = Exporter.render(base: blueRight, document: d, scale: 1)!
    let p = PixelReader.color(onBlue, at: CGPoint(x: 70, y: 50))!
    #expect(p.r == 0 && p.g == 0 && abs(Int(p.b) - 141) <= 2)
}

@Test func counterBoundsCentered() {
    var style = AnnotationStyle.default
    style.sizeStep = 2   // radius 12 pt
    let a = Annotation(id: UUID(), shape: .counter(center: CGPoint(x: 100, y: 100), number: 1), style: style)
    #expect(AnnotationGeometry.bounds(a, scale: 2) == CGRect(x: 76, y: 76, width: 48, height: 48))
    #expect(AnnotationGeometry.hitTest(a, CGPoint(x: 110, y: 110), tolerance: 0, scale: 2))
}

@Test func counterExportsFilledDisc() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .counter(center: CGPoint(x: 50, y: 50), number: 7), style: .default)))
    let out = Exporter.render(base: white(), document: d, scale: 1)!
    // Near the rim (inside the disc, away from the digit) is the annotation colour.
    #expect(PixelReader.color(out, at: CGPoint(x: 50, y: 40)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func newShapesMoveAndReshape() {
    let h = Annotation(id: UUID(), shape: .highlight(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
    #expect(AnnotationEditing.handles(for: h).count == 8)
    #expect(AnnotationEditing.moved(h, dx: 5, dy: 0).shape == .highlight(CGRect(x: 5, y: 0, width: 10, height: 10)))
    let s = Annotation(id: UUID(), shape: .spotlight(CGRect(x: 0, y: 0, width: 10, height: 10), oval: true), style: .default)
    #expect(AnnotationEditing.reshaped(s, handle: .corner(2), to: CGPoint(x: 20, y: 30), constrain: false).shape
            == .spotlight(CGRect(x: 0, y: 0, width: 20, height: 30), oval: true))
    let c = Annotation(id: UUID(), shape: .counter(center: .zero, number: 2), style: .default)
    #expect(AnnotationEditing.handles(for: c).isEmpty)
    #expect(AnnotationEditing.moved(c, dx: 1, dy: 1).shape == .counter(center: CGPoint(x: 1, y: 1), number: 2))
}
