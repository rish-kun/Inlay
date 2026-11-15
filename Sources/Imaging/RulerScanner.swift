import CoreGraphics
import Foundation

public enum RulerAxis: Sendable { case horizontal, vertical }

/// Shottr's ruler: from the probe pixel, run outward along an axis until the colour changes,
/// reading just one row or column of pixels.
public enum RulerScanner {
    /// The inclusive pixel range around `p` along `axis` whose colours stay within
    /// `threshold` (largest channel difference) of `p`'s, or nil off the image.
    public static func measure(_ image: CGImage, at p: CGPoint, axis: RulerAxis, threshold: Int = 28, maxSpan: Int = 4096) -> ClosedRange<Int>? {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        let along = axis == .horizontal ? x : y, limit = axis == .horizontal ? image.width : image.height
        let lo = max(0, along - maxSpan), hi = min(limit - 1, along + maxSpan)
        let strip = axis == .horizontal ? CGRect(x: lo, y: y, width: hi - lo + 1, height: 1) : CGRect(x: x, y: lo, width: 1, height: hi - lo + 1)
        let px = PixelReader.sample(image, pixelRect: strip)
        guard px.count == hi - lo + 1 else { return nil }
        let seed = px[along - lo]
        func same(_ c: RGBA8) -> Bool {
            max(abs(Int(c.r) - Int(seed.r)), abs(Int(c.g) - Int(seed.g)), abs(Int(c.b) - Int(seed.b))) <= threshold
        }
        var a = along, b = along
        while a > lo, same(px[a - 1 - lo]) { a -= 1 }
        while b < hi, same(px[b + 1 - lo]) { b += 1 }
        return a...b
    }

    /// "101 px", or in points at `scale` pixels per point ("50.5 pt").
    public static func label(pixels: Int, scale: CGFloat, points: Bool) -> String {
        guard points else { return "\(pixels) px" }
        let v = Double(pixels) / Double(max(scale, 0.0001))
        return (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " pt"
    }
}
