import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func probeMatchesPixelReader() {
    let img = TestImages.noise(width: 64, height: 48)
    let probe = PixelProbe()
    for y in stride(from: 0, to: 48, by: 5) {
        for x in stride(from: 0, to: 64, by: 7) {
            let p = CGPoint(x: CGFloat(x) + 0.6, y: CGFloat(y) + 0.3)
            #expect(probe.color(img, at: p) == PixelReader.color(img, at: p))
        }
    }
}

@Test func probeReadsTopLeftOriginAndConvertsToSRGB() {
    let probe = PixelProbe()
    let img = TestImages.topRowRed(width: 2, height: 2)
    #expect(probe.color(img, at: .zero)?.r == 255)
    #expect(probe.color(img, at: CGPoint(x: 0, y: 1))?.g == 255)
    // A Display P3 capture reads the same as the one-off reader (converted to sRGB).
    let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    let ctx = CGContext(data: nil, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(CGColor(colorSpace: p3, components: [0.2, 0.7, 0.4, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: 3, height: 3))
    let capture = ctx.makeImage()!
    #expect(probe.color(capture, at: CGPoint(x: 1, y: 1)) == PixelReader.color(capture, at: CGPoint(x: 1, y: 1)))
}

@Test func probeSwitchesImagesAndBlocks() {
    let probe = PixelProbe()
    let a = TestImages.noise(width: 100, height: 70, seed: 1), b = TestImages.noise(width: 100, height: 70, seed: 2)
    // Far-apart points (new blocks), near the edges (clamped blocks), and alternating images.
    for p in [CGPoint(x: 0, y: 0), CGPoint(x: 99, y: 69), CGPoint(x: 50, y: 35), CGPoint(x: 51, y: 36), CGPoint(x: 99, y: 0), CGPoint(x: 0, y: 69)] {
        #expect(probe.color(a, at: p) == PixelReader.color(a, at: p))
        #expect(probe.color(b, at: p) == PixelReader.color(b, at: p))
    }
    probe.reset()
    #expect(probe.color(a, at: CGPoint(x: 51, y: 36)) == PixelReader.color(a, at: CGPoint(x: 51, y: 36)))
    // Images smaller than a block.
    let tiny = TestImages.topRowRed(width: 2, height: 2)
    #expect(probe.color(tiny, at: CGPoint(x: 1, y: 0))?.r == 255)
    #expect(probe.color(tiny, at: CGPoint(x: 1, y: 1))?.g == 255)
}

@Test func probeOutsideImageIsNil() {
    let probe = PixelProbe()
    let img = TestImages.solid(width: 4, height: 4, rgba: (1, 2, 3, 255))
    #expect(probe.color(img, at: CGPoint(x: 4, y: 0)) == nil)
    #expect(probe.color(img, at: CGPoint(x: -0.5, y: 1)) == nil)
    #expect(probe.color(img, at: CGPoint(x: 3.9, y: 3.9)) == RGBA8(r: 1, g: 2, b: 3, a: 255))
}
