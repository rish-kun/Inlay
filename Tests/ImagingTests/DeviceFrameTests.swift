import CoreGraphics
import Testing
@testable import Imaging

// Device geometry: the screen each device gives a screenshot, and the device round it.

@Test func aPhoneScreenshotFillsThePhoneScreenExactly() {
    let content = CGSize(width: 1179, height: 2556)
    let (screen, landscape) = DeviceRenderer.screenSize(for: .phone, content: content)
    #expect(screen == content && !landscape)
    let g = DeviceRenderer.geometry(.phone, screen: screen)
    #expect(g.screen.size == content)
    // The body and buttons go round it, the screen centred across.
    #expect(g.screen.minX > 0 && g.screen.minY > 0 && g.screen.maxX < g.size.width && g.screen.maxY < g.size.height)
    #expect(abs(g.screen.midX - g.size.width / 2) < 0.5)
    // A 6.1-inch phone: about 72 mm wide for a 66 mm screen, and its buttons stand a little proud.
    #expect(abs(g.size.width / g.unit - 73) < 1.5)
}

@Test func otherShapesGetBarsAlongOneSide() {
    // A square picture on a laptop: the screen widens to the narrowest laptop shape.
    let (laptop, _) = DeviceRenderer.screenSize(for: .laptop, content: CGSize(width: 1000, height: 1000))
    #expect(laptop == CGSize(width: 1500, height: 1000))
    // A notched laptop's full-screen capture fits as it is; so does a 16:10 one.
    #expect(DeviceRenderer.screenSize(for: .laptop, content: CGSize(width: 3024, height: 1964)).size == CGSize(width: 3024, height: 1964))
    #expect(DeviceRenderer.screenSize(for: .laptop, content: CGSize(width: 2880, height: 1800)).size == CGSize(width: 2880, height: 1800))
    // A wide picture turns a tablet on its side.
    let (tablet, landscape) = DeviceRenderer.screenSize(for: .tablet, content: CGSize(width: 2420, height: 1668))
    #expect(landscape && tablet == CGSize(width: 2420, height: 1668))
    let g = DeviceRenderer.geometry(.tablet, screen: tablet, landscape: true)
    #expect(g.size.width > g.size.height && g.screen.size == tablet)
}

@Test func theLaptopsBaseIsWiderThanItsLidAndTheBrowserBarIsInPoints() {
    let g = DeviceRenderer.geometry(.laptop, screen: CGSize(width: 3024, height: 1964))
    #expect(g.size.width > g.screen.width * 1.1 && g.size.height > g.screen.maxY)
    let b = DeviceRenderer.geometry(.browser, screen: CGSize(width: 1600, height: 1000), pointScale: 2)
    #expect(b.screen == CGRect(x: 0, y: 104, width: 1600, height: 1000) && b.size == CGSize(width: 1600, height: 1104))
}

@Test func drawingADeviceLeavesItsScreenClear() throws {
    let g = DeviceRenderer.geometry(.phone, screen: CGSize(width: 120, height: 260))
    let w = Int(g.size.width.rounded(.up)), h = Int(g.size.height.rounded(.up))
    let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    DeviceRenderer.drawFront(g, finish: .black, in: ctx)
    let img = try #require(ctx.makeImage())
    // The middle of the screen stays clear (but for the faint sheen); the band is opaque.
    #expect((PixelReader.color(img, at: CGPoint(x: g.screen.midX, y: g.screen.maxY - 30))?.a ?? 255) < 40)
    #expect(PixelReader.color(img, at: CGPoint(x: g.screen.minX - 2, y: g.screen.midY))?.a == 255)
}
