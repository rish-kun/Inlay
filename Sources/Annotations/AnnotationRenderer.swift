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
            drawText(string, at: origin, fontSize: a.style.fontSize * scale, color: a.style.color.cgColor, in: ctx)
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

    private static func drawText(_ string: String, at origin: CGPoint, fontSize: CGFloat, color: CGColor, in ctx: CGContext) {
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
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()
        }
    }
}
