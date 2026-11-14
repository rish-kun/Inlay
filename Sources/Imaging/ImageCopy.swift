import CoreGraphics

public enum ImageCopy {
    /// Copies a top-left pixel region into its own bitmap. Unlike `cropping(to:)`,
    /// the result doesn't keep the (possibly full-screen) source buffer alive.
    public static func region(_ image: CGImage, pixelRect: CGRect) -> CGImage? {
        let rect = pixelRect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, let cropped = image.cropping(to: rect) else { return nil }
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setBlendMode(.copy)
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        return ctx.makeImage()
    }
}
