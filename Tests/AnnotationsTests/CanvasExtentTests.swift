import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

// The canvas grows past the image to take in annotations drawn or moved outside it (Shottr's
// auto-extending canvas), within 6,000 pt of the image on each side.

private let opaque = AnnotationStyle(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque)

private func box(_ r: CGRect, style: AnnotationStyle = opaque) -> Annotation {
    Annotation(id: UUID(), shape: .rect(r), style: style)
}

@Test func canvasIsTheCropWithNothingOutside() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 10, y: 10, width: 20, height: 20))))
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
    #expect(d.canvasRect == d.cropRect)
}

@Test func canvasGrowsToTakeInAnAnnotationAndShrinksBackOnUndo() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    let a = box(CGRect(x: 150, y: -40, width: 30, height: 20))
    d.apply(.add(a))
    let b = AnnotationGeometry.bounds(a)
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80).union(b).integral)
    #expect(d.canvasRect != d.cropRect)
    #expect(d.outputSize == d.canvasRect.size)
    _ = d.undo()
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
    _ = d.redo()
    #expect(d.canvasRect.maxX >= 180 && d.canvasRect.minY <= -40)
}

@Test func canvasShrinksWhenNothingReachesOutsideAnyMore() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    let a = box(CGRect(x: 150, y: 10, width: 30, height: 20))
    d.apply(.add(a))
    var moved = a
    moved.shape = .rect(CGRect(x: 20, y: 10, width: 30, height: 20))
    d.apply(.update(old: a, new: moved))
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
    _ = d.undo()
    #expect(d.canvasRect.maxX > 180)
}

@Test func liveAnnotationGrowsTheCanvasBeforeItIsCommitted() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    let a = box(CGRect(x: 20, y: 10, width: 30, height: 20))
    d.apply(.add(a))
    var dragged = a
    dragged.shape = .rect(CGRect(x: -60, y: 10, width: 30, height: 20))
    // A drag in progress: the moved copy counts, the stored one doesn't.
    let live = d.canvasRect(including: dragged)
    #expect(live.minX <= -60 && live.maxX == 100)
    let drawn = d.canvasRect(including: box(CGRect(x: 20, y: 100, width: 10, height: 10)))
    #expect(drawn.maxY >= 110 && drawn.minX == 0)
}

@Test func canvasStopsSixThousandPointsPastTheImage() {
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100), scale: 2)
    d.apply(.add(box(CGRect(x: -20_000, y: -20_000, width: 50_000, height: 50_000))))
    #expect(d.canvasRect == CGRect(x: -12_000, y: -12_000, width: 24_200, height: 24_100))
    #expect(d.extentLimit == d.canvasRect)
}

@Test func effectsOnTheImageNeverReachPastIt() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    var s = AnnotationStyle.default
    s.conceal = .erase
    d.apply(.add(Annotation(id: UUID(), shape: .conceal(CGRect(x: 60, y: 40, width: 100, height: 100), mode: .erase, regions: []), style: s)))
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
    d.apply(.add(Annotation(id: UUID(), shape: .highlight(CGRect(x: 90, y: 70, width: 30, height: 30)), style: .default)))
    d.apply(.add(Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 95, y: 75), radius: 30, zoom: 2), style: .default)))
    d.apply(.add(Annotation(id: UUID(), shape: .spotlight(CGRect(x: 60, y: 40, width: 100, height: 100), oval: false), style: .default)))
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 100, height: 80))
}

@Test func concealClampedToTheImageWhenDrawn() {
    let image = CGRect(x: 0, y: 0, width: 100, height: 80)
    let a = Annotation(id: UUID(), shape: .conceal(CGRect(x: 60, y: -10, width: 100, height: 50), mode: .blur, regions: []), style: .default)
    #expect(AnnotationGeometry.clampedToImage(a, imageRect: image)?.shape.box == CGRect(x: 60, y: 0, width: 40, height: 40))
    let outside = Annotation(id: UUID(), shape: .conceal(CGRect(x: 120, y: 0, width: 20, height: 20), mode: .blur, regions: []), style: .default)
    #expect(AnnotationGeometry.clampedToImage(outside, imageRect: image) == nil)
    let marker = Annotation(id: UUID(), shape: .highlight(CGRect(x: 90, y: 70, width: 30, height: 30)), style: .default)
    #expect(AnnotationGeometry.clampedToImage(marker, imageRect: image)?.shape.box == CGRect(x: 90, y: 70, width: 10, height: 10))
    let shape = box(CGRect(x: 120, y: 0, width: 20, height: 20))
    #expect(AnnotationGeometry.clampedToImage(shape, imageRect: image) == shape)
}

@Test func cropCutsWhatIsThereButLaterEditsExtendAgain() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    let a = box(CGRect(x: 80, y: 10, width: 40, height: 20))   // reaches past the right edge
    d.apply(.add(a))
    #expect(d.canvasRect.maxX > 100)
    let crop = CGRect(x: 0, y: 0, width: 50, height: 50)
    d.apply(.crop(old: d.cropRect, new: crop))
    #expect(d.canvasRect == crop)
    // Something new drawn beside the cropped image extends it again.
    let b = box(CGRect(x: 60, y: 10, width: 10, height: 10))
    d.apply(.add(b))
    #expect(d.canvasRect.maxX >= 70 && d.canvasRect.maxX < 80)
    // Moving the cut one makes it count again; undoing the move cuts it again.
    var moved = a
    moved.shape = .rect(CGRect(x: 80, y: 10, width: 41, height: 20))
    d.apply(.update(old: a, new: moved))
    #expect(d.canvasRect.maxX > 120)
    _ = d.undo()
    #expect(d.canvasRect.maxX < 80)
    _ = d.undo()   // the new box
    _ = d.undo()   // the crop
    #expect(d.canvasRect.maxX > 120)
    _ = d.redo()
    #expect(d.canvasRect == crop)
}

@Test func cropMayLieInTheExtendedArea() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: 10, width: 30, height: 20))))
    let crop = CGRect(x: 140, y: 0, width: 50, height: 40)
    d.apply(.crop(old: d.cropRect, new: crop))
    #expect(d.canvasRect == crop)
    #expect(d.outputSize == crop.size)
}

@Test func snapshotKeepsWhatACropCut() throws {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 80, y: 10, width: 40, height: 20))))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 50, height: 50)))
    let data = try JSONEncoder().encode(d.snapshot)
    let back = EditorDocument(restoring: try JSONDecoder().decode(EditorDocument.Snapshot.self, from: data))
    #expect(back.canvasRect == d.canvasRect)
    // A snapshot saved before canvases could extend still loads.
    var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    json["clipped"] = nil
    let old = try JSONDecoder().decode(EditorDocument.Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(EditorDocument(restoring: old).annotations.count == 1)
}

@Test func backdropWrapsTheExtendedCanvas() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: 10, width: 30, height: 20))))
    d.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 10, shadow: 0)))
    #expect(d.backdropLayout?.content.size == d.canvasRect.size)
    #expect(d.canvasSize == CGSize(width: d.canvasRect.width + 20, height: d.canvasRect.height + 20))
}

// MARK: Export

@Test func exportCoversTheExtendedCanvasWithTransparencyOutsideTheImage() {
    let base = TestImages.solid(width: 100, height: 80, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: 10, width: 30, height: 20))))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(CGSize(width: out.width, height: out.height) == d.outputSize)
    #expect(PixelReader.color(out, at: CGPoint(x: 50, y: 40)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 165, y: 20)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 120, y: 60))?.a == 0)
}

@Test func exportPlacesTheImageWhereTheCanvasGrewLeftAndUp() {
    let base = TestImages.solid(width: 100, height: 80, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    let a = box(CGRect(x: -50, y: -30, width: 20, height: 20))
    d.apply(.add(a))
    let origin = d.canvasRect.origin
    let out = Exporter.render(base: base, document: d, scale: 1)!
    // Image pixel (0, 0) lands at -origin in the output.
    #expect(PixelReader.color(out, at: CGPoint(x: -origin.x + 1, y: -origin.y + 1)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: -origin.x - 2, y: -origin.y + 1))?.a == 0)
    #expect(PixelReader.color(out, at: CGPoint(x: -40 - origin.x, y: -20 - origin.y)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func exportLeavesTheImageOutsideTheCropTransparent() {
    // The crop keeps the left half; a box reaching right extends the canvas over image pixels
    // the crop cut away: they stay cut (transparent), the box shows.
    let base = TestImages.solid(width: 100, height: 80, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 50, height: 80)))
    d.apply(.add(box(CGRect(x: 70, y: 10, width: 20, height: 20))))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(out.width > 50)
    #expect(PixelReader.color(out, at: CGPoint(x: 60, y: 60))?.a == 0)
    #expect(PixelReader.color(out, at: CGPoint(x: 80, y: 20)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func exportFillsTheExtendedAreaWithTheBackdrop() {
    let base = TestImages.solid(width: 100, height: 80, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: 10, width: 30, height: 20))))
    d.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 10, shadow: 0.5)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(CGSize(width: out.width, height: out.height) == d.canvasSize)
    // Inside the content, beside the image: the backdrop's fill, without the shadow's darkening.
    #expect(PixelReader.color(out, at: CGPoint(x: 10 + 120, y: 10 + 60)) == RGBA8(r: 0, g: 0, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 10 + 165, y: 10 + 20)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func blurOutsideTheImageDrawsNothing() {
    let base = TestImages.noise(width: 100, height: 80)
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: 10, width: 30, height: 20))))
    d.apply(.add(Annotation(id: UUID(), shape: .conceal(CGRect(x: 120, y: 40, width: 40, height: 30), mode: .blur, regions: []), style: .default)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(PixelReader.color(out, at: CGPoint(x: 140, y: 55))?.a == 0)
}

@Test func rasterizeKeepsWhatLiesOutsideTheImage() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.add(box(CGRect(x: 150, y: -20, width: 30, height: 20))))
    let rect = d.canvasRect
    #expect(d.rasterizeRect == rect)
    let flat = d.rasterized()
    #expect(flat.imageSize == rect.size)
    #expect(flat.annotations.isEmpty && !flat.canUndo)
    #expect(flat.cropRect == CGRect(origin: .zero, size: rect.size))
    #expect(flat.outputSize == d.outputSize)
}
