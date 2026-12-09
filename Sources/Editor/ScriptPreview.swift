import AppKit
import CoreText

/// `inlay doc preview`: the exported image downscaled for an agent to look at, optionally with
/// each annotation's id (`a<N>`) tagged on its bounds and a grid labelled in document pixels, so
/// coordinates can be read straight off it. Drawn with Core Graphics; never copied or saved
/// anywhere but where the agent asked.
public enum ScriptPreview {
    public struct Result {
        public var image: CGImage
        /// Preview pixels per document pixel.
        public var scale: CGFloat
        /// The document pixel at the preview's top-left corner.
        public var origin: CGPoint
    }

    /// `export` downscaled so its longest side is at most `maxSide`. `toExport` maps document
    /// pixels (top-left origin) to the export's pixels; `labels` are annotation ids with their
    /// bounds in document pixels; `grid`: a line every that many document pixels.
    public static func render(_ export: CGImage, maxSide: Int, toExport: CGAffineTransform, labels: [(id: String, bounds: CGRect)] = [],
                              grid: CGFloat? = nil) -> Result? {
        let ew = CGFloat(export.width), eh = CGFloat(export.height)
        guard ew > 0, eh > 0 else { return nil }
        let s = min(1, CGFloat(max(maxSide, 1)) / max(ew, eh))
        let w = max(1, Int((ew * s).rounded())), h = max(1, Int((eh * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(export, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Document pixels → preview pixels (top-left origin).
        let toPreview = toExport.concatenating(CGAffineTransform(scaleX: CGFloat(w) / ew, y: CGFloat(h) / eh))
        let size = CGSize(width: w, height: h)
        if let grid, grid > 0 { drawGrid(every: grid, toPreview: toPreview, size: size, in: ctx) }
        for label in labels { drawLabel(label.id, bounds: label.bounds.applying(toPreview), size: size, in: ctx) }
        guard let image = ctx.makeImage() else { return nil }
        let origin = CGPoint.zero.applying(toPreview.inverted())
        return Result(image: image, scale: abs(toPreview.a), origin: origin)
    }

    // MARK: Drawing (rects in preview pixels, top-left origin; the context's y points up)

    private static func flip(_ r: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
    }

    private static var labelFont: CTFont { CTFontCreateWithName("Menlo-Bold" as CFString, 11, nil) }
    private static var gridFont: CTFont { CTFontCreateWithName("Menlo" as CFString, 10, nil) }

    private static func line(_ text: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    /// Text in a filled pill whose top-left is `at` (kept inside the image).
    private static func pill(_ text: String, at: CGPoint, font: CTFont, fill: CGColor, size: CGSize, in ctx: CGContext) {
        let l = line(text, font: font, color: CGColor(gray: 1, alpha: 1))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let tw = CGFloat(CTLineGetTypographicBounds(l, &ascent, &descent, nil))
        let pad: CGFloat = 3
        let box = CGSize(width: tw + 2 * pad, height: ascent + descent + 2)
        let x = min(max(at.x, 0), max(size.width - box.width, 0)), y = min(max(at.y, 0), max(size.height - box.height, 0))
        let r = flip(CGRect(x: x, y: y, width: box.width, height: box.height), size)
        ctx.setFillColor(fill)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()
        ctx.textPosition = CGPoint(x: r.minX + pad, y: r.minY + descent + 1)
        CTLineDraw(l, ctx)
    }

    private static let labelColor = CGColor(srgbRed: 0.85, green: 0.05, blue: 0.6, alpha: 1)

    private static func drawLabel(_ id: String, bounds: CGRect, size: CGSize, in ctx: CGContext) {
        guard !bounds.isNull, !bounds.isInfinite else { return }
        ctx.saveGState()
        ctx.setStrokeColor(labelColor.copy(alpha: 0.9)!)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(flip(bounds, size).insetBy(dx: -0.5, dy: -0.5))
        ctx.restoreGState()
        // Above the bounds' top-left corner, or inside it where there's no room above.
        let above = bounds.minY - 16
        pill(id, at: CGPoint(x: bounds.minX, y: above >= 0 ? above : bounds.minY + 1), font: labelFont, fill: labelColor, size: size, in: ctx)
    }

    private static func drawGrid(every n: CGFloat, toPreview: CGAffineTransform, size: CGSize, in ctx: CGContext) {
        let docRect = CGRect(origin: .zero, size: size).applying(toPreview.inverted())
        let k = abs(toPreview.a)
        // No more than ~200 lines a side, however fine the grid asked for.
        var step = n
        while docRect.width / step > 200 || docRect.height / step > 200 { step *= 2 }
        guard k * step >= 4 else { return }
        let lineColor = CGColor(srgbRed: 0, green: 0.75, blue: 1, alpha: 0.55)
        let tagColor = CGColor(srgbRed: 0, green: 0.35, blue: 0.55, alpha: 0.85)
        ctx.saveGState()
        ctx.setStrokeColor(lineColor)
        ctx.setLineWidth(1)
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        var x = (docRect.minX / step).rounded(.up) * step
        while x <= docRect.maxX { xs.append(x); x += step }
        var y = (docRect.minY / step).rounded(.up) * step
        while y <= docRect.maxY { ys.append(y); y += step }
        for x in xs {
            let px = (CGPoint(x: x, y: 0).applying(toPreview).x).rounded() + 0.5
            ctx.move(to: CGPoint(x: px, y: 0)); ctx.addLine(to: CGPoint(x: px, y: size.height))
        }
        for y in ys {
            let py = size.height - (CGPoint(x: 0, y: y).applying(toPreview).y).rounded() - 0.5
            ctx.move(to: CGPoint(x: 0, y: py)); ctx.addLine(to: CGPoint(x: size.width, y: py))
        }
        ctx.strokePath()
        ctx.restoreGState()
        // Labels along the top and left edges, skipping ones that would overlap.
        var lastX = -CGFloat.infinity
        for x in xs {
            let px = CGPoint(x: x, y: 0).applying(toPreview).x
            guard px - lastX >= 44 else { continue }
            lastX = px
            pill(fmt(x), at: CGPoint(x: px + 2, y: 1), font: gridFont, fill: tagColor, size: size, in: ctx)
        }
        var lastY = -CGFloat.infinity
        for y in ys {
            let py = CGPoint(x: 0, y: y).applying(toPreview).y
            guard py - lastY >= 18, py > 14 else { continue }
            lastY = py
            pill(fmt(y), at: CGPoint(x: 1, y: py + 2), font: gridFont, fill: tagColor, size: size, in: ctx)
        }
    }

    private static func fmt(_ v: CGFloat) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}
