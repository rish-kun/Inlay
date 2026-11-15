import CoreGraphics

/// Puts a window capture (with its transparent shadow margin) on a background: Shottr's
/// Wallpaper and Solid Color window backgrounds. The result has the window image's size.
public enum WindowComposer {
    public enum Fill: Sendable {
        case solid(RGBA8)
        /// Scaled to cover the whole image.
        case image(CGImage)
    }

    public static func compose(window: CGImage, fill: Fill) -> CGImage? {
        let w = window.width, h = window.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgbColorSpace(for: window),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        switch fill {
        case .solid(let c):
            ctx.setFillColor(CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1))
            ctx.fill(rect)
        case .image(let img):
            let k = max(CGFloat(w) / CGFloat(img.width), CGFloat(h) / CGFloat(img.height))
            let iw = CGFloat(img.width) * k, ih = CGFloat(img.height) * k
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: (CGFloat(w) - iw) / 2, y: (CGFloat(h) - ih) / 2, width: iw, height: ih))
        }
        ctx.draw(window, in: rect)
        return ctx.makeImage()
    }
}
