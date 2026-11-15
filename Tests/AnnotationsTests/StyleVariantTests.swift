import CoreGraphics
import Foundation
import Testing
@testable import Annotations

private func arrow(_ from: CGPoint, _ to: CGPoint, control: CGPoint? = nil, kind: ArrowKind = .straight) -> Annotation {
    var style = AnnotationStyle.default
    style.arrow = kind
    return Annotation(id: UUID(), shape: .arrow(from: from, to: to, control: control), style: style)
}

@Test func curvedArrowHeadFollowsTangent() {
    let a = arrow(.zero, CGPoint(x: 100, y: 0), control: CGPoint(x: 50, y: -50), kind: .curved)
    let head = AnnotationGeometry.fillPath(a)!
    let box = head.boundingBoxOfPath
    #expect(abs(box.maxX - 100) < 0.5)
    // The tangent at the end runs from the control (50,-50) to (100,0): the head's base sits up-left of the tip.
    #expect(box.minY < -1)
}

@Test func doubleArrowHasTwoHeads() {
    let a = arrow(.zero, CGPoint(x: 100, y: 0), kind: .double)
    let box = AnnotationGeometry.fillPath(a)!.boundingBoxOfPath
    #expect(box.minX <= 1 && box.maxX >= 99)
    let shaft = AnnotationGeometry.strokePath(a)!.boundingBoxOfPath
    #expect(shaft.minX > 1 && shaft.maxX < 99)
}

@Test func handDrawnArrowHasOpenHead() {
    let a = arrow(.zero, CGPoint(x: 100, y: 0), kind: .handDrawn)
    #expect(AnnotationGeometry.fillPath(a) == nil)
    #expect(AnnotationGeometry.strokePath(a)!.boundingBoxOfPath.maxX >= 95)
}

@Test func handDrawnIsDeterministic() {
    let square = CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100), transform: nil)
    let a = HandDrawn.path(square, seed: 7, amplitude: 2)
    let b = HandDrawn.path(square, seed: 7, amplitude: 2)
    let c = HandDrawn.path(square, seed: 8, amplitude: 2)
    #expect(a == b)
    #expect(a != c)
    #expect(a.boundingBoxOfPath.insetBy(dx: -4, dy: -4).contains(CGRect(x: 2, y: 2, width: 96, height: 96)))
}

@Test func handDrawnFillIsUnfilledOutline() {
    var style = AnnotationStyle.default
    style.fill = .handDrawn
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 100, height: 50)), style: style)
    #expect(AnnotationGeometry.fillPath(a) == nil)
    #expect(AnnotationGeometry.strokePath(a) != nil)
}

@Test func backgroundTextPicksContrastingInk() {
    #expect(RGBAColor.palette[4].prefersDarkText)    // #F7F4E7
    #expect(RGBAColor.palette[6].prefersDarkText)    // #FFDC2C
    #expect(!RGBAColor.palette[0].prefersDarkText)   // #FF0C01
    #expect(!RGBAColor.palette[3].prefersDarkText)   // #1C2B41
}

@Test func textBackgroundBoundsIncludePadding() {
    var style = AnnotationStyle.default
    let plain = Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 50, y: 50), string: "Hi"), style: style)
    style.text = .background
    let boxed = Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 50, y: 50), string: "Hi"), style: style)
    let pad = 0.3 * style.fontSize * 2
    let p = AnnotationGeometry.bounds(plain, scale: 2), b = AnnotationGeometry.bounds(boxed, scale: 2)
    #expect(abs(b.minX - (p.minX - pad)) < 0.01 && abs(b.width - (p.width + 2 * pad)) < 0.01)
}

@Test func highlighterPaletteMatchesShottr() {
    #expect(RGBAColor.highlighterPalette.count == 8)
    #expect(RGBAColor.highlighterPalette[0] == RGBAColor(r: 1, g: 246.0 / 255, b: 141.0 / 255, a: 1))
}
