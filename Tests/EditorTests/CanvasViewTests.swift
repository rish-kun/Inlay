import AppKit
import Testing
import TestSupport
import Imaging
import Annotations
@testable import Editor

@MainActor private func render(_ canvas: CanvasView) -> CGImage {
    let size = canvas.bounds.size
    let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    canvas.layer!.render(in: ctx)
    return ctx.makeImage()!
}

@Test @MainActor func canvasShowsImageUpright() {
    let canvas = CanvasView(image: TestImages.topRowRed(width: 40, height: 40), scale: 1)
    let out = render(canvas)
    #expect(PixelReader.color(out, at: CGPoint(x: 5, y: 0))?.g == 0)
    #expect(PixelReader.color(out, at: CGPoint(x: 5, y: 10))?.g == 255)
}

@Test @MainActor func canvasDrawsShapesAtImagePixelsTopLeft() {
    let canvas = CanvasView(image: TestImages.solid(width: 100, height: 100, rgba: (255, 255, 255, 255)), scale: 1)
    var doc = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    doc.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 20, height: 20)),
                              style: .init(color: .palette[0], sizeStep: 0, line: .solid, fill: .opaque))))
    canvas.sync(with: doc)
    let out = render(canvas)
    #expect(PixelReader.color(out, at: CGPoint(x: 10, y: 10))?.g ?? 255 < 60)
    #expect(PixelReader.color(out, at: CGPoint(x: 10, y: 80))?.g == 255)
}

@Test @MainActor func canvasDrawsTextUpright() {
    let canvas = CanvasView(image: TestImages.solid(width: 200, height: 80, rgba: (255, 255, 255, 255)), scale: 1)
    var doc = EditorDocument(imageSize: CGSize(width: 200, height: 80))
    doc.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 4, y: 4), string: "T"),
                              style: .init(color: .palette[3], sizeStep: 7, line: .solid, fill: .none))))
    canvas.sync(with: doc)
    let out = render(canvas)
    let rows = (0..<80).map { y in (0..<80).contains { x in (PixelReader.color(out, at: CGPoint(x: x, y: y))?.r ?? 255) < 128 } }
    #expect((rows.firstIndex(of: true) ?? 99) < 25)
}

@Test @MainActor func cropAndRetinaMapping() {
    let canvas = CanvasView(image: TestImages.solid(width: 200, height: 100, rgba: (0, 0, 0, 255)), scale: 2)
    #expect(canvas.bounds.size == CGSize(width: 100, height: 50))
    var doc = EditorDocument(imageSize: CGSize(width: 200, height: 100), scale: 2)
    doc.apply(.crop(old: doc.cropRect, new: CGRect(x: 20, y: 10, width: 100, height: 60)))
    canvas.sync(with: doc)
    #expect(canvas.bounds.size == CGSize(width: 50, height: 30))
    // View is y-up: the top-left view point is the crop's top-left image pixel.
    #expect(canvas.imagePoint(fromView: CGPoint(x: 0, y: 30)) == CGPoint(x: 20, y: 10))
    #expect(canvas.imagePoint(fromView: CGPoint(x: 10, y: 0)) == CGPoint(x: 40, y: 70))
}

@Test @MainActor func syncOnlyTouchesChangedLayers() {
    let canvas = CanvasView(image: TestImages.solid(width: 50, height: 50, rgba: (255, 255, 255, 255)), scale: 1)
    var doc = EditorDocument(imageSize: CGSize(width: 50, height: 50))
    let a = Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 10, y: 10)), style: .default)
    let b = Annotation(id: UUID(), shape: .oval(CGRect(x: 5, y: 5, width: 10, height: 10)), style: .default)
    doc.apply(.add(a)); doc.apply(.add(b))
    canvas.sync(with: doc)
    let layerA = canvas.layer(for: a.id)
    var b2 = b; b2.style.sizeStep = 5
    doc.apply(.update(old: b, new: b2))
    canvas.sync(with: doc)
    #expect(canvas.layer(for: a.id) === layerA)
    doc.apply(.remove(a))
    canvas.sync(with: doc)
    #expect(canvas.layer(for: a.id) == nil && canvas.layer(for: b.id) != nil)
}

@Test @MainActor func canvasMapsPointsThroughBackdropOffset() {
    let canvas = CanvasView(image: TestImages.solid(width: 100, height: 100, rgba: (255, 255, 255, 255)), scale: 1)
    var doc = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    doc.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 20, shadow: 0, innerRadius: 0)))
    canvas.sync(with: doc)
    #expect(canvas.bounds.size == CGSize(width: 140, height: 140))
    #expect(canvas.imagePoint(fromView: CGPoint(x: 20, y: 120)) == .zero)
    #expect(canvas.viewPoint(fromImage: CGPoint(x: 100, y: 100)) == CGPoint(x: 120, y: 20))
    #expect(canvas.viewRect(fromImage: CGRect(x: 0, y: 0, width: 100, height: 100)) == CGRect(x: 20, y: 20, width: 100, height: 100))
    doc.undo()
    canvas.sync(with: doc)
    #expect(canvas.bounds.size == CGSize(width: 100, height: 100) && canvas.imagePoint(fromView: CGPoint(x: 0, y: 100)) == .zero)
}
