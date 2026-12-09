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
    // Twelve gradients, six colours and the desktop picture; the default is the first gradient.
    #expect(Backdrop.gradientPresets.count == 12 && Backdrop.solidPresets.count == 6 && Backdrop.presets.count == 19)
    #expect(Set(Backdrop.presets.map { "\($0)" }).count == Backdrop.presets.count)
    #expect(Backdrop.default.fill == Backdrop.gradientPresets[0] && !Backdrop.default.autoBalance)
    #expect(Backdrop.Aspect.allCases.prefix(6).map(\.title) == ["Auto", "1:1", "4:3", "16:9", "3:2", "9:16 (Story)"])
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

// Round 15: CleanShot-style backgrounds.

@Test func autoBalancePadsTheSideWithLessMarginSoTheContentIsCentred() {
    // 200×100 content with 40 px of plain margin on the left and none on the right, 10 on top.
    let balance = Backdrop.Balance(top: 10, left: 40, bottom: 0, right: 0)
    var b = backdrop(padding: 20)
    let plain = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: b, scale: 1, balance: balance)
    #expect(plain.canvas == CGSize(width: 240, height: 140))   // off: the measured margins change nothing
    b.autoBalance = true
    let l = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: b, scale: 1, balance: balance)
    // The right and bottom get the difference: the content (x 40…200, y 10…100) sits in the middle.
    #expect(l.canvas == CGSize(width: 280, height: 150) && l.content.origin == CGPoint(x: 20, y: 20))
    let contentMid = CGPoint(x: l.content.minX + (40 + 200) / 2, y: l.content.minY + (10 + 100) / 2)
    #expect(contentMid == CGPoint(x: l.canvas.width / 2, y: l.canvas.height / 2))
    // With an aspect the padded block is centred in the grown canvas.
    b.aspect = .square
    let sq = BackdropRenderer.layout(contentSize: CGSize(width: 200, height: 100), backdrop: b, scale: 1, balance: balance)
    #expect(sq.canvas == CGSize(width: 280, height: 280) && sq.content.origin == CGPoint(x: 20, y: 85))
}

@Test func contentMarginsMeasureThePlainEdges() {
    // A dark 40×20 block on white, 10 px from the left and top of a 100×50 image.
    let w = 100, h = 50
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fill(CGRect(x: 10, y: h - 10 - 20, width: 40, height: 20))   // y-up
    let m = ContentMargins.measure(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: w, height: h))
    #expect(m == ContentMargins(top: 10, left: 10, bottom: 20, right: 50))
    // One colour throughout: nothing to balance.
    #expect(ContentMargins.measure(TestImages.solid(width: 80, height: 60, rgba: (9, 9, 9, 255)), in: CGRect(x: 0, y: 0, width: 80, height: 60)) == .zero)
}

@Test func backdropsKeptBeforeRound15DecodeAndNewFillsRoundTrip() throws {
    // A backdrop as Settings and capture history kept it before Auto-balance and image fills.
    let old = #"{"fill":{"gradient":{"_0":"diagonal","_1":{"r":1,"g":0,"b":0,"a":1},"_2":{"r":0,"g":0,"b":1,"a":1}}},"#
        + #""padding":48,"shadow":0.5,"inset":0,"outerRadius":0,"innerRadius":10,"aspect":"free"}"#
    let b = try JSONDecoder().decode(Backdrop.self, from: Data(old.utf8))
    #expect(b.padding == 48 && b.aspect == .free && !b.autoBalance)
    var image = b
    image.fill = .image(path: "/tmp/backdrop.png")
    image.autoBalance = true
    image.aspect = .sixteenNine
    #expect(try JSONDecoder().decode(Backdrop.self, from: JSONEncoder().encode(image)) == image)
}

@Test func anImageFillExportsThePictureScaledToFill() {
    var d = EditorDocument(imageSize: CGSize(width: 40, height: 20))
    d.apply(.backdrop(old: nil, new: backdrop(.image(path: "/nonexistent.png"), padding: 10)))
    let picture = TestImages.solid(width: 8, height: 8, rgba: (0, 200, 0, 255))
    let out = Exporter.render(base: TestImages.solid(width: 40, height: 20, rgba: (255, 255, 255, 255)), document: d, scale: 1,
                              assets: ImageAssets(), wallpaper: picture)!
    #expect(PixelReader.color(out, at: CGPoint(x: 2, y: 2)) == RGBA8(r: 0, g: 200, b: 0, a: 255))
}
