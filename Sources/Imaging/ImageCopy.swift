import CoreGraphics

/// The image's colour space if it's RGB, otherwise sRGB: our 8-bit BGRA bitmap
/// contexts can't be created with grayscale, indexed or CMYK spaces.
public func rgbColorSpace(for image: CGImage) -> CGColorSpace {
    if let s = image.colorSpace, s.model == .rgb { return s }
    return CGColorSpace(name: CGColorSpace.sRGB)!
}

public enum ImageCopy {
    /// Copies a top-left pixel region into its own bitmap. Unlike `cropping(to:)`,
    /// the result doesn't keep the (possibly full-screen) source buffer alive.
    public static func region(_ image: CGImage, pixelRect: CGRect) -> CGImage? {
        let rect = pixelRect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, let cropped = image.cropping(to: rect) else { return nil }
        let space = rgbColorSpace(for: image)
        guard let ctx = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setBlendMode(.copy)
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        return ctx.makeImage()
    }

    /// A copy of `image` shrunk to fit within `maxPixels` (aspect kept), for previews that
    /// shouldn't hold the full-resolution bitmap. Returns `image` itself when it already fits.
    public static func downscaled(_ image: CGImage, toFit maxPixels: CGSize) -> CGImage {
        let s = min(1, maxPixels.width / CGFloat(image.width), maxPixels.height / CGFloat(image.height))
        guard s < 1 else { return image }
        let w = max(1, Int((CGFloat(image.width) * s).rounded())), h = max(1, Int((CGFloat(image.height) * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgbColorSpace(for: image),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}
