import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

private func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    return ctx.makeImage()!
}

private func srgb(_ v: Int) -> CGColor { CGColor(srgbRed: CGFloat(v) / 255, green: CGFloat(v) / 255, blue: CGFloat(v) / 255, alpha: 1) }

@Test func darkestFindsTextPixel() {
    let img = canvas(100, 100) { ctx in
        ctx.setFillColor(srgb(255)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(srgb(20)); ctx.fill(CGRect(x: 55, y: 47, width: 1, height: 1))
    }
    #expect(ColorTools.darkest(img, around: CGPoint(x: 50, y: 50)) == RGBA8(r: 20, g: 20, b: 20, a: 255))
    // Outside the 20×20 window it isn't seen.
    #expect(ColorTools.darkest(img, around: CGPoint(x: 20, y: 20)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}

@Test func averageOfHalfBlackHalfWhite() {
    let img = TestImages.halves(width: 100, height: 100, top: (0, 0, 0), bottom: (255, 255, 255))
    let avg = ColorTools.average(img, in: CGRect(x: 0, y: 0, width: 100, height: 100))!
    #expect(abs(Int(avg.r) - 128) <= 2)
    #expect(ColorTools.average(img, in: CGRect(x: 0, y: 0, width: 100, height: 40)) == RGBA8(r: 0, g: 0, b: 0, a: 255))
}

@Test func dominantPairOfTextOnPanel() {
    let img = canvas(200, 100) { ctx in
        ctx.setFillColor(srgb(0xF5)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        ctx.setFillColor(srgb(0x33))
        for i in 0..<10 { ctx.fill(CGRect(x: 10 + i * 18, y: 30, width: 4, height: 50)) }   // ~10% "text"
    }
    let pair = ColorTools.dominantPair(img, in: CGRect(x: 0, y: 0, width: 200, height: 100))!
    #expect(pair.background == RGBA8(r: 0xF5, g: 0xF5, b: 0xF5, a: 255))
    #expect(pair.foreground == RGBA8(r: 0x33, g: 0x33, b: 0x33, a: 255))
    #expect(ColorTools.dominantPair(TestImages.solid(width: 50, height: 50, rgba: (9, 9, 9, 255)), in: CGRect(x: 0, y: 0, width: 50, height: 50)) == nil)
}

@Test func sampleFittingDownsamples() {
    let px = PixelReader.sample(TestImages.noise(width: 400, height: 200), pixelRect: CGRect(x: 0, y: 0, width: 400, height: 200), fitting: 64)
    #expect(px.count == 64 * 32)
}
