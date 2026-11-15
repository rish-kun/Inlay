import CoreGraphics

/// A text colour and the background it sits on.
public struct ColorPair: Equatable, Sendable {
    public var background: RGBA8
    public var foreground: RGBA8
    public init(background: RGBA8, foreground: RGBA8) {
        self.background = background
        self.foreground = foreground
    }
}

/// The editor's colour picks (Shottr's Shift-Tab and C) and the selection's contrast pair.
/// All read only the pixels involved, downsampled to at most 64×64.
public enum ColorTools {
    /// The darkest pixel in the 2·radius square around `p`: text colour under the cursor.
    public static func darkest(_ image: CGImage, around p: CGPoint, radius: Int = 10, convertToSRGB: Bool = true) -> RGBA8? {
        let rect = CGRect(x: p.x.rounded(.down) - CGFloat(radius), y: p.y.rounded(.down) - CGFloat(radius), width: CGFloat(2 * radius), height: CGFloat(2 * radius))
        return PixelReader.sample(image, pixelRect: rect, convertToSRGB: convertToSRGB).min { Contrast.luminance($0) < Contrast.luminance($1) }
    }

    /// The mean colour of `rect`.
    public static func average(_ image: CGImage, in rect: CGRect, convertToSRGB: Bool = true) -> RGBA8? {
        let px = PixelReader.sample(image, pixelRect: rect, fitting: 64, smooth: true, convertToSRGB: convertToSRGB)
        guard !px.isEmpty else { return nil }
        var s = (0, 0, 0, 0)
        for p in px { s.0 += Int(p.r); s.1 += Int(p.g); s.2 += Int(p.b); s.3 += Int(p.a) }
        let n = px.count
        return RGBA8(r: UInt8((s.0 + n / 2) / n), g: UInt8((s.1 + n / 2) / n), b: UInt8((s.2 + n / 2) / n), a: UInt8((s.3 + n / 2) / n))
    }

    /// The selection's background (its most common colour) and foreground (the common colour
    /// furthest from it in luminance), each the mean of the real pixels in its 4-bit bucket.
    /// Colours covering under 2% are ignored; nil when fewer than two remain.
    public static func dominantPair(_ image: CGImage, in rect: CGRect, convertToSRGB: Bool = true) -> ColorPair? {
        let px = PixelReader.sample(image, pixelRect: rect, fitting: 64, smooth: false, convertToSRGB: convertToSRGB)
        guard !px.isEmpty else { return nil }
        var buckets: [Int: (sum: (Int, Int, Int), count: Int)] = [:]
        for p in px {
            let key = Int(p.r >> 4) << 8 | Int(p.g >> 4) << 4 | Int(p.b >> 4)
            var b = buckets[key] ?? ((0, 0, 0), 0)
            b.sum.0 += Int(p.r); b.sum.1 += Int(p.g); b.sum.2 += Int(p.b); b.count += 1
            buckets[key] = b
        }
        let common = buckets.values.filter { $0.count * 50 >= px.count }.sorted { $0.count > $1.count }
            .map { b in RGBA8(r: UInt8(b.sum.0 / b.count), g: UInt8(b.sum.1 / b.count), b: UInt8(b.sum.2 / b.count), a: 255) }
        guard common.count >= 2, let bg = common.first else { return nil }
        let lb = Contrast.luminance(bg)
        let fg = common.dropFirst().max { abs(Contrast.luminance($0) - lb) < abs(Contrast.luminance($1) - lb) }!
        return ColorPair(background: bg, foreground: fg)
    }
}
