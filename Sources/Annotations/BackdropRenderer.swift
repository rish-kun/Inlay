import Accelerate
import CoreGraphics
import Imaging

/// Where the screenshot sits on its backdrop, in pixels: `content` is the screenshot plus
/// its inset frame.
public struct BackdropLayout: Equatable, Sendable {
    public var canvas: CGSize
    public var content: CGRect
    public init(canvas: CGSize, content: CGRect) {
        self.canvas = canvas
        self.content = content
    }

    /// The screenshot itself inside the inset frame.
    public func image(inset: CGFloat) -> CGRect { content.insetBy(dx: inset, dy: inset) }
}

/// Backdrop geometry and drawing, shared by export and (geometry) the canvas.
public enum BackdropRenderer {
    /// Padding and inset are points × `scale`; with Auto-balance, the sides with less plain margin
    /// in the screenshot (`balance`, image pixels) get the difference as extra padding, up to a
    /// third of the content; the aspect then grows the shorter side, the padded content centred.
    public static func layout(contentSize: CGSize, backdrop b: Backdrop, scale: CGFloat, balance: Backdrop.Balance = .zero) -> BackdropLayout {
        let inset = (b.inset * scale).rounded(), pad = (b.padding * scale).rounded()
        let content = CGSize(width: contentSize.width + 2 * inset, height: contentSize.height + 2 * inset)
        let e = b.autoBalance ? balance.extra : .zero
        func capped(_ v: CGFloat, _ length: CGFloat) -> CGFloat { min(v, length / 3).rounded() }
        let left = capped(e.left, contentSize.width), right = capped(e.right, contentSize.width)
        let top = capped(e.top, contentSize.height), bottom = capped(e.bottom, contentSize.height)
        let block = CGSize(width: content.width + 2 * pad + left + right, height: content.height + 2 * pad + top + bottom)
        var canvas = block
        if let ratio = b.aspect.ratio {
            if canvas.width / canvas.height < ratio {
                canvas.width = (canvas.height * ratio).rounded()
            } else {
                canvas.height = (canvas.width / ratio).rounded()
            }
        }
        let origin = CGPoint(x: ((canvas.width - block.width) / 2).rounded(.down) + pad + left,
                             y: ((canvas.height - block.height) / 2).rounded(.down) + pad + top)
        return BackdropLayout(canvas: canvas, content: CGRect(origin: origin, size: content))
    }

    /// Draws the background into a y-down context whose user space is the canvas in pixels.
    /// `wallpaper` is the picture a wallpaper or image fill shows, prepared (nil: not loaded).
    public static func drawFill(_ b: Backdrop, layout: BackdropLayout, scale: CGFloat, wallpaper: CGImage?, in ctx: CGContext) {
        let canvas = CGRect(origin: .zero, size: layout.canvas)
        switch b.fill {
        case .solid(let c):
            ctx.setFillColor(c.cgColor)
            ctx.fill(canvas)
        case .gradient(let kind, let a, let c):
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let g = CGGradient(colorsSpace: space, colors: [a.cgColor, c.cgColor] as CFArray, locations: [0, 1]) else { break }
            switch kind {
            case .vertical:
                ctx.drawLinearGradient(g, start: CGPoint(x: canvas.midX, y: 0), end: CGPoint(x: canvas.midX, y: canvas.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            case .diagonal:
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: canvas.width, y: canvas.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            case .radial:
                let c = CGPoint(x: canvas.midX, y: canvas.midY)
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: hypot(canvas.width, canvas.height) / 2, options: [.drawsAfterEndLocation])
            }
        case .mesh(let colors):
            ctx.interpolationQuality = .high
            AnnotationRenderer.drawUpright(meshImage(colors), in: canvas, ctx: ctx)
        case .wallpaper, .image:
            if let wallpaper {
                ctx.interpolationQuality = .high
                AnnotationRenderer.drawUpright(wallpaper, in: aspectFill(CGSize(width: wallpaper.width, height: wallpaper.height), in: canvas), ctx: ctx)
            } else {
                ctx.setFillColor(CGColor(srgbRed: 0xE9 / 255.0, green: 0xE9 / 255.0, blue: 0xEB / 255.0, alpha: 1))
                ctx.fill(canvas)
            }
        }
    }

    /// The inset frame: a rounded rect of the screenshot's edge colour around it.
    public static func drawInsetFrame(_ b: Backdrop, layout: BackdropLayout, scale: CGFloat, edgeColor: CGColor, in ctx: CGContext) {
        guard b.inset > 0 else { return }
        let r = b.innerRadius * scale
        ctx.addPath(CGPath(roundedRect: layout.content, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.setFillColor(edgeColor)
        ctx.fillPath()
    }

    /// The part of `rect`'s corner `i` (0 TL, 1 TR, 2 BR, 3 BL) outside a quarter circle of
    /// radius `r`: what rounding that corner removes. Rounded corners are made by repainting
    /// these small regions; clipping the whole picture to a rounded rect made Core Graphics
    /// build a full-size mask (~16 MB left behind per 4K export).
    public static func cornerOutside(_ rect: CGRect, radius r: CGFloat, corner i: Int) -> (box: CGRect, path: CGPath) {
        let r = min(r, rect.width / 2, rect.height / 2)
        let x = i == 1 || i == 2 ? rect.maxX - r : rect.minX, y = i >= 2 ? rect.maxY - r : rect.minY
        let box = CGRect(x: x, y: y, width: r, height: r)
        let c = CGPoint(x: i == 1 || i == 2 ? rect.maxX - r : rect.minX + r, y: i >= 2 ? rect.maxY - r : rect.minY + r)
        let p = CGMutablePath()
        p.addRect(box)
        p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        return (box, p)
    }

    /// Calls `paint` clipped to each corner region of `rect` that a radius `r` cuts away.
    public static func forEachCorner(of rect: CGRect, radius r: CGFloat, in ctx: CGContext, _ paint: () -> Void) {
        guard r > 0.5 else { return }
        for i in 0..<4 {
            let (box, path) = cornerOutside(rect, radius: r, corner: i)
            ctx.saveGState()
            ctx.clip(to: box)
            ctx.addPath(path)
            ctx.clip(using: .evenOdd)
            paint()
            ctx.restoreGState()
        }
    }

    /// The average colour of the crop's outermost pixels: the inset frame's colour.
    public static func edgeColor(of image: CGImage, crop: CGRect) -> CGColor? {
        let c = crop.integral
        let strips = [CGRect(x: c.minX, y: c.minY, width: c.width, height: 1), CGRect(x: c.minX, y: c.maxY - 1, width: c.width, height: 1),
                      CGRect(x: c.minX, y: c.minY, width: 1, height: c.height), CGRect(x: c.maxX - 1, y: c.minY, width: 1, height: c.height)]
        let avgs = strips.compactMap { ColorTools.average(image, in: $0) }
        guard !avgs.isEmpty else { return nil }
        func mean(_ k: KeyPath<RGBA8, UInt8>) -> CGFloat { CGFloat(avgs.reduce(0) { $0 + Int($1[keyPath: k]) }) / CGFloat(avgs.count) / 255 }
        return CGColor(srgbRed: mean(\.r), green: mean(\.g), blue: mean(\.b), alpha: 1)
    }

    /// The drop shadow under the framed screenshot, pre-blurred at low resolution and
    /// returned with the canvas rect (pixels, top-left origin) to draw it into.
    ///
    /// A shadow is pure low-frequency, so it's computed at ~1/6 of its blur size and scaled up.
    /// Core Graphics' own shadow (with a transparency layer) blurred full-size buffers and
    /// left ~85 MB of malloc pages behind after a 4K export.
    public static func shadowImage(for content: CGRect, backdrop b: Backdrop, scale: CGFloat) -> (image: CGImage, rect: CGRect)? {
        guard b.shadow > 0, content.width > 0, content.height > 0 else { return nil }
        let blur = 40 * CGFloat(b.shadow) * scale
        let rect = content.insetBy(dx: -blur, dy: -blur).offsetBy(dx: 0, dy: 10 * CGFloat(b.shadow) * scale)
        let f = max(1, blur / 6)
        let w = max(1, Int((rect.width / f).rounded(.up))), h = max(1, Int((rect.height / f).rounded(.up)))
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let tmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let data = ctx.data, let tmpData = tmp.data else { return nil }
        // The framed screenshot's shape, in the small context (y-up), in translucent black.
        let shape = CGRect(x: blur / f, y: blur / f, width: content.width / f, height: content.height / f)
        let r = min(b.innerRadius * scale / f, min(shape.width, shape.height) / 2)
        ctx.addPath(CGPath(roundedRect: shape, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.5 * b.shadow))
        ctx.fillPath()
        // Two tent passes ≈ a Gaussian about as wide as Core Graphics' `blur`.
        let k = UInt32(max(3, Int(blur / f)) | 1)
        var a = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        var t = vImage_Buffer(data: tmpData, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        vImageTentConvolve_ARGB8888(&a, &t, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        vImageTentConvolve_ARGB8888(&t, &a, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        return ctx.makeImage().map { ($0, rect) }
    }

    /// 64×64 bilinear blend of four corner colours (TL, TR, BL, BR), for mesh fills on screen
    /// and in export alike.
    public static func meshImage(_ colors: [RGBAColor]) -> CGImage {
        let c = colors.count >= 4 ? Array(colors.prefix(4)) : colors + Array(repeating: colors.last ?? RGBAColor(r: 1, g: 1, b: 1, a: 1), count: 4 - colors.count)
        let n = 64
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<n {
            let v = Double(y) / Double(n - 1)
            for x in 0..<n {
                let u = Double(x) / Double(n - 1)
                func blend(_ k: KeyPath<RGBAColor, Double>) -> UInt8 {
                    let top = c[0][keyPath: k] * (1 - u) + c[1][keyPath: k] * u
                    let bottom = c[2][keyPath: k] * (1 - u) + c[3][keyPath: k] * u
                    return UInt8(((top * (1 - v) + bottom * v) * 255).rounded())
                }
                let i = (y * n + x) * 4
                px[i] = blend(\.r); px[i + 1] = blend(\.g); px[i + 2] = blend(\.b); px[i + 3] = 255
            }
        }
        return ctx.makeImage()!
    }

    /// The wallpaper scaled down to at most `maxSide` and blurred (`blur` 0…1).
    public static func preparedWallpaper(_ image: CGImage, maxSide: Int = 1600, blur: Double) -> CGImage? {
        let k = min(1, CGFloat(maxSide) / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let kernel = Int(blur * 40) | 1
        if kernel > 1, let tmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
           let tmpData = tmp.data {
            var a = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            var b = vImage_Buffer(data: tmpData, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            let k32 = UInt32(kernel)
            vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, k32, k32, nil, vImage_Flags(kvImageEdgeExtend))
            vImageTentConvolve_ARGB8888(&b, &a, nil, 0, 0, k32, k32, nil, vImage_Flags(kvImageEdgeExtend))
        }
        return ctx.makeImage()
    }

    /// `size` scaled to cover `rect`, centred.
    public static func aspectFill(_ size: CGSize, in rect: CGRect) -> CGRect {
        let k = max(rect.width / max(size.width, 1), rect.height / max(size.height, 1))
        let w = size.width * k, h = size.height * k
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }
}
