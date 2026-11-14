import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

@Test func exportDrawsFilledRect() {
    let base = TestImages.solid(width: 100, height: 100, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 10, y: 10, width: 30, height: 30)),
                            style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(PixelReader.color(out, at: CGPoint(x: 25, y: 25)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 80, y: 80)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}

@Test func exportRespectsCropAndTopLeftOrigin() {
    let base = TestImages.topRowRed(width: 100, height: 100)
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 50, height: 20)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(out.width == 50 && out.height == 20)
    #expect(PixelReader.color(out, at: .zero)?.r == 255)
    #expect(PixelReader.color(out, at: CGPoint(x: 0, y: 1))?.g == 255)
}

@Test func annotationsUseImagePixelsTopLeft() {
    let base = TestImages.solid(width: 100, height: 100, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 10, height: 10)),
                            style: .init(color: .palette[0], sizeStep: 0, line: .solid, fill: .opaque))))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 5, y: 5, width: 50, height: 50)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(PixelReader.color(out, at: CGPoint(x: 2, y: 2))?.g == 12)    // image (7,7): inside the rect
    #expect(PixelReader.color(out, at: CGPoint(x: 2, y: 40))?.g == 255)  // image (7,45): outside
}

@Test func translucentFillIsHalfAlpha() {
    let base = TestImages.solid(width: 20, height: 20, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 20, height: 20))
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 20, height: 20)),
                            style: .init(color: .palette[0], sizeStep: 0, line: .solid, fill: .translucent))))
    let g = PixelReader.color(Exporter.render(base: base, document: d, scale: 1)!, at: CGPoint(x: 10, y: 10))!.g
    #expect((120...140).contains(g))
}

@Test func strokeWidthScalesWithRetina() {
    let a = Annotation(id: UUID(), shape: .line(from: CGPoint(x: 0, y: 50), to: CGPoint(x: 100, y: 50)), style: .default)
    #expect(AnnotationGeometry.bounds(a, scale: 2).height == 2 * AnnotationGeometry.bounds(a, scale: 1).height)
}

@Test func textIsDrawnUpright() {
    let base = TestImages.solid(width: 200, height: 60, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 60))
    d.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 4, y: 4), string: "T"),
                            style: .init(color: .palette[3], sizeStep: 7, line: .solid, fill: .none))))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    // "T": its crossbar sits near the top of the text box; the bottom-left corner of the box is blank.
    let rows = (4..<60).map { y in (4..<60).contains { x in (PixelReader.color(out, at: CGPoint(x: x, y: y))?.r ?? 255) < 128 } }
    let firstInk = rows.firstIndex(of: true) ?? 99
    #expect(firstInk < 25)
}
