import CoreGraphics
import Testing
import Imaging
@testable import Capture

@Test func windowFramingOptionsChooseTheShadow() {
    // Without padding the shadow is macOS's own; with padding a drawn one; trimmed has neither.
    #expect(WindowFraming.Options(shadow: true, padding: 0).wantsNativeShadow)
    #expect(!WindowFraming.Options(shadow: false, padding: 0).wantsNativeShadow)
    let padded = WindowFraming.Options(shadow: true, padding: 40)
    #expect(padded.framed && !padded.wantsNativeShadow)
    let trimmed = WindowFraming.Options(shadow: true, padding: 40, trimmed: true)
    #expect(!trimmed.framed && !trimmed.wantsNativeShadow)
}

@Test func paddedWindowIsCentredWithItsShadowInsideThePadding() throws {
    // A 100×60 px opaque window at 2× with 20 pt padding: 40 px all round.
    let ctx = try #require(CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
    let window = try #require(ctx.makeImage())
    #expect(WindowFraming.canvasSize(window: CGSize(width: 100, height: 60), padding: 20, scale: 2) == CGSize(width: 180, height: 140))
    #expect(WindowFraming.windowRect(window: CGSize(width: 100, height: 60), padding: 20, scale: 2) == CGRect(x: 40, y: 40, width: 100, height: 60))
    let out = try #require(WindowFraming.compose(window: window, scale: 2, options: .init(shadow: true, padding: 20), fill: nil))
    #expect(out.width == 180 && out.height == 140)
    let px = try #require(RGBA8Bitmap(out))
    #expect(px.alpha(x: 0, y: 0) == 0)                 // the canvas corner stays clear: the shadow fits the padding
    #expect(px.alpha(x: 90, y: 70) == 255)             // the window
    #expect(px.alpha(x: 90, y: 140 - 40 + 6) > 0)      // its shadow, just below it (y down)
    // No shadow: only the window is drawn.
    let flat = try #require(WindowFraming.compose(window: window, scale: 2, options: .init(shadow: false, padding: 20), fill: nil))
    #expect(try #require(RGBA8Bitmap(flat)).alpha(x: 90, y: 140 - 40 + 6) == 0)
}

@Test func onlyFindersDesktopWindowsCountAsDesktopIcons() {
    #expect(CaptureService.isDesktopIconWindow(bundleID: "com.apple.finder", layer: -2147483603))
    #expect(!CaptureService.isDesktopIconWindow(bundleID: "com.apple.finder", layer: 0))     // a Finder window
    #expect(!CaptureService.isDesktopIconWindow(bundleID: "com.apple.dock", layer: -2147483624)) // the wallpaper
}

/// Reads alpha out of an image, top-left origin.
private struct RGBA8Bitmap {
    let bytes: [UInt8], width: Int
    init?(_ image: CGImage) {
        width = image.width
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard ok else { return nil }
        bytes = buf
    }
    func alpha(x: Int, y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
}
