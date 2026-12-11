import AppKit
import Testing
import TestSupport
import Imaging
import Annotations
@testable import Editor

// Review fix (round 16): on a device backdrop the export drew the spotlight's dim under the
// annotations while the canvas layers it over them. Canvas and export now agree: an annotation
// outside the hole is dimmed in both, the hole is clear in both.

@MainActor private func render(_ canvas: CanvasView) -> CGImage {
    let size = canvas.bounds.size
    let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    canvas.layer!.render(in: ctx)
    return ctx.makeImage()!
}

@Test @MainActor func onADeviceTheCanvasAndTheExportDimAnArrowOutsideTheSpotlight() throws {
    let base = TestImages.solid(width: 118, height: 256, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 118, height: 256))
    var b = Backdrop(fill: .solid(RGBAColor(r: 0, g: 1, b: 0, a: 1)), padding: 20, shadow: 0)
    b.device = DeviceFrame(.phone)
    d.apply(.backdrop(old: nil, new: b))
    d.apply(.add(Annotation(id: UUID(), shape: .spotlight(CGRect(x: 20, y: 20, width: 70, height: 70), oval: false), style: .default)))
    // A thick red arrow well outside the hole.
    d.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 15, y: 190), to: CGPoint(x: 100, y: 190)),
                            style: .init(color: .palette[0], sizeStep: 6, line: .solid, fill: .none))))
    let canvas = CanvasView(image: base, scale: 1)
    canvas.sync(with: d)
    let shownOnCanvas = render(canvas)
    let exported = try #require(Exporter.render(base: base, document: d, scale: 1))
    #expect(shownOnCanvas.width == exported.width && shownOnCanvas.height == exported.height)
    let layout = try #require(d.backdropLayout)
    func pixel(_ image: CGImage, _ p: CGPoint) -> RGBA8? {
        PixelReader.color(image, at: CGPoint(x: layout.content.minX + p.x - d.canvasRect.minX, y: layout.content.minY + p.y - d.canvasRect.minY))
    }
    // On the arrow's shaft, outside the hole: dimmed red in both, alike.
    let onArrowCanvas = try #require(pixel(shownOnCanvas, CGPoint(x: 50, y: 190)))
    let onArrowExport = try #require(pixel(exported, CGPoint(x: 50, y: 190)))
    #expect(onArrowExport.r < 200 && onArrowExport.g < 40, "export: \(onArrowExport)")
    #expect(abs(Int(onArrowCanvas.r) - Int(onArrowExport.r)) <= 16 && abs(Int(onArrowCanvas.g) - Int(onArrowExport.g)) <= 16,
            "canvas \(onArrowCanvas) vs export \(onArrowExport)")
    // Inside the hole: the plain image in both; outside both, the same dim.
    #expect(pixel(shownOnCanvas, CGPoint(x: 55, y: 55))?.r == 255 && pixel(exported, CGPoint(x: 55, y: 55))?.r == 255)
    let dimCanvas = try #require(pixel(shownOnCanvas, CGPoint(x: 100, y: 130))), dimExport = try #require(pixel(exported, CGPoint(x: 100, y: 130)))
    #expect(abs(Int(dimCanvas.r) - Int(dimExport.r)) <= 8 && dimExport.r < 200)
}
