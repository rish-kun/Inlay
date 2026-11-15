import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func solidFillsTransparentPixels() {
    // A "window" with a transparent 10 px margin around an opaque white body.
    let ctx = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 10, y: 10, width: 40, height: 20))
    let window = ctx.makeImage()!
    let out = WindowComposer.compose(window: window, fill: .solid(RGBA8(r: 0, g: 200, b: 0, a: 255)))!
    #expect(out.width == 60 && out.height == 40)
    #expect(PixelReader.color(out, at: .zero) == RGBA8(r: 0, g: 200, b: 0, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 30, y: 20)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    let onImage = WindowComposer.compose(window: window, fill: .image(TestImages.solid(width: 8, height: 8, rgba: (9, 9, 200, 255))))!
    #expect(PixelReader.color(onImage, at: CGPoint(x: 1, y: 1)) == RGBA8(r: 9, g: 9, b: 200, a: 255))
}
