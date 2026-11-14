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
