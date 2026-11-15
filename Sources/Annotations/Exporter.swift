import CoreGraphics

public enum Exporter {
    /// The crop region of `base` with every annotation drawn on top, at native pixel size.
    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat) -> CGImage? {
        render(base: base, document: document, scale: scale, assets: ImageAssets())
    }

    public static func render(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets) -> CGImage? {
        let crop = document.cropRect.integral
        let w = Int(crop.width), h = Int(crop.height)
        guard w > 0, h > 0 else { return nil }
        // RGB only: an 8-bit BGRA context can't use grayscale/indexed/CMYK spaces.
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Base image in the context's native y-up space, positioned so the crop fills it.
        ctx.draw(base, in: CGRect(x: -crop.minX, y: crop.maxY - CGFloat(base.height), width: CGFloat(base.width), height: CGFloat(base.height)))
        // Annotations: image pixels, top-left origin.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        let context = RenderContext(base: base, assets: assets)
        for a in document.annotations where !a.shape.isSpotlight {
            AnnotationRenderer.draw(a, in: ctx, scale: scale, context: context)
        }
        AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness,
                                          imageRect: CGRect(origin: .zero, size: document.imageSize), in: ctx)
        return ctx.makeImage()
    }
}
