import CoreGraphics
import Testing
@testable import Imaging

private func grayImage() -> CGImage {
    let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 0.3, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    return ctx.makeImage()!
}

@Test func grayscaleRegionCopyAndDownscaleWork() throws {
    #expect(ImageCopy.region(grayImage(), pixelRect: CGRect(x: 0, y: 0, width: 10, height: 10))?.width == 10)
    let data = try ImageEncoder.encode(grayImage(), as: .png, downscaleTo1x: true, scale: 2)
    #expect(!data.isEmpty)
}
