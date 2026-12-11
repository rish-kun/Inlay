import CoreGraphics
import Imaging

extension Exporter {
    /// A backdrop with a device: the fill, the device's shadow, the crop on its screen (bars of the
    /// crop's edge colour where the shapes differ), the device over it, then every annotation on top,
    /// unclipped, so one that reaches past the crop (a loupe, a lifted card) breaks out over the
    /// device and the fill, and last the spotlights' dim over the crop, as the canvas layers them
    /// (and as the export without a device draws them). `ctx` is y-down canvas pixels.
    static func drawOnDevice(_ device: PlacedDevice, base: CGImage, picture: CGImage, document: EditorDocument, backdrop: Backdrop,
                             layout: BackdropLayout, scale: CGFloat, assets: ImageAssets, wallpaper: CGImage?, in ctx: CGContext) {
        let canvas = CGRect(origin: .zero, size: layout.canvas)
        let content = document.canvasRect, shown = document.shownRect
        // Image pixels to canvas pixels.
        let toCanvas = CGAffineTransform(translationX: layout.content.minX - content.minX, y: layout.content.minY - content.minY)
        BackdropRenderer.drawFill(backdrop, layout: layout, scale: scale, wallpaper: wallpaper, in: ctx)
        ctx.interpolationQuality = .high
        for s in BackdropRenderer.deviceShadows(device, shadow: backdrop.shadow) { AnnotationRenderer.drawUpright(s.image, in: s.rect, ctx: ctx) }
        ctx.saveGState()
        ctx.addPath(device.screenPath)
        ctx.clip()
        ctx.setFillColor((shown.isNull ? nil : BackdropRenderer.edgeColor(of: base, crop: shown)) ?? CGColor(gray: 0, alpha: 1))
        ctx.fill(device.screen)
        if !shown.isNull {
            ctx.concatenate(toCanvas)
            ctx.saveGState()
            ctx.clip(to: shown)
            AnnotationRenderer.drawUpright(picture, in: CGRect(x: 0, y: 0, width: base.width, height: base.height), ctx: ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
        ctx.saveGState()
        ctx.translateBy(x: device.origin.x, y: device.origin.y)
        DeviceRenderer.drawFront(device.geometry, finish: device.frame.finish, pixel: 1 / max(document.outputScale, 0.01), in: ctx)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.concatenate(toCanvas)
        AnnotationRenderer.drawAll(document.annotations, in: ctx, scale: scale, context: RenderContext(base: base, assets: assets), clips: document.clips)
        // The spotlights dim what the crop shows, annotations included, above everything.
        if !shown.isNull {
            AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness, imageRect: shown, in: ctx)
        }
        ctx.restoreGState()
        BackdropRenderer.forEachCorner(of: canvas, radius: backdrop.outerRadius * scale, in: ctx) { ctx.clear(canvas) }
    }
}

extension Exporter {
    /// A document split for a device scene: the screenshot as the screen shows it (the crop, with
    /// the effects) and its annotations on their own with the spotlights' dim over them (on the
    /// screen when there are no others), over the whole canvas
    /// (`overlay.rect` in the screen picture's pixels, reaching past it where they do), so they can
    /// draw over the device. No backdrop, no resize. Nil if nothing of the image shows.
    public static func deviceShot(base: CGImage, document: EditorDocument, scale: CGFloat, assets: ImageAssets,
                                  effected: CGImage? = nil) -> (screen: CGImage, overlay: DeviceScene.Overlay?)? {
        let shown = document.shownRect.integral, canvas = document.canvasRect.integral
        guard !shown.isNull, shown.width >= 1, shown.height >= 1,
              CGFloat(canvas.width) * canvas.height <= document.outputPixelLimit else { return nil }
        let picture = effected ?? Self.picture(base: base, document: document, scale: scale)
        func context(_ size: CGSize) -> CGContext? {
            let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            ctx?.translateBy(x: 0, y: size.height)
            ctx?.scaleBy(x: 1, y: -1)
            return ctx
        }
        guard let screen = context(shown.size) else { return nil }
        screen.translateBy(x: -shown.minX, y: -shown.minY)
        AnnotationRenderer.drawUpright(picture, in: CGRect(x: 0, y: 0, width: base.width, height: base.height), ctx: screen)
        // The spotlights' dim goes over the annotations, as the editor layers it: in the overlay
        // when there is one, else on the screen.
        let drawn = document.annotations.filter { if case .spotlight = $0.shape { false } else { true } }
        let over = drawn.isEmpty ? nil : context(canvas.size)
        if over == nil {
            AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness, imageRect: shown, in: screen)
        }
        guard let screenImage = screen.makeImage() else { return nil }
        guard let over else { return (screenImage, nil) }
        over.translateBy(x: -canvas.minX, y: -canvas.minY)
        AnnotationRenderer.drawAll(document.annotations, in: over, scale: scale, context: RenderContext(base: base, assets: assets), clips: document.clips)
        AnnotationRenderer.drawSpotlights(document.annotations, darkness: document.spotlightDarkness, imageRect: shown, in: over)
        return (screenImage, over.makeImage().map { DeviceScene.Overlay(image: $0, rect: canvas.offsetBy(dx: -shown.minX, dy: -shown.minY)) })
    }
}
