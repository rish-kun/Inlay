import CoreGraphics

public enum Exporter {
    /// The crop region of `base` with every annotation drawn on top, at native pixel size.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat) -> CGImage? {
        render(base: base, document: document, scale: scale, assets: ImageAssets())
    }

    /// Everything renders straight into one context of the final size: the backdrop (if
    /// any), then the screenshot with its annotations, then the resize scale. No full-size
    /// intermediates.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets, wallpaper: CGImage? = nil) -> CGImage? {
        let crop = document.cropRect.integral
        let canvas = document.canvasSize
        let k = document.outputScale
        let w = Int((canvas.width * k).rounded()), h = Int((canvas.height * k).rounded())
        guard w > 0, h > 0, crop.width > 0, crop.height > 0, CGFloat(w) * CGFloat(h) <= EditorDocument.maxOutputPixels else { return nil }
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

        var imageRect = CGRect(origin: .zero, size: crop.size)
        let backdrop = document.backdrop, layout = document.backdropLayout
        let shadow = backdrop.flatMap { b in layout.flatMap { BackdropRenderer.shadowImage(for: $0.content, backdrop: b, scale: scale) } }
        let edge = backdrop.flatMap { $0.inset > 0 ? BackdropRenderer.edgeColor(of: base, crop: crop) : nil }
        /// Everything behind the screenshot (also repainted into its rounded-off corners).
        func paintBehind() {
            guard let backdrop, let layout else { return }
            BackdropRenderer.drawFill(backdrop, layout: layout, scale: scale, wallpaper: wallpaper, in: ctx)
            if let shadow {
                ctx.saveGState()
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
        // Image pixels, positioned so the crop lands on `imageRect`.
        ctx.translateBy(x: imageRect.minX - crop.minX, y: imageRect.minY - crop.minY)
        AnnotationRenderer.drawUpright(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height), ctx: ctx)
        let context = RenderContext(base: base, assets: assets)
        AnnotationRenderer.drawAll(document.annotations, in: ctx, scale: scale, context: context)
        AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness,
                                          imageRect: CGRect(origin: .zero, size: document.imageSize), in: ctx)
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
}
