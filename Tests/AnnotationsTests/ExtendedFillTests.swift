import CoreGraphics
import Foundation
import ImageIO
import Testing
import TestSupport
import Imaging
@testable import Annotations

// Exports of an extended canvas with the image background: each side's own colour past the image.

private let dark = RGBA8(r: 0x22, g: 0x26, b: 0x2C, a: 255)
private let light = RGBA8(r: 0xE6, g: 0xE9, b: 0xEE, a: 255)
private let red = RGBA8(r: 255, g: 12, b: 1, a: 255)
private let opaque = AnnotationStyle(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque)

/// 200×100: a 40 px dark sidebar, light content.
private let base = TestImages.sidebar(width: 200, height: 100, sidebar: 40, dark: (dark.r, dark.g, dark.b), light: (light.r, light.g, light.b))

private func box(_ r: CGRect) -> Annotation { Annotation(id: UUID(), shape: .rect(r), style: opaque) }

/// Extended left (past the sidebar) and down (past the content), like a window drawn on past its edges.
private func extendedLeftAndDown() -> EditorDocument {
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100))
    d.apply(.add(box(CGRect(x: -60, y: 10, width: 20, height: 20))))
    d.apply(.add(box(CGRect(x: 150, y: 130, width: 20, height: 20))))
    return d
}

/// The pixel at image point `p` of an export of `d` (no backdrop).
private func pixel(_ out: CGImage, _ d: EditorDocument, _ p: CGPoint) -> RGBA8? {
    PixelReader.color(out, at: CGPoint(x: p.x - d.canvasRect.minX, y: p.y - d.canvasRect.minY))
}

@Test func pngExportFillsEachSideWithItsOwnBackground() throws {
    let d = extendedLeftAndDown()
    #expect(d.canvasRect.minX < -60 && d.canvasRect.maxY > 150)
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    #expect(pixel(out, d, CGPoint(x: -20, y: 60)) == dark)     // left of the sidebar: the sidebar goes on
    #expect(pixel(out, d, CGPoint(x: 100, y: 120)) == light)   // below the content: the content
    #expect(pixel(out, d, CGPoint(x: -20, y: 120)) == dark)    // the bottom-left corner continues the sidebar
    #expect(pixel(out, d, CGPoint(x: 20, y: 120)) == dark)     // and so does the bottom band under it
    #expect(pixel(out, d, CGPoint(x: 10, y: 50)) == dark && pixel(out, d, CGPoint(x: 100, y: 50)) == light)   // the image itself
    #expect(pixel(out, d, CGPoint(x: -50, y: 20)) == red && pixel(out, d, CGPoint(x: 160, y: 140)) == red)   // the annotations on top
    // Nothing is transparent.
    for p in [CGPoint(x: d.canvasRect.minX, y: d.canvasRect.minY), CGPoint(x: d.canvasRect.maxX - 1, y: d.canvasRect.maxY - 1)] {
        #expect(pixel(out, d, p)?.a == 255)
    }
    // Transparent keeps today's export.
    let clear = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .transparent))
    #expect(pixel(clear, d, CGPoint(x: -20, y: 60))?.a == 0)
}

@Test func jpegExportShowsTheBackgroundNotWhite() throws {
    let d = extendedLeftAndDown()
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    let data = try ImageEncoder.encode(out, as: .jpeg, downscaleTo1x: false, scale: 1)
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let jpeg = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    func near(_ a: RGBA8?, _ b: RGBA8) -> Bool {
        guard let a else { return false }
        return abs(Int(a.r) - Int(b.r)) <= 6 && abs(Int(a.g) - Int(b.g)) <= 6 && abs(Int(a.b) - Int(b.b)) <= 6
    }
    #expect(near(pixel(jpeg, d, CGPoint(x: -20, y: 60)), dark))
    #expect(near(pixel(jpeg, d, CGPoint(x: 100, y: 125)), light))
}

@Test func pastACropTheFillIsTheCropsOwnEdges() throws {
    // Cropped to the content (no sidebar), then drawn on past the crop's left: the canvas grows over
    // the cut sidebar, which shows the crop's light edge, not the dark pixels the crop cut.
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 60, y: 0, width: 140, height: 100)))
    d.apply(.add(box(CGRect(x: -30, y: 40, width: 20, height: 20))))
    #expect(d.canvasRect.minX <= -30 && d.shownRect == CGRect(x: 60, y: 0, width: 140, height: 100))
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    #expect(pixel(out, d, CGPoint(x: 20, y: 20)) == light)   // over the cut sidebar
    #expect(pixel(out, d, CGPoint(x: -5, y: 80)) == light)   // past the image
    #expect(pixel(out, d, CGPoint(x: 100, y: 50)) == light)
}

@Test func backdropFramesTheFilledCanvas() throws {
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100))
    d.apply(.add(box(CGRect(x: 250, y: 10, width: 20, height: 20))))
    d.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 10, shadow: 0)))
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    // Inside the frame, right of the image: the content's background, not the backdrop's blue.
    #expect(PixelReader.color(out, at: CGPoint(x: 10 + 225, y: 10 + 80)) == light)
    // Outside the frame: the backdrop.
    #expect(PixelReader.color(out, at: CGPoint(x: 4, y: 60)) == RGBA8(r: 0, g: 0, b: 255, a: 255))
}

@Test func rasterizeBakesTheFillAndKeepsTheOutput() throws {
    let d = extendedLeftAndDown()
    let before = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    let flat = try #require(Exporter.rasterize(base: base, document: d, scale: 1, assets: ImageAssets(), extended: .imageBackground))
    let after = try #require(Exporter.render(base: flat, document: d.rasterized(), scale: 1, extended: .imageBackground))
    #expect(TestImages.pixelsEqual(before, after))
    #expect(PixelReader.color(flat, at: CGPoint(x: -20 - d.rasterizeRect.minX, y: 60 - d.rasterizeRect.minY)) == dark)
}

@Test func undoTakesTheFillAwayWithTheExtension() throws {
    var d = extendedLeftAndDown()
    _ = d.undo(); _ = d.undo()
    #expect(d.canvasRect == CGRect(x: 0, y: 0, width: 200, height: 100))
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    #expect(TestImages.pixelsEqual(out, try #require(Exporter.render(base: base, document: d, scale: 1, extended: .transparent))))
    _ = d.redo()
    let again = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    #expect(pixel(again, d, CGPoint(x: -20, y: 60)) == dark)
}

@Test func effectsStayOnTheImageOverTheFill() throws {
    // A blur dragged past the image blurs only the image: the fill beside it stays flat.
    var d = extendedLeftAndDown()
    d.apply(.add(Annotation(id: UUID(), shape: .conceal(CGRect(x: -40, y: 40, width: 120, height: 40), mode: .blur, regions: []), style: .default)))
    let out = try #require(Exporter.render(base: base, document: d, scale: 1, extended: .imageBackground))
    #expect(pixel(out, d, CGPoint(x: -20, y: 60)) == dark)
}
