import Annotations
import CoreGraphics

/// One image to lay out, with its pixels per point (a Retina capture is 2).
public struct LayoutImage: @unchecked Sendable {
    public var image: CGImage
    public var scale: CGFloat
    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }
}

/// A drawn layout: the picture and where each image went.
public struct LayoutResult: @unchecked Sendable {
    public var image: CGImage
    public var plan: LayoutPlan
}

/// Draws layouts. Off the main thread is fine: nothing here touches AppKit.
public enum LayoutRenderer {
    /// The picture for `images` laid out by `options`; nil with no images or no memory for it.
    /// `fit`: draw the whole picture at most this many pixels on its longest side (a live preview),
    /// the plan's frames scaled with it.
    public static func render(_ images: [LayoutImage], options: LayoutOptions, fit: CGFloat? = nil) -> LayoutResult? {
        guard !images.isEmpty else { return nil }
        var plan = LayoutEngine.plan(sizes: images.map { CGSize(width: $0.image.width, height: $0.image.height) },
                                     scales: images.map(\.scale), options: options)
        if let fit, max(plan.canvas.width, plan.canvas.height) > fit {
            plan = scaled(plan, by: fit / max(plan.canvas.width, plan.canvas.height))
        }
        guard let image = draw(images, plan: plan, options: options) else { return nil }
        return LayoutResult(image: image, plan: plan)
    }

    /// `plan` drawn `k` times as large (a preview's smaller pixels).
    static func scaled(_ plan: LayoutPlan, by k: CGFloat) -> LayoutPlan {
        func px(_ v: CGFloat) -> CGFloat { (v * k).rounded() }
        var p = plan
        p.scale = plan.scale * k
        p.canvas = CGSize(width: max(px(plan.canvas.width), 1), height: max(px(plan.canvas.height), 1))
        p.tiles = plan.tiles.map { t in
            let x0 = px(t.frame.minX), y0 = px(t.frame.minY)
            return LayoutTile(frame: CGRect(x: x0, y: y0, width: max(px(t.frame.maxX) - x0, 1), height: max(px(t.frame.maxY) - y0, 1)),
                              rotation: t.rotation)
        }
        return p
    }

    static func draw(_ images: [LayoutImage], plan: LayoutPlan, options o: LayoutOptions) -> CGImage? {
        let w = Int(plan.canvas.width), h = Int(plan.canvas.height)
        // The images' own colour space when it's RGB (a Display P3 capture keeps its colours), else sRGB.
        let first = images.first?.image.colorSpace
        let space = first.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // y down, in pixels, as the plan is.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        let canvas = CGRect(origin: .zero, size: plan.canvas)
        if case .fill(let fill) = o.background {
            BackdropRenderer.drawFill(Backdrop(fill: fill), layout: BackdropLayout(canvas: plan.canvas, content: canvas), scale: plan.scale,
                                      wallpaper: nil, in: ctx)
        } else if case .backdrop(let b) = o.background {
            let picture = BackgroundPicture.render(b, canvas: plan.canvas, quality: .full) {
                if case .photo(let p) = b.fill { return BackgroundStore.standard.load(p) }
                return nil
            }
            BackdropRenderer.drawFill(b, layout: BackdropLayout(canvas: plan.canvas, content: canvas), scale: plan.scale, wallpaper: picture, in: ctx)
        }
        let radius = max(o.cornerRadius, 0) * plan.scale
        // The backdrop's own shadow, drawn per tile: the shape and softness match a framed screenshot's.
        let shadowLook = Backdrop(fill: .solid(RGBAColor(r: 1, g: 1, b: 1, a: 1)), padding: 0, shadow: min(max(o.shadow, 0), 1),
                                  innerRadius: max(o.cornerRadius, 0))
        let pairs = Array(zip(images, plan.tiles))
        func turned(_ t: LayoutTile, _ body: () -> Void) {
            ctx.saveGState()
            if t.rotation != 0 {
                ctx.translateBy(x: t.frame.midX, y: t.frame.midY)
                ctx.rotate(by: t.rotation * .pi / 180)   // y down: positive turns clockwise
                ctx.translateBy(x: -t.frame.midX, y: -t.frame.midY)
            }
            body()
            ctx.restoreGState()
        }
        func shadow(_ t: LayoutTile) {
            guard let s = BackdropRenderer.shadowImage(for: t.frame, backdrop: shadowLook, scale: plan.scale) else { return }
            turned(t) { upright(s.image, in: s.rect, ctx) }
        }
        func tile(_ img: CGImage, _ t: LayoutTile) {
            turned(t) {
                let r = min(radius, t.frame.width / 2, t.frame.height / 2)
                if r > 0.5 {
                    ctx.addPath(CGPath(roundedRect: t.frame, cornerWidth: r, cornerHeight: r, transform: nil))
                    ctx.clip()
                }
                upright(img, in: t.frame, ctx)
            }
        }
        if o.kind == .stack {
            // Back to front, each card's shadow falling on the ones behind it.
            for (item, t) in pairs.reversed() {
                shadow(t)
                tile(item.image, t)
            }
        } else {
            // Side by side: every shadow first, so none darkens a neighbour.
            for (_, t) in pairs { shadow(t) }
            for (item, t) in pairs { tile(item.image, t) }
        }
        return ctx.makeImage()
    }

    /// Draws `image` the right way up into `rect` of a y-down context.
    static func upright(_ image: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }
}
