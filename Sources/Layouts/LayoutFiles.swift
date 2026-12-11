import CoreGraphics
import Foundation
import ImageIO

/// Image files as layout inputs.
public enum LayoutFiles {
    /// The file's first image at its pixels per point, or nil when it isn't an image.
    public static func load(_ url: URL) -> LayoutImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return LayoutImage(image: image, scale: scale(src))
    }

    /// Pixels per point from the file's resolution: a 144 dpi PNG (as a Retina capture is saved) is 2; else 1.
    public static func scale(of url: URL) -> CGFloat {
        CGImageSourceCreateWithURL(url as CFURL, nil).map(scale) ?? 1
    }

    static func scale(_ src: CGImageSource) -> CGFloat {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, dpi > 0 else { return 1 }
        return CGFloat(min(max((dpi / 72).rounded(), 1), 4))
    }

    /// `image` scaled to fit `maxSide` pixels (never enlarged), with its pixels per point scaled to
    /// match, so it lays out at the same size: a light stand-in for previews.
    public static func proxy(_ item: LayoutImage, maxSide: CGFloat) -> LayoutImage {
        let w = CGFloat(item.image.width), h = CGFloat(item.image.height)
        let k = min(1, maxSide / max(w, h))
        guard k < 1 else { return item }
        let pw = max(Int((w * k).rounded()), 1), ph = max(Int((h * k).rounded()), 1)
        let space = item.image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return item }
        ctx.interpolationQuality = .high
        ctx.draw(item.image, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        guard let small = ctx.makeImage() else { return item }
        return LayoutImage(image: small, scale: item.scale * CGFloat(pw) / w)
    }
}
