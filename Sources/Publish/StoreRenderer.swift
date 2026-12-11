import Annotations
import CoreGraphics
import Foundation
import Imaging

/// Draws a store or social image at the template's exact pixel size.
///
/// The composition follows what reads as designed in a store listing: a short, heavy headline with
/// tight tracking and a lighter, smaller subline under it, both on generous margins; the device
/// filling what's left, centred, with real room between it and the words. Every measure comes
/// from the canvas's short side, so one template looks the same at 1200×627 and 2880×1800.
public enum StoreRenderer {
    /// Where everything landed, in pixels (y down).
    public struct Layout: Equatable, Sendable {
        public var canvas: CGSize
        public var margin: CGFloat
        public var headline: CGRect?
        public var subline: CGRect?
        public var headlineSize: CGFloat
        public var sublineSize: CGFloat
        /// The headline and subline together (zero height without words).
        public var text: CGRect
        /// The room the device or card was fitted into.
        public var area: CGRect
        /// The device's outline (or the card's), as drawn.
        public var device: CGRect
        public var logo: CGRect?
        public var watermark: CGRect?
        public var deviceKind: StoreTemplate.Device
    }

    public struct Inputs: @unchecked Sendable {
        public var shot: StoreShot
        public var template: StoreTemplate
        /// With `template.brand`: the logo and watermark come from here.
        public var brand: BrandKit?
        public var logo: CGImage?
        /// Annotations to draw over the screenshot (a document's, kept apart so they can reach past
        /// the device), in the screenshot's pixels.
        public var overlay: DeviceScene.Overlay?
        public init(shot: StoreShot, template: StoreTemplate, brand: BrandKit? = nil, logo: CGImage? = nil, overlay: DeviceScene.Overlay? = nil) {
            self.shot = shot
            self.template = template
            self.brand = brand
            self.logo = logo
            self.overlay = overlay
        }
    }

    /// The default background: a soft blue-to-violet gradient, which flatters most screenshots.
    public static let defaultBackground = Backdrop(fill: Backdrop.gradientPresets[5])

    // MARK: Layout

    /// The device `auto` resolves to for a screenshot of `size`: a tall one a phone, a 3:4 one a
    /// tablet, a wide one a laptop.
    public static func resolvedDevice(_ d: StoreTemplate.Device, for size: CGSize) -> StoreTemplate.Device {
        guard d == .auto else { return d }
        let a = size.width / max(size.height, 1)
        if a < 0.62 { return .phone }
        if a < 0.85 { return .tablet }
        return .laptop
    }

    static func headlineText(_ s: String, size: CGFloat, t: StoreTemplate, color: CGColor) -> PublishText {
        // Display type: tighter tracking as it grows, lines close together.
        PublishText(s, size: size, weight: t.weight, family: t.font, color: color, align: t.align, leading: 1.08,
                    tracking: size > 40 ? -0.014 : -0.006)
    }

    static func sublineText(_ s: String, size: CGFloat, t: StoreTemplate, color: CGColor) -> PublishText {
        PublishText(s, size: size, weight: .regular, family: t.font, color: color, align: t.align, leading: 1.3)
    }

    public static func layout(_ inputs: Inputs) -> Layout {
        let t = inputs.template, shot = inputs.shot
        let W = CGFloat(t.width), H = CGFloat(t.height), short = min(W, H)
        let portrait = H > W * 1.15
        let m = (short * 0.075).rounded()
        // Long lines read poorly on wide canvases: the words keep to a column.
        let textWidth = portrait ? W - 2 * m : min(W - 2 * m, max(W * 0.68, short * 1.1))
        let textX: CGFloat = switch t.align {
        case .left: m
        case .center: (W - textWidth) / 2
        case .right: W - m - textWidth
        }

        var hs = (t.captionScale.map { short * CGFloat($0) } ?? (portrait ? W * 0.074 : short * 0.072)).rounded()
        let caption = shot.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub = shot.subcaption.trimmingCharacters(in: .whitespacesAndNewlines)
        let ink = CGColor(gray: 0, alpha: 1)
        // At most three lines of headline: a longer one steps down in size until it fits.
        if !caption.isEmpty {
            let floor = hs * 0.55
            while hs > floor, headlineText(caption, size: hs, t: t, color: ink).lines(width: textWidth) > 3 { hs = (hs * 0.92).rounded() }
        }
        let ss = max(14, (hs * 0.45).rounded())
        let headH = caption.isEmpty ? 0 : headlineText(caption, size: hs, t: t, color: ink).height(width: textWidth)
        let subLines = sub.isEmpty ? 0 : min(sublineText(sub, size: ss, t: t, color: ink).lines(width: textWidth), 3)
        let subH = CGFloat(subLines) * ss * 1.3
        let between = headH > 0 && subH > 0 ? (hs * 0.38).rounded() : 0
        let textH = headH + between + subH

        // The logo sits in its corner; words on the same edge start below (or end above) it.
        var logoRect: CGRect?
        let brand = t.brand ? inputs.brand : nil
        if let brand, brand.logoCorner != .none, let logo = inputs.logo {
            let lh = (short * 0.052).rounded()
            let lw = min(lh * CGFloat(logo.width) / CGFloat(max(logo.height, 1)), W * 0.3)
            // On the words' margin, so the logo and a left-aligned headline share one edge.
            let inset = m
            let x = brand.logoCorner == .topLeft || brand.logoCorner == .bottomLeft ? inset : W - inset - lw
            let y = brand.logoCorner == .topLeft || brand.logoCorner == .topRight ? inset : H - inset - lh
            logoRect = CGRect(x: x, y: y, width: lw, height: lh)
        }
        let logoTop = logoRect.map { $0.minY < H / 2 } ?? false
        let logoBottom = logoRect.map { $0.minY >= H / 2 } ?? false

        let gap = textH > 0 ? (portrait ? hs * 0.95 : hs * 0.7).rounded() : 0
        var topEdge = portrait ? (m * 1.25).rounded() : m, bottomEdge = H - m
        if logoTop, let l = logoRect { topEdge = max(topEdge, l.maxY + m * 0.5) }
        if logoBottom, let l = logoRect { bottomEdge = min(bottomEdge, l.minY - m * 0.5) }

        let textRect: CGRect
        let area: CGRect
        if t.position == .top {
            textRect = CGRect(x: textX, y: topEdge, width: textWidth, height: textH)
            let top = textH > 0 ? textRect.maxY + gap : topEdge
            area = CGRect(x: m, y: top, width: W - 2 * m, height: max(bottomEdge - top, 1))
        } else {
            textRect = CGRect(x: textX, y: bottomEdge - textH, width: textWidth, height: textH)
            let bottom = textH > 0 ? textRect.minY - gap : bottomEdge
            let top = portrait ? (m * 1.25).rounded() : m
            let areaTop = logoTop ? max(top, (logoRect?.maxY ?? 0) + m * 0.5) : top
            area = CGRect(x: m, y: areaTop, width: W - 2 * m, height: max(bottom - areaTop, 1))
        }
        let headline = headH > 0 ? CGRect(x: textRect.minX, y: textRect.minY, width: textWidth, height: headH) : nil
        let subline = subH > 0 ? CGRect(x: textRect.minX, y: textRect.minY + headH + between, width: textWidth, height: subH) : nil

        var watermarkRect: CGRect?
        if let brand, let w = brand.watermark?.trimmingCharacters(in: .whitespaces), !w.isEmpty {
            let size = max(12, (short * 0.02).rounded())
            let text = PublishText(w, size: size, weight: .medium, family: t.font, color: ink)
            let width = min(text.lineWidth + 2, W * 0.5), inset = (m * 0.7).rounded()
            // The bottom corner the logo doesn't take.
            let left = brand.logoCorner == .bottomRight
            watermarkRect = CGRect(x: left ? inset : W - inset - width, y: H - inset - size * 1.2, width: width, height: size * 1.2)
        }

        let kind = resolvedDevice(t.device, for: CGSize(width: shot.image.width, height: shot.image.height))
        let device = fitDevice(kind, screen: CGSize(width: shot.image.width, height: shot.image.height), into: area)
        return Layout(canvas: CGSize(width: W, height: H), margin: m, headline: headline, subline: subline, headlineSize: hs,
                      sublineSize: ss, text: textRect, area: area, device: device, logo: logoRect, watermark: watermarkRect, deviceKind: kind)
    }

    /// The device's outline (or the plain card's) fitted into `area`, centred.
    static func fitDevice(_ kind: StoreTemplate.Device, screen: CGSize, into area: CGRect) -> CGRect {
        let size: CGSize
        if kind == .none || kind == .auto {
            size = screen
        } else {
            let k = DeviceFrame.Kind(rawValue: kind.rawValue) ?? .phone
            let s = DeviceRenderer.screenSize(for: k, content: screen)
            size = DeviceRenderer.geometry(k, screen: s.size, landscape: s.landscape).size
        }
        let f = min(area.width / max(size.width, 1), area.height / max(size.height, 1))
        let w = size.width * f, h = size.height * f
        return CGRect(x: (area.midX - w / 2).rounded(), y: (area.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded())
    }

    // MARK: Drawing

    /// The image at exactly the template's size, without an alpha channel (the App Store refuses
    /// screenshots with one). `background` draws the backdrop into a y-down context of the given
    /// size; nil draws the template's plain fill (pictures need the caller to prepare them).
    /// `scale` below 1 draws a smaller picture of exactly the same layout (the window's preview),
    /// so words wrap there as they will in the export.
    public static func render(_ inputs: Inputs, scale: CGFloat = 1, background: ((CGContext, CGSize) -> Void)? = nil) -> (image: CGImage, layout: Layout)? {
        let l = layout(inputs)
        let t = inputs.template
        let k = min(max(scale, 0.05), 1)
        let pw = k == 1 ? t.width : max(Int((CGFloat(t.width) * k).rounded()), 1)
        let ph = k == 1 ? t.height : max(Int((CGFloat(t.height) * k).rounded()), 1)
        guard let ctx = PublishColor.bitmap(pw, ph, opaque: true) else { return nil }
        ctx.scaleBy(x: CGFloat(pw) / CGFloat(t.width), y: CGFloat(ph) / CGFloat(t.height))
        let canvas = CGRect(origin: .zero, size: l.canvas)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(canvas)
        ctx.saveGState()
        if let background {
            background(ctx, l.canvas)
        } else {
            let b = backdrop(t, brand: inputs.brand)
            BackdropRenderer.drawFill(b, layout: BackdropLayout(canvas: l.canvas, content: canvas), scale: 1, wallpaper: nil, in: ctx)
        }
        ctx.restoreGState()

        // Words in white or near-black, whichever the background under them is darker or lighter
        // than; the subline the same colour, quieter.
        let ink: CGColor
        if let c = t.captionColor {
            ink = CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
        } else {
            ink = autoInk(ctx, under: l.text.isEmpty ? l.area : l.text, canvas: l.canvas, scale: CGFloat(pw) / CGFloat(t.width))
        }
        let soft = ink.copy(alpha: (ink.alpha) * 0.74) ?? ink

        drawShot(inputs, l, ctx: ctx)
        if let r = l.headline { headlineText(inputs.shot.caption.trimmingCharacters(in: .whitespacesAndNewlines), size: l.headlineSize, t: t, color: ink).draw(in: r, ctx: ctx) }
        if let r = l.subline { sublineText(inputs.shot.subcaption.trimmingCharacters(in: .whitespacesAndNewlines), size: l.sublineSize, t: t, color: soft).draw(in: r, ctx: ctx) }
        if let r = l.logo, let logo = inputs.logo { PublishColor.drawUpright(logo, in: r, ctx: ctx) }
        if let r = l.watermark, let brand = inputs.brand, let w = brand.watermark {
            let wmInk = autoInk(ctx, under: r, canvas: l.canvas, scale: CGFloat(pw) / CGFloat(t.width)).copy(alpha: CGFloat(min(max(brand.watermarkOpacity, 0), 1))) ?? ink
            PublishText(w, size: r.height / 1.2, weight: .medium, family: t.font, color: wmInk, align: .left, leading: 1.2).draw(in: r, ctx: ctx)
        }
        guard let image = ctx.makeImage() else { return nil }
        return (image, l)
    }

    /// The template's background: its own, the brand's, or the default gradient.
    public static func backdrop(_ t: StoreTemplate, brand: BrandKit?) -> Backdrop {
        t.background ?? (t.brand ? brand?.background : nil) ?? defaultBackground
    }

    /// White over a dark background, near-black over a light one.
    static func autoInk(_ ctx: CGContext, under rect: CGRect, canvas: CGSize, scale k: CGFloat = 1) -> CGColor {
        guard let snapshot = ctx.makeImage() else { return GuideExporter.ink }
        let rect = CGRect(x: rect.minX * k, y: rect.minY * k, width: rect.width * k, height: rect.height * k)
        let canvas = CGSize(width: canvas.width * k, height: canvas.height * k)
        // The bitmap's rows run top-down in memory, as the y-down rect does.
        let r = rect.intersection(CGRect(origin: .zero, size: canvas))
        guard !r.isNull, r.width >= 1, r.height >= 1, let part = snapshot.cropping(to: r.integral) else { return GuideExporter.ink }
        return PublishColor.luminance(PublishColor.average(part)) < 0.42 ? CGColor(gray: 1, alpha: 1) : PublishColor.hex(0x111114)
    }

    private static func drawShot(_ inputs: Inputs, _ l: Layout, ctx: CGContext) {
        let shot = inputs.shot
        guard l.deviceKind != .none, let kind = DeviceFrame.Kind(rawValue: l.deviceKind.rawValue) else {
            drawCard(shot.image, overlay: inputs.overlay, in: l.device, short: min(l.canvas.width, l.canvas.height), ctx: ctx)
            return
        }
        let frame = DeviceFrame(kind, finish: inputs.template.darkDevice ? .black : .silver)
        var scene = DeviceScene(shots: [DeviceScene.Shot(image: shot.image, device: frame, overlay: inputs.overlay)],
                                preset: .single, background: .transparent, padding: 0.12, shadow: 0.55)
        // Laid out once to learn where the device sits in its own picture, then drawn at the width
        // that makes it exactly `l.device`.
        let probe = scene.layout()
        guard let p0 = probe.placements.first, p0.frame.width > 0 else { return }
        let k = l.device.width / p0.frame.width
        scene.width = max(Int((probe.canvas.width * k).rounded()), 1)
        guard let (picture, layout) = scene.render(), let p = layout.placements.first else { return }
        let origin = CGPoint(x: l.device.minX - p.frame.minX, y: l.device.minY - p.frame.minY)
        PublishColor.drawUpright(picture, in: CGRect(origin: origin, size: CGSize(width: picture.width, height: picture.height)), ctx: ctx)
    }

    /// No device: the screenshot as a card with softly rounded corners, a hairline and a shadow.
    private static func drawCard(_ image: CGImage, overlay: DeviceScene.Overlay?, in rect: CGRect, short: CGFloat, ctx: CGContext) {
        let radius = (short * 0.022).rounded()
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: short * 0.02), blur: short * 0.06, color: CGColor(gray: 0, alpha: 0.28))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        PublishColor.drawUpright(image, in: rect, ctx: ctx)
        ctx.restoreGState()
        if let o = overlay {
            let k = rect.width / CGFloat(max(image.width, 1))
            PublishColor.drawUpright(o.image, in: CGRect(x: rect.minX + o.rect.minX * k, y: rect.minY + o.rect.minY * k,
                                                         width: o.rect.width * k, height: o.rect.height * k), ctx: ctx)
        }
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.12))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
