import CoreGraphics

/// An 8-bit-per-channel sRGB pixel (not premultiplied once alpha is 255).
public struct RGBA8: Equatable, Hashable, Sendable {
    public var r, g, b, a: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// "#RRGGBB" or "RRGGBB"; nil if malformed.
    public init?(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: UInt8(v >> 16), g: UInt8((v >> 8) & 0xFF), b: UInt8(v & 0xFF), a: 255)
    }
}

/// Reads pixels from a `CGImage` without copying the whole image:
/// only the requested region is drawn into a small sRGB context.
public enum PixelReader {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Row-major pixels from the top-left of `pixelRect` (top-left origin), converted to sRGB.
    /// The rect is clamped to the image; an empty intersection returns `[]`.
    /// With `convertToSRGB` false, values are in the image's own RGB space.
    public static func sample(_ image: CGImage, pixelRect: CGRect, convertToSRGB: Bool = true) -> [RGBA8] {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = pixelRect.integral.intersection(bounds)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1,
              let cropped = image.cropping(to: rect) else { return [] }
        return draw(cropped, width: Int(rect.width), height: Int(rect.height), interpolation: .none,
                    space: convertToSRGB ? sRGB : rgbColorSpace(for: image))
    }

    /// `pixelRect` scaled down (never up) to fit `maxSide`: averaged when `smooth`, else
    /// nearest-neighbour (exact colours).
    public static func sample(_ image: CGImage, pixelRect: CGRect, fitting maxSide: Int, smooth: Bool = true, convertToSRGB: Bool = true) -> [RGBA8] {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = pixelRect.integral.intersection(bounds)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, maxSide > 0,
              let cropped = image.cropping(to: rect) else { return [] }
        let (w, h) = fittedSize(rect, maxSide: maxSide)
        return draw(cropped, width: w, height: h, interpolation: smooth ? .high : .none, space: convertToSRGB ? sRGB : rgbColorSpace(for: image))
    }

    /// The width and height `sample(_:pixelRect:fitting:)` returns for `rect` (already within the image).
    public static func fittedSize(_ rect: CGRect, maxSide: Int) -> (width: Int, height: Int) {
        let k = min(1, CGFloat(maxSide) / max(rect.width, rect.height))
        return (max(1, Int((rect.width * k).rounded())), max(1, Int((rect.height * k).rounded())))
    }

    public static func color(_ image: CGImage, at pixel: CGPoint) -> RGBA8? {
        let p = CGPoint(x: pixel.x.rounded(.down), y: pixel.y.rounded(.down))
        return sample(image, pixelRect: CGRect(origin: p, size: CGSize(width: 1, height: 1))).first
    }

    /// The whole image scaled to `size`×`size` with nearest-neighbour sampling.
    public static func downsample(_ image: CGImage, to size: Int) -> [RGBA8] {
        guard size > 0 else { return [] }
        return draw(image, width: size, height: size, interpolation: .none, space: sRGB)
    }

    private static func draw(_ image: CGImage, width: Int, height: Int, interpolation: CGInterpolationQuality, space: CGColorSpace) -> [RGBA8] {
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = interpolation
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return [] }
        // Bitmap memory is top-row first, matching our top-left convention.
        var out = [RGBA8]()
        out.reserveCapacity(width * height)
        for i in stride(from: 0, to: buffer.count, by: 4) {
            out.append(unpremultiplied(buffer[i], buffer[i + 1], buffer[i + 2], buffer[i + 3]))
        }
        return out
    }

    static func unpremultiplied(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> RGBA8 {
        guard a != 0, a != 255 else { return RGBA8(r: r, g: g, b: b, a: a) }
        func u(_ c: UInt8) -> UInt8 { UInt8(min(255, (Int(c) * 255 + Int(a) / 2) / Int(a))) }
        return RGBA8(r: u(r), g: u(g), b: u(b), a: a)
    }
}
