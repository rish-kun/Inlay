import CoreGraphics
import CoreText
import Foundation
import Imaging

// Before and after drawn as one picture: side by side, stacked, a slider still, the difference
// highlighted, or an onion-skin blend. Pure CoreGraphics (no AppKit), so the CLI, the Compare
// window's export and the tests share it, off the main thread.

/// How the pair is shown.
public enum CompareMode: String, CaseIterable, Sendable {
    case side, stacked, slider, difference, onion

    public var title: String {
        switch self {
        case .side: "Side by Side"
        case .stacked: "Stacked"
        case .slider: "Slider"
        case .difference: "Difference"
        case .onion: "Onion Skin"
        }
    }

    /// Modes that lay both images over one canvas (the diff's alignment applies to them).
    public var overlays: Bool { self == .slider || self == .difference || self == .onion }
}

/// What sits behind side-by-side and stacked pairs (and fills the gaps when sizes differ).
public enum CompareBackground: String, CaseIterable, Sendable {
    case light, dark, transparent
}

public struct CompareOptions: Equatable, Sendable {
    public var mode: CompareMode = .side
    /// "Before" and "After" captions.
    public var labels = true
    public var beforeLabel = "Before"
    public var afterLabel = "After"
    /// Slider: where the divider sits, 0 (all after) to 1 (all before), from the left.
    public var position: Double = 0.5
    /// Onion skin: the after image's opacity over the before image.
    public var opacity: Double = 0.5
    /// Threshold, min area, merge distance and how differing sizes line up.
    public var diff = DiffOptions()
    public var background: CompareBackground = .light
    /// Pixels per point: spacing and captions scale with it, so a Retina pair gets Retina captions.
    public var scale: CGFloat = 2

    public init(mode: CompareMode = .side, labels: Bool = true, position: Double = 0.5, opacity: Double = 0.5,
                diff: DiffOptions = DiffOptions(), background: CompareBackground = .light, scale: CGFloat = 2) {
        self.mode = mode
        self.labels = labels
        self.position = position
        self.opacity = opacity
        self.diff = diff
        self.background = background
        self.scale = scale
    }
}

public struct CompareResult: @unchecked Sendable {
    public var image: CGImage
    /// The diff, for Difference mode (the regions outlined), else nil.
    public var diff: DiffResult?
}

public enum CompareRenderer {
    // In points; times `scale` in the picture.
    static let padding: CGFloat = 24
    static let gap: CGFloat = 24
    static let captionSize: CGFloat = 13
    static let captionGap: CGFloat = 8
    /// System blue (light appearance): the app's accent, kept fixed so exports look the same everywhere.
    public static let accent = CGColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1)

    /// The full-size picture's pixel size for `options` (what `render` makes without `fit`).
    public static func size(before: CGSize, after: CGSize, options o: CompareOptions) -> CGSize {
        layout(before: before, after: after, options: o).canvas
    }

    /// Draws the pair. `prepared`: a diff already prepared with the same alignment (the window
    /// keeps one while only the threshold moves); made here when Difference mode needs one.
    /// `fit`: at most this many pixels on the longest side (a preview, or a GIF frame).
    public static func render(before: CGImage, after: CGImage, options o: CompareOptions, prepared: PreparedDiff? = nil,
                              fit: CGFloat? = nil) -> CompareResult? {
        let bSize = CGSize(width: before.width, height: before.height), aSize = CGSize(width: after.width, height: after.height)
        let plan = layout(before: bSize, after: aSize, options: o)
        let k = fit.map { min(1, $0 / max(plan.canvas.width, plan.canvas.height, 1)) } ?? 1
        let w = max(Int((plan.canvas.width * k).rounded()), 1), h = max(Int((plan.canvas.height * k).rounded()), 1)
        let space = before.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // y down, in full-size pixels, as the plan is.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: k, y: -k)
        ctx.interpolationQuality = .high
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let canvas = CGRect(origin: .zero, size: plan.canvas)
        if let bg = backgroundColor(o.background) {
            ctx.setFillColor(bg)
            ctx.fill(canvas)
        }
        var diff: DiffResult?
        switch o.mode {
        case .side, .stacked:
            for (img, frame, caption) in [(before, plan.before, plan.beforeCaption), (after, plan.after, plan.afterCaption)] {
                if let caption { drawCaption(caption.text, at: caption.origin, options: o, ctx) }
                LayoutRenderer.upright(img, in: frame, ctx)
                hairline(frame, o, ctx)
            }
        case .slider:
            let split = (plan.canvas.width * CGFloat(min(max(o.position, 0), 1))).rounded()
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: split, height: plan.canvas.height))
            LayoutRenderer.upright(before, in: plan.before, ctx)
            ctx.restoreGState()
            ctx.saveGState()
            ctx.clip(to: CGRect(x: split, y: 0, width: plan.canvas.width - split, height: plan.canvas.height))
            LayoutRenderer.upright(after, in: plan.after, ctx)
            ctx.restoreGState()
            drawDivider(x: split, height: plan.canvas.height, scale: o.scale, ctx)
            if o.labels { drawPills(o, canvas: canvas, ctx) }
        case .onion:
            LayoutRenderer.upright(before, in: plan.before, ctx)
            ctx.setAlpha(CGFloat(min(max(o.opacity, 0), 1)))
            LayoutRenderer.upright(after, in: plan.after, ctx)
            ctx.setAlpha(1)
            if o.labels { drawPills(o, canvas: canvas, ctx) }
        case .difference:
            let p = prepared.flatMap { $0.alignment == o.diff.alignment && $0.beforeSize == bSize && $0.afterSize == aSize ? $0 : nil }
                ?? ImageDiff.prepare(before, after, alignment: o.diff.alignment)
            guard let p else { return nil }
            let result = ImageDiff.regions(p, options: o.diff)
            diff = result
            drawDifference(before: before, after: after, plan: plan, prepared: p, result: result, options: o, ctx)
        }
        guard let image = ctx.makeImage() else { return nil }
        return CompareResult(image: image, diff: diff)
    }

    // MARK: Layout

    struct Caption { var text: String; var origin: CGPoint }

    struct Plan {
        var canvas: CGSize
        var before: CGRect
        var after: CGRect
        var beforeCaption: Caption?
        var afterCaption: Caption?
    }

    static func layout(before b: CGSize, after a0: CGSize, options o: CompareOptions) -> Plan {
        let s = max(o.scale, 0.25)
        if o.mode.overlays {
            let g = DiffGeometry(before: b, after: a0, alignment: o.diff.alignment)
            return Plan(canvas: g.canvas, before: g.before, after: g.after)
        }
        // Side by side and stacked: each image at its own size (Scale stretches the after image to the before's).
        let a = o.diff.alignment == .scale ? b : a0
        let pad = (padding * s).rounded(), gap = (gap * s).rounded()
        let captionH = o.labels ? (captionLineHeight(o) + captionGap * s).rounded() : 0
        let centred = o.diff.alignment == .center
        if o.mode == .side {
            let rowH = max(b.height, a.height)
            let top = pad + captionH
            let by = top + (centred ? ((rowH - b.height) / 2).rounded(.down) : 0)
            let ay = top + (centred ? ((rowH - a.height) / 2).rounded(.down) : 0)
            let bf = CGRect(x: pad, y: by, width: b.width, height: b.height)
            let af = CGRect(x: pad + b.width + gap, y: ay, width: a.width, height: a.height)
            let canvas = CGSize(width: af.maxX + pad, height: top + rowH + pad)
            return Plan(canvas: canvas, before: bf, after: af,
                        beforeCaption: o.labels ? Caption(text: o.beforeLabel, origin: CGPoint(x: bf.minX, y: by - captionH)) : nil,
                        afterCaption: o.labels ? Caption(text: o.afterLabel, origin: CGPoint(x: af.minX, y: ay - captionH)) : nil)
        }
        let colW = max(b.width, a.width)
        let bx = pad + (centred ? ((colW - b.width) / 2).rounded(.down) : 0)
        let ax = pad + (centred ? ((colW - a.width) / 2).rounded(.down) : 0)
        let bf = CGRect(x: bx, y: pad + captionH, width: b.width, height: b.height)
        let af = CGRect(x: ax, y: bf.maxY + gap + captionH, width: a.width, height: a.height)
        return Plan(canvas: CGSize(width: colW + 2 * pad, height: af.maxY + pad), before: bf, after: af,
                    beforeCaption: o.labels ? Caption(text: o.beforeLabel, origin: CGPoint(x: bx, y: bf.minY - captionH)) : nil,
                    afterCaption: o.labels ? Caption(text: o.afterLabel, origin: CGPoint(x: ax, y: af.minY - captionH)) : nil)
    }

    // MARK: Pieces

    static func backgroundColor(_ b: CompareBackground) -> CGColor? {
        switch b {
        case .light: CGColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        case .dark: CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        case .transparent: nil
        }
    }

    static func ink(_ o: CompareOptions) -> CGColor {
        o.background == .dark ? CGColor(srgbRed: 0.92, green: 0.92, blue: 0.94, alpha: 1) : CGColor(srgbRed: 0.24, green: 0.24, blue: 0.26, alpha: 1)
    }

    static func font(size: CGFloat, weight: CGFloat) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let traits = [kCTFontWeightTrait: weight] as CFDictionary
        let desc = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateWithFontDescriptor(desc, size, nil)
    }

    static func captionLineHeight(_ o: CompareOptions) -> CGFloat {
        let f = font(size: captionSize * o.scale, weight: 0.3)
        return ceil(CTFontGetAscent(f) + CTFontGetDescent(f))
    }

    static func line(_ text: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attrs))
    }

    /// A caption above an image; `origin` is the top-left of its line.
    static func drawCaption(_ text: String, at origin: CGPoint, options o: CompareOptions, _ ctx: CGContext) {
        let f = font(size: captionSize * o.scale, weight: 0.3)
        let l = line(text, font: f, color: ink(o))
        ctx.textPosition = CGPoint(x: origin.x, y: origin.y + CTFontGetAscent(f))
        CTLineDraw(l, ctx)
    }

    /// A one-pixel edge so a white screenshot doesn't melt into a light background.
    static func hairline(_ r: CGRect, _ o: CompareOptions, _ ctx: CGContext) {
        guard o.background != .transparent else { return }
        let edge = o.background == .dark ? CGColor(gray: 1, alpha: 0.12) : CGColor(gray: 0, alpha: 0.1)
        ctx.setStrokeColor(edge)
        ctx.setLineWidth(1)
        ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5))
    }

    /// "Before" and "After" in small dark pills in the top corners, over the picture.
    static func drawPills(_ o: CompareOptions, canvas: CGRect, _ ctx: CGContext) {
        let s = o.scale
        let f = font(size: 12 * s, weight: 0.23)
        let inset = (10 * s).rounded(), padX = (8 * s).rounded(), h = (22 * s).rounded()
        for (text, leading) in [(o.beforeLabel, true), (o.mode == .onion ? "\(o.afterLabel) \(Int((o.opacity * 100).rounded()))%" : o.afterLabel, false)] {
            let l = line(text, font: f, color: CGColor(gray: 1, alpha: 1))
            let tw = ceil(CTLineGetTypographicBounds(l, nil, nil, nil))
            let w = tw + 2 * padX
            guard w + 2 * inset < canvas.width / 2 || leading, h + 2 * inset < canvas.height else { continue }
            let r = CGRect(x: leading ? inset : canvas.width - inset - w, y: inset, width: w, height: h)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
            ctx.fillPath()
            ctx.textPosition = CGPoint(x: r.minX + padX, y: r.midY + (CTFontGetAscent(f) - CTFontGetDescent(f)) / 2)
            CTLineDraw(l, ctx)
        }
    }

    /// The slider's divider: a white line with a soft edge, and a round handle in the middle.
    static func drawDivider(x: CGFloat, height: CGFloat, scale s: CGFloat, _ ctx: CGContext) {
        let lineW = max((2 * s).rounded(), 1)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 4 * s, color: CGColor(gray: 0, alpha: 0.35))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: x - lineW / 2, y: 0, width: lineW, height: height))
        let d = min(32 * s, height * 0.8)
        let knob = CGRect(x: x - d / 2, y: (height - d) / 2, width: d, height: d)
        ctx.fillEllipse(in: knob)
        ctx.restoreGState()
        // ‹ › chevrons, so the handle reads as something to drag.
        ctx.setStrokeColor(CGColor(gray: 0.35, alpha: 1))
        ctx.setLineWidth(max(1.5 * s, 1))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let c = CGPoint(x: knob.midX, y: knob.midY), a = d * 0.12, off = d * 0.16
        for dir in [-1.0, 1.0] as [CGFloat] {
            ctx.move(to: CGPoint(x: c.x + dir * off, y: c.y - a))
            ctx.addLine(to: CGPoint(x: c.x + dir * (off + a), y: c.y))
            ctx.addLine(to: CGPoint(x: c.x + dir * off, y: c.y + a))
        }
        ctx.strokePath()
    }

    /// Unchanged areas greyed and washed out; changed pixels back in their own colour; each region
    /// outlined in blue. The after image is the one shown (what the page looks like now). No tint
    /// on the changed pixels: blue over an orange button reads as brown, a colour neither image had.
    static func drawDifference(before: CGImage, after: CGImage, plan: Plan, prepared: PreparedDiff, result: DiffResult,
                               options o: CompareOptions, _ ctx: CGContext) {
        let canvas = CGRect(origin: .zero, size: plan.canvas)
        let s = o.scale
        // Where the after image doesn't reach (it's smaller), the before shows, so a removed part is still seen.
        if !plan.after.contains(plan.before) { LayoutRenderer.upright(before, in: plan.before, ctx) }
        LayoutRenderer.upright(after, in: plan.after, ctx)
        // Greyscale: a grey fill in Saturation blend keeps luminosity and drops colour.
        ctx.saveGState()
        ctx.setBlendMode(.saturation)
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(canvas)
        ctx.restoreGState()
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.6))
        ctx.fill(canvas)
        guard !result.regions.isEmpty, let mask = maskImage(prepared, threshold: result.options.threshold) else { return }
        // Changed pixels back in colour, through the mask (only inside kept regions, so dropped
        // specks stay grey like the rest).
        ctx.saveGState()
        ctx.beginPath()
        for r in result.regions { ctx.addRect(r.rect) }
        ctx.clip()
        clip(to: mask, in: canvas, ctx)
        if !plan.after.contains(plan.before) { LayoutRenderer.upright(before, in: plan.before, ctx) }
        LayoutRenderer.upright(after, in: plan.after, ctx)
        ctx.restoreGState()
        // Each region outlined a little outside its pixels, so the box never covers what changed.
        let lineW = max((2 * s).rounded(), 1), out = (3 * s).rounded()
        for r in result.regions {
            let box = r.rect.insetBy(dx: -out, dy: -out).intersection(canvas.insetBy(dx: lineW / 2, dy: lineW / 2))
            guard !box.isNull else { continue }
            let radius = min(4 * s, box.width / 2, box.height / 2)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(lineW)
        ctx.strokePath()
    }

    /// The changed pixels as a greyscale image (white: changed), canvas-sized, for clipping.
    static func maskImage(_ p: PreparedDiff, threshold: Int) -> CGImage? {
        let bytes = p.mask(threshold: threshold)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: p.width, height: p.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: p.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Clips a y-down context to a mask image's white, the right way up.
    static func clip(to mask: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.clip(to: CGRect(origin: .zero, size: rect.size), mask: mask)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -rect.minX, y: -rect.maxY)
    }
}
