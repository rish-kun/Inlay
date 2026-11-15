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
