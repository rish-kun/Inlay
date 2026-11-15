import Foundation
import CoreGraphics

/// Synthetic sRGB images for unit tests.
public enum TestImages {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func make(width: Int, height: Int, _ fill: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        fill(ctx)
        return ctx.makeImage()!
    }

    private static func color(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> CGColor {
        CGColor(colorSpace: sRGB, components: [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, CGFloat(a) / 255])!
    }

    public static func solid(width: Int, height: Int, rgba: (UInt8, UInt8, UInt8, UInt8)) -> CGImage {
        make(width: width, height: height) { ctx in
            ctx.setFillColor(color(rgba.0, rgba.1, rgba.2, rgba.3))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Row 0 (top) is red; every other row is white.
    public static func topRowRed(width: Int, height: Int) -> CGImage {
        make(width: width, height: height) { ctx in
            ctx.setFillColor(color(255, 255, 255, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(color(255, 0, 0, 255))
            // CGContext origin is bottom-left, so the top row is y = height - 1.
            ctx.fill(CGRect(x: 0, y: height - 1, width: width, height: 1))
        }
    }

    /// The top half (rows 0..<height/2) is `top`, the rest `bottom`.
    public static func halves(width: Int, height: Int, top: (UInt8, UInt8, UInt8), bottom: (UInt8, UInt8, UInt8)) -> CGImage {
        make(width: width, height: height) { ctx in
            ctx.setFillColor(color(bottom.0, bottom.1, bottom.2, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(color(top.0, top.1, top.2, 255))
            // CGContext is y-up: the top half is the upper y range.
            ctx.fill(CGRect(x: 0, y: height - height / 2, width: width, height: height / 2))
        }
    }

    /// A light grey (#F0F0F0) page with two dark (#30343C) panels, top-left origin:
    /// `panelA` and `panelB`. High-contrast edges for snapping and ruler tests.
    public static let panelA = CGRect(x: 40, y: 30, width: 120, height: 80)
    public static let panelB = CGRect(x: 200, y: 60, width: 60, height: 140)
    public static func panels(width: Int = 300, height: Int = 240) -> CGImage {
        make(width: width, height: height) { ctx in
            ctx.setFillColor(color(0xF0, 0xF0, 0xF0, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(color(0x30, 0x34, 0x3C, 255))
            for r in [panelA, panelB] {
                // y-up context: flip the top-left rect.
                ctx.fill(CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height))
            }
        }
    }

    /// Flat "UI-like" content: blocks of at most 16 distinct colours.
    public static func flatUI(width: Int, height: Int) -> CGImage {
        make(width: width, height: height) { ctx in
            let block = max(1, min(width, height) / 4)
            var i = 0
            for y in stride(from: 0, to: height, by: block) {
                for x in stride(from: 0, to: width, by: block) {
                    let v = UInt8((i % 16) * 16)
                    ctx.setFillColor(color(v, 255 &- v, v / 2, 255))
                    ctx.fill(CGRect(x: x, y: y, width: block, height: block))
                    i += 1
                }
            }
        }
    }

    /// Photographic-like content: seeded pseudo-random RGB per pixel.
    public static func noise(width: Int, height: Int, seed: UInt64 = 42) -> CGImage {
        var state = seed
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[i * 4] = UInt8(truncatingIfNeeded: state >> 24)
            bytes[i * 4 + 1] = UInt8(truncatingIfNeeded: state >> 32)
            bytes[i * 4 + 2] = UInt8(truncatingIfNeeded: state >> 40)
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}
