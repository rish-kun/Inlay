import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func regionCopyHasExactSizeAndPixels() {
    let img = TestImages.topRowRed(width: 40, height: 30)
    let out = ImageCopy.region(img, pixelRect: CGRect(x: 5, y: 0, width: 10, height: 3))
    #expect(out?.width == 10 && out?.height == 3)
    #expect(PixelReader.color(out!, at: .zero) == RGBA8(r: 255, g: 0, b: 0, a: 255))
    #expect(PixelReader.color(out!, at: CGPoint(x: 0, y: 2))?.g == 255)
}

@Test func regionCopyClampsAndRejectsEmpty() {
    let img = TestImages.solid(width: 10, height: 10, rgba: (1, 2, 3, 255))
    #expect(ImageCopy.region(img, pixelRect: CGRect(x: 8, y: 8, width: 10, height: 10))?.width == 2)
    #expect(ImageCopy.region(img, pixelRect: CGRect(x: 20, y: 20, width: 5, height: 5)) == nil)
}

@Test func downscaledFitsTheBoxAndKeepsSmallImages() {
    let img = TestImages.solid(width: 3600, height: 2200, rgba: (10, 20, 30, 255))
    let out = ImageCopy.downscaled(img, toFit: CGSize(width: 372, height: 372))
    #expect(out.width == 372 && out.height == 227)
    #expect(PixelReader.color(out, at: CGPoint(x: 100, y: 100)) == RGBA8(r: 10, g: 20, b: 30, a: 255))
    let small = TestImages.solid(width: 100, height: 50, rgba: (1, 2, 3, 255))
    #expect(ImageCopy.downscaled(small, toFit: CGSize(width: 372, height: 372)) === small)
}

@Test func rotatedQuarterTurnsMoveThePixelsAndSwapTheSize() {
    // A red top row: clockwise it becomes the right column, counter-clockwise the left one.
    let img = TestImages.topRowRed(width: 40, height: 30)
    let cw = ImageCopy.rotated(img, clockwise: true)!
    #expect(cw.width == 30 && cw.height == 40)
    #expect(PixelReader.color(cw, at: CGPoint(x: 29, y: 0))?.r == 255 && PixelReader.color(cw, at: CGPoint(x: 29, y: 39))?.r == 255)
    #expect(PixelReader.color(cw, at: CGPoint(x: 28, y: 20))?.g == 255)
    let ccw = ImageCopy.rotated(img, clockwise: false)!
    #expect(PixelReader.color(ccw, at: CGPoint(x: 0, y: 5))?.r == 255 && PixelReader.color(ccw, at: CGPoint(x: 1, y: 5))?.g == 255)
    // Four turns give back the same pixels (lossless).
    var back = img
    for _ in 0..<4 { back = ImageCopy.rotated(back, clockwise: true)! }
    #expect(PixelReader.sample(back, pixelRect: CGRect(x: 0, y: 0, width: 40, height: 30))
            == PixelReader.sample(img, pixelRect: CGRect(x: 0, y: 0, width: 40, height: 30)))
}
