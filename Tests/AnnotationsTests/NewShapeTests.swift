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

@Test func magnifierExportZoomsAboutItsCenter() {
    let base = TestImages.halves(width: 100, height: 100, top: (0, 0, 0), bottom: (255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 2), style: .default)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    // 8 px below the centre shows the source 4 px below it (white); 8 px above shows black.
    #expect(PixelReader.color(out, at: CGPoint(x: 50, y: 58))?.r == 255)
    #expect(PixelReader.color(out, at: CGPoint(x: 50, y: 42))?.r == 0)
    // Outside the lens the image is untouched: 15 px below the centre is white in the base…
    // …and inside the lens at +15 the source is +7.5 (still white), so check the border instead.
    let rim = PixelReader.color(out, at: CGPoint(x: 50, y: 30.5))!
    #expect(rim == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func magnifierHasSquareBox() {
    let m = Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 2), style: .default)
    #expect(m.shape.box == CGRect(x: 30, y: 30, width: 40, height: 40))
    let r = AnnotationEditing.reshaped(m, handle: .corner(2), to: CGPoint(x: 100, y: 90), constrain: false)
    #expect(r.shape == .magnifier(center: CGPoint(x: 65, y: 65), radius: 35, zoom: 2))
}

@Test func imageAnnotationExportsUpright() {
    let assets = ImageAssets()
    let id = assets.add(TestImages.topRowRed(width: 20, height: 20))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(Annotation(id: UUID(), shape: .image(asset: id, rect: CGRect(x: 10, y: 10, width: 20, height: 20)), style: .default)))
    let out = Exporter.render(base: white(), document: d, scale: 1, assets: assets)!
    #expect(PixelReader.color(out, at: CGPoint(x: 15, y: 10)) == RGBA8(r: 255, g: 0, b: 0, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 15, y: 29)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}

@Test func imageCornerKeepsAspect() {
    let a = Annotation(id: UUID(), shape: .image(asset: UUID(), rect: CGRect(x: 0, y: 0, width: 200, height: 100)), style: .default)
    let b = AnnotationEditing.reshaped(a, handle: .corner(2), to: CGPoint(x: 300, y: 100), constrain: false)
    #expect(b.shape.box == CGRect(x: 0, y: 0, width: 300, height: 150))
    let c = AnnotationEditing.reshaped(a, handle: .corner(2), to: CGPoint(x: 300, y: 100), constrain: true)
    #expect(c.shape.box == CGRect(x: 0, y: 0, width: 300, height: 100))
}

@Test func assetsPurgeKeepsReferenced() {
    let assets = ImageAssets()
    let keep = assets.add(white(2, 2)), drop = assets.add(white(2, 2))
    assets.purge(keeping: [keep])
    #expect(assets[keep] != nil && assets[drop] == nil)
}

@Test func magnifierPatchMatchesExport() {
    let base = TestImages.halves(width: 100, height: 100, top: (0, 0, 0), bottom: (255, 255, 255))
    let m = Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 2), style: .default)
    guard let patch = AnnotationRenderer.patch(for: m, context: RenderContext(base: base, assets: ImageAssets()), scale: 1) else {
        Issue.record(); return
    }
    let o = patch.rect.origin
    #expect(PixelReader.color(patch.image, at: CGPoint(x: 50 - o.x, y: 58 - o.y))?.r == 255)
    #expect(PixelReader.color(patch.image, at: CGPoint(x: 50 - o.x, y: 42 - o.y))?.r == 0)
}
