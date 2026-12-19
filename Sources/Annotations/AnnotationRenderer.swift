import CoreGraphics
import CoreText
import Foundation

/// Draws one annotation. The only drawing code path: export uses it, and on screen
/// the text layer uses it (shapes are CAShapeLayers fed the same AnnotationGeometry paths).
public enum AnnotationRenderer {
    /// `ctx` must already be in image-pixel space with a top-left origin (y down).
    public static func draw(_ a: Annotation, in ctx: CGContext, scale: CGFloat = 1, context: RenderContext? = nil) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch a.shape {
        case .spotlight:
            return   // drawn once for all spotlights by drawSpotlights
        case .highlight(let r):
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(a.style.color.cgColor)
            ctx.fill(r)
            return
        case .counter(let c, let n):
            let radius = a.style.counterRadius * scale
            ctx.setFillColor(a.style.color.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            let ink = a.style.color.prefersDarkText ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
            drawCentered("\(n)", at: c, fontSize: radius * 1.1, color: ink, in: ctx)
            return
        case .ruler(_, _, let label):
            if let line = AnnotationGeometry.strokePath(a, scale: scale) {
                ctx.addPath(line)
                ctx.setLineWidth(1.5 * scale)
                ctx.setLineCap(.butt)
                ctx.setStrokeColor(a.style.color.cgColor)
                ctx.strokePath()
            }
            let pill = AnnotationGeometry.rulerLabelRect(a, scale: scale)
            ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
            ctx.setFillColor(a.style.color.cgColor)
            ctx.fillPath()
            let ink = a.style.color.prefersDarkText ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
            drawText(label, at: CGPoint(x: pill.minX + 5 * scale, y: pill.minY + 2 * scale),
                     fontSize: AnnotationGeometry.rulerFontSize * scale, color: ink, in: ctx)
            return
        case .conceal:
            guard let context, let patch = Conceal.render(a, below: [], context: context, scale: scale) else { return }
            drawUpright(patch.image, in: patch.rect, ctx: ctx)
            return
        case .image(let asset, let r):
            guard let img = context?.assets[asset] else { return }
            ctx.interpolationQuality = .high
            drawUpright(img, in: r, ctx: ctx)
            return
        case .magnifier(let c, let radius, let zoom, let callout?):
            drawCallout(a, center: c, radius: radius, zoom: zoom, callout: callout, in: ctx, scale: scale, base: context?.base)
            return
        case .magnifier(let c, let radius, let zoom, nil):
            let lens = CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)
            if let base = context?.base {
                ctx.saveGState()
                ctx.addEllipse(in: lens)
                ctx.clip()
                ctx.interpolationQuality = .none
                // The whole base scaled `zoom`× about the lens centre; the clip keeps the lens.
                let w = CGFloat(base.width) * zoom, h = CGFloat(base.height) * zoom
                drawUpright(base, in: CGRect(x: c.x - c.x * zoom, y: c.y - c.y * zoom, width: w, height: h), ctx: ctx)
                ctx.restoreGState()
            }
            ctx.addEllipse(in: lens)
            ctx.setLineWidth(2 * scale)
            ctx.setStrokeColor(a.style.color.cgColor)
            ctx.strokePath()
            return
        default:
            break
        }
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

    /// The annotation composited over the base image, cropped to its bounds (clamped to the
    /// image): what the canvas shows for effects that depend on the pixels below them.
    /// Returns the image and the image-pixel rect it covers.
    public static func patch(for a: Annotation, context: RenderContext, scale: CGFloat) -> (image: CGImage, rect: CGRect)? {
        let base = context.base
        let r = AnnotationGeometry.bounds(a, scale: scale).integral
            .intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // The base, positioned so `r` fills the context (y-up), then the annotation in y-down pixels.
        ctx.draw(base, in: CGRect(x: -r.minX, y: r.maxY - CGFloat(base.height), width: CGFloat(base.width), height: CGFloat(base.height)))
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        draw(a, in: ctx, scale: scale, context: context)
        return ctx.makeImage().map { ($0, r) }
    }

    /// Draws a stack of annotations in order (spotlights excluded). Each conceal is computed
    /// from the base plus everything drawn below it, exactly as the canvas shows it. An
    /// annotation with a rect in `clips` (a crop cut it) is drawn only inside it.
    public static func drawAll(_ annotations: [Annotation], in ctx: CGContext, scale: CGFloat, context: RenderContext,
                               cache: ConcealCache? = nil, clips: [UUID: CGRect] = [:],
                               entering: UUID? = nil, progress: CGFloat = 1) {
        let cache = cache ?? ConcealCache(clips: clips)
        for (i, a) in annotations.enumerated() where !a.shape.isSpotlight {
            let clip = clips[a.id]
            let isEntering = progress < 1 && a.id == entering && !a.shape.isConceal
            if isEntering || clip != nil { ctx.saveGState() }
            if let clip { ctx.clip(to: clip) }
            var item = a
            var group = false
            if isEntering {
                switch a.shape {
                case .arrow, .line, .freehand:
                    item.shape = a.shape.drawn(to: progress)
                case .highlight, .image:
                    ctx.setAlpha(progress) // the highlight multiplies directly into the picture
                default:
                    let initial: CGFloat = switch a.shape {
                    case .counter: 0.55
                    case .rect, .oval: 0.92
                    default: 1
                    }
                    if initial < 1 {
                        let box = AnnotationGeometry.bounds(a, scale: scale)
                        let k = initial + (1 - initial) * progress
                        ctx.translateBy(x: box.midX * (1 - k), y: box.midY * (1 - k))
                        ctx.scaleBy(x: k, y: k)
                    }
                    // Fade the label and its pill (or the fill and stroke) as a single picture.
                    ctx.setAlpha(progress)
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    group = true
                }
            }
            defer {
                if group { ctx.endTransparencyLayer() }
                if isEntering || clip != nil { ctx.restoreGState() }
            }
            if case .conceal(let rect, let mode, _) = a.shape {
                ctx.saveGState()
                defer { ctx.restoreGState() }
                // A transparent patch (e.g. an erase on a transparent paste) must replace the
                // original pixels. If allocation fails, cover the box with an opaque fallback.
                let below = Array(annotations[..<i])
                if let patch = Conceal.render(a, below: below, context: context, scale: scale, cache: cache) {
                    if !mode.isTextOnly { ctx.setBlendMode(.copy) }
                    drawUpright(patch.image, in: patch.rect, ctx: ctx)
                } else {
                    let area = rect.integral.intersection(Conceal.sourceBounds(for: rect, base: context.base, below: below))
                    if !area.isEmpty {
                        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                        ctx.fill(area)
                    }
                }
            } else {
                draw(item, in: ctx, scale: scale, context: context)
            }
        }
    }

    /// Draws `image` the right way up into `rect` of a y-down context.
    static func drawUpright(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// What the canvas shows for an annotation that depends on the pixels under it (blur,
    /// highlight, magnifier): the base plus every annotation `below` it, with this one drawn
    /// on top, cropped to its bounds — exactly what export produces there.
    public static func patch(for a: Annotation, below: [Annotation], context: RenderContext, scale: CGFloat,
                             cache: ConcealCache) -> (image: CGImage, rect: CGRect)? {
        if a.shape.isConceal { return Conceal.render(a, below: below, context: context, scale: scale, cache: cache) }
        let base = context.base
        let r = AnnotationGeometry.bounds(a, scale: scale).integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let under = below.filter { !$0.shape.isSpotlight && AnnotationGeometry.bounds($0, scale: scale).intersects(r) }
        guard let buffer = PixelBuffer(rendering: r, below: under, context: context, scale: scale, space: space, cache: cache) else { return nil }
        let ctx = buffer.ctx
        ctx.saveGState()
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        draw(a, in: ctx, scale: scale, context: context)
        ctx.restoreGState()
        return ctx.makeImage().map { ($0, r) }
    }

    /// One dim over `imageRect` with a hole per spotlight (even-odd), `darkness` tenths of black.
    public static func drawSpotlights(_ annotations: [Annotation], darkness: Int, imageRect: CGRect, in ctx: CGContext) {
        let holes = annotations.compactMap { a -> CGPath? in
            guard case .spotlight(let r, let oval) = a.shape else { return nil }
            return oval ? CGPath(ellipseIn: r, transform: nil) : CGPath(rect: r, transform: nil)
        }
        guard !holes.isEmpty else { return }
        let path = CGMutablePath()
        path.addRect(imageRect)
        holes.forEach { path.addPath($0) }
        ctx.saveGState()
        ctx.clip(to: imageRect)   // a hole reaching past it would otherwise fill there
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: CGFloat(min(max(darkness, 1), 9)) / 10))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// Bold digits centred on `center` (y-down context).
    private static func drawCentered(_ string: String, at center: CGPoint, fontSize: CGFloat, color: CGColor, in ctx: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)!
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
        let ink = CTLineGetImageBounds(line, nil)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        // Centre the glyphs' visible box (digits have no descenders) on the point.
        ctx.translateBy(x: center.x - width / 2, y: center.y + ink.midY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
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
