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
    #expect(d.extentLimit == CGRect(x: -12_000, y: -12_000, width: 24_200, height: 24_100))
    d.apply(.add(box(CGRect(x: -20, y: -9_000, width: 40, height: 50_000))))
    let r = d.canvasRect
    #expect(r.minY < -9_000 && r.maxY == 12_100 && r.minX < -20 && r.maxX == 200)
}

@Test func canvasGrowthStopsAtTheOutputCap() {
    // 24,200 × 24,100 px would be 583 MP: the growth shrinks evenly around the crop to fit 100 MP.
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100), scale: 2)
    d.apply(.add(box(CGRect(x: -20_000, y: -20_000, width: 50_000, height: 50_000))))
    let r = d.canvasRect
    #expect(r.contains(CGRect(x: 0, y: 0, width: 200, height: 100)) && d.extentLimit.contains(r))
    #expect(r.width * r.height <= d.outputPixelLimit && r.width * r.height > 0.98 * d.outputPixelLimit)
    #expect(d.fitsOutputLimit)
    // Also with a backdrop and a resize: what's exported fits.
    d.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 100, shadow: 0)))
    #expect(d.outputSize.width * d.outputSize.height <= d.outputPixelLimit && d.fitsOutputLimit)
    d.apply(.resize(old: 1, new: 0.5))
    #expect(d.canvasRect.width > r.width)   // half the size: room for twice the growth each way
    #expect(d.outputSize.width * d.outputSize.height <= d.outputPixelLimit)
    // A drag far out is capped the same way.
    let live = d.canvasRect(including: box(CGRect(x: 30_000, y: 0, width: 10, height: 10)))
    #expect(live.width * live.height <= d.outputPixelLimit * 4)
}

@Test func exportOverTheCapIsKnownBeforehand() {
    // Only the crop itself can be too big now: refused before anything is composed.
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 300))
    #expect(d.fitsOutputLimit)
    d.apply(.resize(old: 1, new: 30))   // 108 MP
    #expect(!d.fitsOutputLimit)
    #expect(Exporter.render(base: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), document: d, scale: 1) == nil)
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

// MARK: Crop cuts

@Test func whatACropCutStaysCutWhenTheCanvasGrowsPastIt() {
    // Drawn, cropped, then the canvas extended past the cut: the cut part stays cut, on export
    // and through undo and redo.
    let base = TestImages.solid(width: 400, height: 100, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 100))
    let a = box(CGRect(x: 150, y: 20, width: 200, height: 40))
    d.apply(.add(a))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 100)))
    #expect(d.clips[a.id] == CGRect(x: 0, y: 0, width: 200, height: 100))
    d.apply(.add(box(CGRect(x: 420, y: 20, width: 30, height: 30))))
    #expect(d.canvasRect.maxX > 450)
    func pixel(_ x: CGFloat) -> RGBA8? { Exporter.render(base: base, document: d, scale: 1).flatMap { PixelReader.color($0, at: CGPoint(x: x, y: 40)) } }
    #expect(pixel(180) == RGBA8(r: 255, g: 12, b: 1, a: 255))   // inside the crop: drawn
    #expect(pixel(300)?.a == 0)                                  // cut by it: neither box nor image
    _ = d.undo()
    _ = d.undo()   // before the crop: whole again
    #expect(d.clips.isEmpty)
    #expect(pixel(300) == RGBA8(r: 255, g: 12, b: 1, a: 255))
    _ = d.redo()
    _ = d.redo()
    #expect(pixel(300)?.a == 0)
    // It survives Restore Previous Capture.
    let back = EditorDocument(restoring: d.snapshot)
    #expect(back.clips == d.clips && back.canvasRect == d.canvasRect)
    // A round 12 snapshot (ids only) is cut at its crop.
    var old = d.snapshot
    old.clips = nil
    old.clipped = [a.id]
    #expect(EditorDocument(restoring: old).clips[a.id] == d.cropRect)
}

@Test func editingACutAnnotationMakesItWholeAgain() {
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 100))
    let a = box(CGRect(x: 150, y: 20, width: 200, height: 40))
    d.apply(.add(a))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 100)))
    var moved = a
    moved.shape = .rect(CGRect(x: 150, y: 30, width: 200, height: 40))
    d.apply(.update(old: a, new: moved))
    #expect(d.clips.isEmpty && d.canvasRect.maxX > 350)
    _ = d.undo()
    #expect(d.clips[a.id] != nil && d.canvasRect.maxX == 200)
}

@Test func cutsTurnWithTheImage() {
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 100))
    let a = box(CGRect(x: 150, y: 20, width: 200, height: 40))
    d.apply(.add(a))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 100)))
    d.apply(.rotate(clockwise: true))
    #expect(d.clips[a.id] == d.cropRect)
}

// MARK: Rasterize

@Test func rasterizeKeepsWhatTheCropCutTransparent() {
    // Cropped to the left half, then a box drawn past the crop over the cut half: Rasterize must
    // not bring the cut pixels back. The output is pixel-identical before and after.
    let base = TestImages.noise(width: 400, height: 100)
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 100))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 100)))
    d.apply(.add(box(CGRect(x: 280, y: 30, width: 40, height: 40))))
    d.apply(.add(Annotation(id: UUID(), shape: .spotlight(CGRect(x: 20, y: 20, width: 50, height: 50), oval: false), style: .default)))
    let before = Exporter.render(base: base, document: d, scale: 1)!
    let flat = Exporter.rasterize(base: base, document: d, scale: 1, assets: ImageAssets())!
    let after = Exporter.render(base: flat, document: d.rasterized(), scale: 1)!
    #expect(before.width == after.width && before.height == after.height)
    #expect(PixelReader.color(after, at: CGPoint(x: 250, y: 50))?.a == 0)
    #expect(PixelReader.color(after, at: CGPoint(x: 300, y: 50)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
    #expect(TestImages.pixelsEqual(before, after))
    // The image the crop hid outside the canvas is kept (a later Reset Crop shows it).
    #expect(d.canvasRect.maxX < 380 && flat.width == 400 && PixelReader.color(flat, at: CGPoint(x: 380, y: 50))?.a == 255)
}

// MARK: Backdrop shadow

@Test func backdropShadowReachesIntoTheRoundedCorners() {
    // The screenshot's rounded-off corners show the shadow beside them, not the bare fill.
    let base = TestImages.solid(width: 200, height: 120, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 120))
    d.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 48, shadow: 0.5, innerRadius: 10)))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    let c = d.backdropLayout!.content
    // The bottom-left corner's wedge, and just left of the screenshot at the same height.
    let wedge = PixelReader.color(out, at: CGPoint(x: c.minX, y: c.maxY - 1))!
    let beside = PixelReader.color(out, at: CGPoint(x: c.minX - 1, y: c.maxY - 1))!
    #expect(wedge.b < 235)   // darkened, not the plain fill (255)
    #expect(abs(Int(wedge.b) - Int(beside.b)) <= 12)
    #expect(PixelReader.color(out, at: CGPoint(x: c.midX, y: c.midY)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}
