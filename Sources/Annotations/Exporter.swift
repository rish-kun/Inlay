import CoreGraphics
import Imaging

public enum Exporter {
    /// The canvas (the crop, grown to take in annotations past it) of `base` with every
    /// annotation drawn on top, at native pixel size. Past the crop it's `extended`.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat, extended: ExtendedCanvas = .transparent) -> CGImage? {
        render(base: base, document: document, scale: scale, assets: ImageAssets(), extended: extended)
    }

    /// Everything renders straight into one context of the final size: the backdrop (if
    /// any), then the screenshot with its annotations, then the resize scale. No full-size
    /// intermediates. Past the crop, the canvas shows `extended`: with `.imageBackground`, the
    /// crop's `edges` (measured here when not given). `effected` is `picture(base:document:scale:)`
    /// when the caller already has it (the editor keeps it for the canvas); otherwise it's made here.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets, wallpaper: CGImage? = nil,
                              extended: ExtendedCanvas = .transparent, edges: EdgeFill? = nil, effected: CGImage? = nil) -> CGImage? {
        let content = document.canvasRect
        let backdrop = document.backdrop
        let layout = document.backdropLayout
        let canvas = layout?.canvas ?? content.size
        let k = document.outputScale
        let w = Int((canvas.width * k).rounded()), h = Int((canvas.height * k).rounded())
        guard w > 0, h > 0, content.width > 0, content.height > 0, CGFloat(w) * CGFloat(h) <= document.outputPixelLimit else { return nil }
        // RGB only: an 8-bit BGRA context can't use grayscale/indexed/CMYK spaces.
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        if k != 1 {
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: CGFloat(w) / canvas.width, y: CGFloat(h) / canvas.height)
        }
        // From here on: canvas pixels, top-left origin.
        ctx.translateBy(x: 0, y: canvas.height)
        ctx.scaleBy(x: 1, y: -1)
        if let backdrop, let layout, let device = layout.device {
            drawOnDevice(device, base: base, picture: effected ?? Self.picture(base: base, document: document, scale: scale), document: document,
                         backdrop: backdrop, layout: layout, scale: scale, assets: assets, wallpaper: wallpaper, in: ctx)
            return ctx.makeImage()
        }

        var imageRect = CGRect(origin: .zero, size: content.size)
        let shadow = backdrop.flatMap { b in layout.flatMap { BackdropRenderer.shadowImage(for: $0.content, backdrop: b, scale: scale) } }
        let shown = document.shownRect
        let edge = backdrop.flatMap { $0.inset > 0 && !shown.isNull ? BackdropRenderer.edgeColor(of: base, crop: shown) : nil }
        /// Everything behind the screenshot (also repainted into its rounded-off corners).
        func paintBehind() {
            guard let backdrop, let layout else { return }
            BackdropRenderer.drawFill(backdrop, layout: layout, scale: scale, wallpaper: wallpaper, in: ctx)
            if let shadow {
                ctx.saveGState()
                // Not under the (rounded) content: an extended canvas shows the fill through it. Its
                // rounded-off corners do get the shadow, as on screen.
                let r = min(backdrop.innerRadius * scale, layout.content.width / 2, layout.content.height / 2)
                ctx.addRect(CGRect(origin: .zero, size: layout.canvas))
                ctx.addPath(CGPath(roundedRect: layout.content, cornerWidth: r, cornerHeight: r, transform: nil))
                ctx.clip(using: .evenOdd)
                ctx.interpolationQuality = .high
                AnnotationRenderer.drawUpright(shadow.image, in: shadow.rect, ctx: ctx)
                ctx.restoreGState()
            }
        }
        if let backdrop, let layout {
            imageRect = layout.image(inset: (backdrop.inset * scale).rounded())
            paintBehind()
            if let edge { BackdropRenderer.drawInsetFrame(backdrop, layout: layout, scale: scale, edgeColor: edge, in: ctx) }
        }
        ctx.saveGState()
        ctx.clip(to: imageRect)
        // Image pixels, positioned so the canvas lands on `imageRect`.
        ctx.translateBy(x: imageRect.minX - content.minX, y: imageRect.minY - content.minY)
        fillExtension(content, base: base, shown: shown, extended: extended, edges: edges, in: ctx)
        let picture = effected ?? Self.picture(base: base, document: document, scale: scale)
        drawPicture(base: base, picture: picture, document: document, scale: scale, assets: assets, shown: shown, in: ctx) { $0.clip(to: shown) }
        ctx.restoreGState()
        if let backdrop, let layout {
            // Round the screenshot's corners (frame colour inside an inset, else the backdrop),
            // then the whole picture's.
            BackdropRenderer.forEachCorner(of: imageRect, radius: backdrop.innerRadius * scale, in: ctx) {
                if let edge { ctx.setFillColor(edge); ctx.fill(imageRect) } else { paintBehind() }
            }
            BackdropRenderer.forEachCorner(of: CGRect(origin: .zero, size: layout.canvas), radius: backdrop.outerRadius * scale, in: ctx) {
                ctx.clear(CGRect(origin: .zero, size: layout.canvas))
            }
        }
        return ctx.makeImage()
    }

    /// The canvas past the image (`canvas` but `shown`, image pixels) in the image's background
    /// colours, for `.imageBackground`; transparent otherwise (or with no image showing).
    private static func fillExtension(_ canvas: CGRect, base: CGImage, shown: CGRect, extended: ExtendedCanvas, edges: EdgeFill?, in ctx: CGContext) {
        guard extended == .imageBackground, !shown.isNull, canvas != shown,
              let fill = edges ?? EdgeFill.measure(base, in: shown) else { return }
        let space = rgbColorSpace(for: base)
        for (rect, color) in fill.regions(canvas: canvas, image: shown) {
            ctx.setFillColor(EdgeFill.cgColor(color, space: space))
            ctx.fill(rect)
        }
    }

    /// The screenshot as the canvas shows it: `base` under the document's effects, or `base` itself
    /// when there are none (or they couldn't be drawn). The canvas and every export use this.
    public static func picture(base: CGImage, document: EditorDocument, scale: CGFloat) -> CGImage {
        guard document.effects.contains(where: \.isVisible) else { return base }
        return EffectRenderer.apply(document.effects, to: base, scale: scale, frame: document.shownRect) ?? base
    }

    /// The picture (`base` with its effects; within what `clipBase` leaves), every annotation (each
    /// cut one only inside its crop) and the spotlights' dim over `shown`, into a context in image
    /// pixels (y down). Annotations that read pixels (blur, magnifier) read the capture itself, not
    /// the effects: a redaction stays as strong and a magnifier as sharp whatever the effects do.
    private static func drawPicture(base: CGImage, picture: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets, shown: CGRect,
                                    in ctx: CGContext, clipBase: (CGContext) -> Void) {
        if !shown.isNull {
            ctx.saveGState()
            clipBase(ctx)
            AnnotationRenderer.drawUpright(picture, in: CGRect(x: 0, y: 0, width: base.width, height: base.height), ctx: ctx)
            ctx.restoreGState()
        }
        AnnotationRenderer.drawAll(document.annotations, in: ctx, scale: scale, context: RenderContext(base: base, assets: assets), clips: document.clips)
        if !shown.isNull {
            AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness, imageRect: shown, in: ctx)
        }
    }

    /// Image ▸ Rasterize: `document.rasterizeRect` (the image and the canvas) with the annotations
    /// baked in, at native pixels, without the backdrop or the output scale. What the canvas shows
    /// stays exactly as it was: past the crop, `extended` (the image's pixels the crop cut but the
    /// canvas covers stay cut); the image outside the canvas (hidden by the new crop) is kept. The
    /// effects are baked in too (`effected`, as for `render`).
    public static func rasterize(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets,
                                 extended: ExtendedCanvas = .transparent, edges: EdgeFill? = nil, effected: CGImage? = nil) -> CGImage? {
        let rect = document.rasterizeRect, image = CGRect(origin: .zero, size: document.imageSize)
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0, rect.width * rect.height <= document.outputPixelLimit + image.width * image.height else { return nil }
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: rect.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        let canvas = document.canvasRect, crop = document.cropRect.integral.intersection(canvas)
        let shown = document.shownRect
        fillExtension(canvas, base: base, shown: shown, extended: extended, edges: edges, in: ctx)
        let picture = effected ?? Self.picture(base: base, document: document, scale: scale)
        drawPicture(base: base, picture: picture, document: document, scale: scale, assets: assets, shown: shown, in: ctx) { ctx in
            // Even-odd over image, canvas and crop (crop ⊂ canvas): the crop, and the image outside the canvas.
            ctx.addRect(image)
            ctx.addRect(canvas)
            if !crop.isNull { ctx.addRect(crop) }
            ctx.clip(using: .evenOdd)
        }
        return ctx.makeImage()
    }
}
