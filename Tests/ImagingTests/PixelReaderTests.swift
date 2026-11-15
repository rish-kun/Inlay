import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func readsSinglePixelInSRGB() {
    let img = TestImages.solid(width: 4, height: 4, rgba: (255, 12, 1, 255))
    #expect(PixelReader.color(img, at: CGPoint(x: 2, y: 1)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
}

@Test func sampleClampsToImageBounds() {
    let img = TestImages.solid(width: 4, height: 4, rgba: (0, 0, 0, 255))
    #expect(PixelReader.sample(img, pixelRect: CGRect(x: 2, y: 2, width: 10, height: 10)).count == 4)
    #expect(PixelReader.sample(img, pixelRect: CGRect(x: 9, y: 9, width: 2, height: 2)).isEmpty)
}

@Test func topLeftOrigin() {
    let img = TestImages.topRowRed(width: 2, height: 2)
    let c = PixelReader.color(img, at: .zero)
    #expect(c?.r == 255 && c?.g == 0)
    #expect(PixelReader.color(img, at: CGPoint(x: 0, y: 1))?.g == 255)
}

@Test func downsampleReturnsGrid() {
    #expect(PixelReader.downsample(TestImages.solid(width: 300, height: 200, rgba: (9, 9, 9, 255)), to: 64).count == 64 * 64)
}

@Test func formats() {
    let c = RGBA8(r: 255, g: 12, b: 1, a: 255)
    #expect(ColorFormat.hex.string(c) == "#FF0C01")
    #expect(ColorFormat.hexNoHash.string(c) == "FF0C01")
    #expect(ColorFormat.cssRGBA.string(c) == "rgba(255, 12, 1, 1)")
    #expect(ColorFormat.rgb.string(c) == "255, 12, 1")
}

@Test func hexMatchesPrintf() {
    for v in [0, 1, 9, 10, 15, 16, 127, 160, 254, 255] {
        let c = RGBA8(r: UInt8(v), g: UInt8(255 - v), b: UInt8((v * 7) & 255), a: 255)
        #expect(ColorFormat.hex.string(c) == "#" + String(format: "%02X%02X%02X", c.r, c.g, c.b))
        #expect(ColorFormat.hexNoHash.string(c) == String(format: "%02X%02X%02X", c.r, c.g, c.b))
    }
}
