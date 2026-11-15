import CoreGraphics
import CoreText
import Foundation

/// Draws one annotation. The only drawing code path: export uses it, and on screen
/// the text layer uses it (shapes are CAShapeLayers fed the same AnnotationGeometry paths).
public enum AnnotationRenderer {
    /// `ctx` must already be in image-pixel space with a top-left origin (y down).
    public static func draw(_ a: Annotation, in ctx: CGContext, scale: CGFloat = 1) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if case .text(let origin, let string) = a.shape {
            let fs = a.style.fontSize * scale
            switch a.style.text {
            case .plain:
                drawText(string, at: origin, fontSize: fs, color: a.style.color.cgColor, in: ctx)
            case .background:
                let box = AnnotationGeometry.bounds(a, scale: scale)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: fs * 0.25, cornerHeight: fs * 0.25, transform: nil))
                ctx.setFillColor(a.style.color.cgColor)
                ctx.fillPath()
                let ink = a.style.color.prefersDarkText ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
                drawText(string, at: origin, fontSize: fs, color: ink, in: ctx)
            case .outline:
                // A white outline under the coloured glyphs keeps text readable on any background.
                drawText(string, at: origin, fontSize: fs, color: CGColor(gray: 1, alpha: 1), in: ctx, strokeWidth: fs * 0.18)
                drawText(string, at: origin, fontSize: fs, color: a.style.color.cgColor, in: ctx)
            }
            return
        }
        if let fill = AnnotationGeometry.fillPath(a, scale: scale) {
            ctx.addPath(fill)
            ctx.setFillColor(fillColor(a).cgColor)
            ctx.fillPath()
        }
        if let stroke = AnnotationGeometry.strokePath(a, scale: scale) {
            let w = a.style.strokeWidth * scale
            ctx.addPath(stroke)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if a.style.line == .dashed { ctx.setLineDash(phase: 0, lengths: [w * 3, w * 2]) }
            ctx.setStrokeColor(a.style.color.cgColor)
            ctx.strokePath()
        }
    }

    /// Arrow heads are solid; rect/oval fills follow the fill mode.
    public static func fillColor(_ a: Annotation) -> RGBAColor {
        if case .arrow = a.shape { return a.style.color }
        return a.style.fill == .translucent ? a.style.color.with(alpha: 0.5) : a.style.color
    }

    /// With `strokeWidth`, glyph outlines are stroked (round joins) instead of filled.
    private static func drawText(_ string: String, at origin: CGPoint, fontSize: CGFloat, color: CGColor, in ctx: CGContext,
                                 strokeWidth: CGFloat? = nil) {
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)!
        let ascent = CTFontGetAscent(font)
        let lineHeight = (ascent + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        for (i, line) in string.components(separatedBy: "\n").enumerated() {
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attrs))
            ctx.saveGState()
            // The context is y-down; Core Text draws y-up, so flip around each baseline.
            ctx.translateBy(x: origin.x, y: origin.y + ascent + CGFloat(i) * lineHeight)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            if let strokeWidth {
                // Stroke the glyph outlines ourselves for round joins (Core Text's stroke mode mitres).
                ctx.addPath(glyphOutlines(ctLine, font: font))
                ctx.setLineWidth(strokeWidth)
                ctx.setLineJoin(.round)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(color)
                ctx.strokePath()
            } else {
                CTLineDraw(ctLine, ctx)
            }
            ctx.restoreGState()
        }
    }

    /// The line's glyph outlines in its own y-up space, baseline at y = 0.
    private static func glyphOutlines(_ line: CTLine, font: CTFont) -> CGPath {
        let path = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n), positions = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &positions)
            for i in 0..<n {
                guard let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
                path.addPath(g, transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
            }
        }
        return path
    }
}
