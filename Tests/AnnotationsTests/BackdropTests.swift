import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

private func backdrop(_ fill: Backdrop.Fill = .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: CGFloat = 48, shadow: Double = 0,
                      inset: CGFloat = 0, outer: CGFloat = 0, inner: CGFloat = 0, aspect: Backdrop.Aspect = .free) -> Backdrop {
    Backdrop(fill: fill, padding: padding, shadow: shadow, inset: inset, outerRadius: outer, innerRadius: inner, aspect: aspect)
}

@Test func backdropLayoutScalesPaddingByCaptureScale() {
    let two = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: backdrop(), scale: 2)
    #expect(two == BackdropLayout(canvas: CGSize(width: 392, height: 292), content: CGRect(x: 96, y: 96, width: 200, height: 100)))
    let one = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: backdrop(), scale: 1)
    #expect(one.canvas == CGSize(width: 296, height: 196))
    let inset = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: backdrop(padding: 10, inset: 5), scale: 1)
    #expect(inset == BackdropLayout(canvas: CGSize(width: 230, height: 130), content: CGRect(x: 10, y: 10, width: 210, height: 110)))
}

@Test func aspectGrowsShortSide() {
    let l = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: backdrop(padding: 0, aspect: .square), scale: 1)
    #expect(l == BackdropLayout(canvas: CGSize(width: 200, height: 200), content: CGRect(x: 0, y: 50, width: 200, height: 100)))
    let wide = BackdropRenderer.layout(contentSize: CGSize(width: 100, height: 100), backdrop: backdrop(padding: 0, aspect: .sixteenNine), scale: 1)
    #expect(abs(wide.canvas.width / wide.canvas.height - 16.0 / 9) < 0.02 && wide.canvas.height == 100)
}

@Test func renderedBackdropMatchesLayoutAndFill() {
    let base = TestImages.topRowRed(width: 100, height: 50)
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 50))
    d.apply(.backdrop(old: nil, new: backdrop(padding: 10)))
    #expect(d.outputSize == CGSize(width: 120, height: 70))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(out.width == 120 && out.height == 70)
    #expect(PixelReader.color(out, at: CGPoint(x: 2, y: 2)) == RGBA8(r: 0, g: 0, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 60, y: 10)) == RGBA8(r: 255, g: 0, b: 0, a: 255))     // the image's red top row
    #expect(PixelReader.color(out, at: CGPoint(x: 60, y: 40)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    d.undo()
    #expect(d.backdrop == nil && Exporter.render(base: base, document: d, scale: 1)!.width == 100)
}

@Test func outerRadiusMakesCornersTransparent() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 50))
    d.apply(.backdrop(old: nil, new: backdrop(padding: 10, outer: 20)))
    let out = Exporter.render(base: TestImages.solid(width: 100, height: 50, rgba: (255, 255, 255, 255)), document: d, scale: 1)!
    #expect(PixelReader.color(out, at: .zero)?.a == 0)
    #expect(PixelReader.color(out, at: CGPoint(x: 60, y: 2))?.a == 255)
}

@Test func backdropCoversCropNotWholeImage() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 40, height: 30)))
    d.apply(.backdrop(old: nil, new: backdrop(padding: 5)))
    let out = Exporter.render(base: TestImages.topRowRed(width: 100, height: 100), document: d, scale: 1)!
    #expect(out.width == 50 && out.height == 40)
    #expect(PixelReader.color(out, at: CGPoint(x: 20, y: 5))?.g == 0)   // crop's top row (red)
}

@Test func meshImageInterpolatesCorners() {
    let mesh = BackdropRenderer.meshImage([RGBAColor(r: 1, g: 0, b: 0, a: 1), RGBAColor(r: 0, g: 1, b: 0, a: 1),
                                           RGBAColor(r: 0, g: 0, b: 1, a: 1), RGBAColor(r: 1, g: 1, b: 1, a: 1)])
    #expect(mesh.width == 64)
    #expect(PixelReader.color(mesh, at: .zero)?.r == 255)                         // top-left red
    #expect(PixelReader.color(mesh, at: CGPoint(x: 63, y: 0))?.g == 255)          // top-right green
    #expect(PixelReader.color(mesh, at: CGPoint(x: 0, y: 63))?.b == 255)          // bottom-left blue
}

@Test func presetsAndDefault() {
    #expect(Backdrop.presets.count == 12)
    #expect(Backdrop.default.padding == 48 && Backdrop.default.innerRadius == 10 && Backdrop.default.aspect == .free)
}

@Test func insetFrameUsesEdgeColour() {
    var d = EditorDocument(imageSize: CGSize(width: 60, height: 40))
    d.apply(.backdrop(old: nil, new: backdrop(padding: 10, inset: 6)))
    let out = Exporter.render(base: TestImages.solid(width: 60, height: 40, rgba: (0, 160, 0, 255)), document: d, scale: 1)!
    #expect(PixelReader.color(out, at: CGPoint(x: 12, y: 30)) == RGBA8(r: 0, g: 160, b: 0, a: 255))   // in the frame
    #expect(PixelReader.color(out, at: CGPoint(x: 5, y: 30)) == RGBA8(r: 0, g: 0, b: 255, a: 255))    // padding
}

@Test func shadowDarkensBelowTheScreenshot() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 60))
    d.apply(.backdrop(old: nil, new: backdrop(.solid(RGBAColor(r: 1, g: 1, b: 1, a: 1)), padding: 40, shadow: 1, inner: 8)))
    let out = Exporter.render(base: TestImages.solid(width: 100, height: 60, rgba: (255, 0, 0, 255)), document: d, scale: 1)!
    let below = PixelReader.color(out, at: CGPoint(x: 90, y: 108))!   // just under the screenshot (it ends at y 100)
    let corner = PixelReader.color(out, at: CGPoint(x: 1, y: 1))!
    #expect(below.r < 235 && corner.r > 250)
    #expect(PixelReader.color(out, at: CGPoint(x: 90, y: 70)) == RGBA8(r: 255, g: 0, b: 0, a: 255))
}

@Test func innerRadiusRoundsTheScreenshot() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 60))
    d.apply(.backdrop(old: nil, new: backdrop(padding: 10, inner: 12)))
    let out = Exporter.render(base: TestImages.solid(width: 100, height: 60, rgba: (255, 0, 0, 255)), document: d, scale: 1)!
    #expect(PixelReader.color(out, at: CGPoint(x: 10, y: 10)) == RGBA8(r: 0, g: 0, b: 255, a: 255))     // cut corner shows the fill
    #expect(PixelReader.color(out, at: CGPoint(x: 109, y: 69)) == RGBA8(r: 0, g: 0, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 22, y: 22)) == RGBA8(r: 255, g: 0, b: 0, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 60, y: 10)) == RGBA8(r: 255, g: 0, b: 0, a: 255))     // straight edge untouched
}
