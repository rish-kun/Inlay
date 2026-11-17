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

    /// A deterministic "web page": a pale background with lines of dark word-like blocks
    /// (12 px tall) separated by 6–20 px gaps, with a few tinted sections.
    public static func page(width: Int, height: Int, seed: UInt64 = 7) -> CGImage {
        var state = seed
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(n, 1)))
        }
        return make(width: width, height: height) { ctx in
            ctx.setFillColor(color(250, 250, 248, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            var y = 0
            while y < height {
                if next(9) == 0 {   // a tinted section band
                    let h = 30 + next(60)
                    ctx.setFillColor(color(UInt8(200 + next(40)), UInt8(210 + next(40)), UInt8(220 + next(30)), 255))
                    ctx.fill(CGRect(x: 0, y: height - y - h, width: width, height: h))
                    y += h
                    continue
                }
                var x = 10 + next(20)
                let g = UInt8(20 + next(80))
                ctx.setFillColor(color(g, g, g, 255))
                while x < width - 20 {
                    let w = 8 + next(50)
                    ctx.fill(CGRect(x: x, y: height - y - 12, width: min(w, width - 20 - x), height: 12))
                    x += w + 6 + next(8)
                }
                y += 12 + 6 + next(15)
            }
        }
    }

    /// Viewport frames over `page` scrolled to each offset, each with a constant header and
    /// footer band (sticky UI) and, optionally, a constant sidebar on the left.
    public static func frames(page: CGImage, viewport: Int, offsets: [Int], stickyHeader: Int = 0, stickyFooter: Int = 0, sidebar: Int = 0) -> [CGImage] {
        let w = page.width
        let body = viewport - stickyHeader - stickyFooter
        return offsets.map { offset in
            make(width: w, height: viewport) { ctx in
                // Page rows [offset, offset + body) land in frame rows [header, header + body) (top-left).
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: stickyFooter, width: w, height: body))
                ctx.draw(page, in: CGRect(x: 0, y: CGFloat(viewport - stickyHeader + offset - page.height), width: CGFloat(w), height: CGFloat(page.height)))
                ctx.restoreGState()
                ctx.setFillColor(color(40, 90, 200, 255))
                ctx.fill(CGRect(x: 0, y: viewport - stickyHeader, width: w, height: stickyHeader))
                ctx.setFillColor(color(255, 255, 255, 255))
                for i in stride(from: 8, to: w - 30, by: 60) { ctx.fill(CGRect(x: i, y: viewport - stickyHeader + 10, width: 30, height: max(0, stickyHeader - 20))) }
                ctx.setFillColor(color(60, 60, 60, 255))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: stickyFooter))
                if sidebar > 0 {
                    ctx.setFillColor(color(235, 225, 210, 255))
                    ctx.fill(CGRect(x: 0, y: stickyFooter, width: sidebar, height: body))
                    ctx.setFillColor(color(90, 70, 50, 255))
                    for i in stride(from: 20, to: body - 20, by: 37) { ctx.fill(CGRect(x: 10, y: stickyFooter + i, width: sidebar - 20, height: 9)) }
                }
            }
        }
    }

    /// An app window: a `dark` sidebar `sidebar` pixels wide down the left, `light` content beside it.
    public static func sidebar(width: Int, height: Int, sidebar: Int, dark: (UInt8, UInt8, UInt8), light: (UInt8, UInt8, UInt8)) -> CGImage {
        make(width: width, height: height) { ctx in
            ctx.setFillColor(color(light.0, light.1, light.2, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(color(dark.0, dark.1, dark.2, 255))
            ctx.fill(CGRect(x: 0, y: 0, width: sidebar, height: height))
        }
    }

    /// Black at the left to white at the right, one grey per column (`width` up to 256 for distinct greys).
    public static func horizontalGradient(width: Int, height: Int) -> CGImage {
        make(width: width, height: height) { ctx in
            for x in 0..<width {
                let v = UInt8(x * 255 / max(1, width - 1))
                ctx.setFillColor(color(v, v, v, 255))
                ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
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

    /// Whether two images have the same size and the same pixels (compared as premultiplied sRGBA).
    public static func pixelsEqual(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        func bytes(_ img: CGImage) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: img.width * img.height * 4)
            out.withUnsafeMutableBytes { buf in
                let ctx = CGContext(data: buf.baseAddress, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                    space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            }
            return out
        }
        return bytes(a) == bytes(b)
    }
}
