import CoreGraphics

public enum Exporter {
    /// The crop region of `base` with every annotation drawn on top, at native pixel size.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat) -> CGImage? {
        render(base: base, document: document, scale: scale, assets: ImageAssets())
    }

    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets) -> CGImage? {
        let crop = document.cropRect.integral
        // Resize presets render straight into the scaled context: no full-size intermediate.
        let k = document.outputScale
        let w = Int((crop.width * k).rounded()), h = Int((crop.height * k).rounded())
        guard w > 0, h > 0, CGFloat(w) * CGFloat(h) <= EditorDocument.maxOutputPixels else { return nil }
        // RGB only: an 8-bit BGRA context can't use grayscale/indexed/CMYK spaces.
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        if k != 1 {
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: CGFloat(w) / crop.width, y: CGFloat(h) / crop.height)
        }
        // Base image in the context's native y-up space, positioned so the crop fills it.
        ctx.draw(base, in: CGRect(x: -crop.minX, y: crop.maxY - CGFloat(base.height), width: CGFloat(base.width), height: CGFloat(base.height)))
        // Annotations: image pixels, top-left origin.
        ctx.translateBy(x: 0, y: crop.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        let context = RenderContext(base: base, assets: assets)
        AnnotationRenderer.drawAll(document.annotations, in: ctx, scale: scale, context: context)
        AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness,
                                          imageRect: CGRect(origin: .zero, size: document.imageSize), in: ctx)
        return ctx.makeImage()
    }
}
