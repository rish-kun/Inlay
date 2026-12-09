import AppKit

/// One line of text from a small fixed character set (digits, "×", hex), shown through a strip
/// of glyphs rendered once: changing the text only points sublayers at other parts of the
/// strip. The overlay's size label changes on every drag event; a `CATextLayer` re-typesets
/// and re-renders its bitmap each time, which was the largest part of a drag event's cost.
@MainActor
final class GlyphLabel {
    let layer = CALayer()
    /// Height of the line (ascender to descender plus leading), rounded up to whole points.
    let lineHeight: CGFloat
    private(set) var text = ""
    /// The current text's width in points.
    private(set) var width: CGFloat = 0

    private let font: NSFont
    private var color: NSColor
    private let characters: [Character]
    private(set) var scale: CGFloat = 0
    private(set) var strip: GlyphStrip?
    private(set) var cells: [CALayer] = []
    private var shown: [(Character, CGFloat)] = []

    init(characters: String, font: NSFont, color: NSColor) {
        self.font = font
        self.color = color
        self.characters = Array(characters)
        lineHeight = (font.ascender - font.descender + font.leading).rounded(.up)
        layer.actions = Self.noActions
    }

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "contentsRect": NSNull(), "hidden": NSNull(), "sublayers": NSNull(),
    ]

    /// Renders the strip for `scale` (device pixels per point) when it changes. The overlay does
    /// this when it builds its panels, so no text is rendered while the overlay comes up.
    func setScale(_ scale: CGFloat) {
        guard scale > 0, scale != self.scale else { return }
        self.scale = scale
        let s = GlyphStrip(characters: characters, font: font, color: color, scale: scale, lineHeight: lineHeight)
        for c in cells { c.contents = s.image; c.contentsScale = scale }
        shown = Array(repeating: (" ", -1), count: cells.count)
        strip = s
        let t = text
        text = ""
        set(t)
    }

    /// Draws the glyphs in `color` from now on (the strip is rendered again, if one was).
    func setColor(_ color: NSColor) {
        guard color != self.color else { return }
        self.color = color
        let s = scale
        scale = 0
        if s > 0 { setScale(s) }
    }

    /// Shows `text`, left-aligned at x = 0; characters outside the set are skipped.
    func set(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        var x: CGFloat = 0
        var i = 0
        for ch in text {
            guard let strip else { break }
            guard let g = strip.glyphs[ch] else { continue }
            if i == cells.count {
                let c = CALayer()
                c.actions = Self.noActions
                c.contents = strip.image
                c.contentsScale = scale
                layer.addSublayer(c)
                cells.append(c)
                shown.append((" ", -1))
            }
            let cell = cells[i]
            // Glyph cells sit on whole device pixels so the strip is shown 1:1, never resampled.
            let px = (x * scale).rounded() / scale
            if shown[i].0 != ch || shown[i].1 != px {
                if shown[i].0 != ch { cell.contentsRect = g.contentsRect }
                cell.frame = CGRect(x: px, y: 0, width: g.pixelWidth / scale, height: lineHeight)
                cell.isHidden = false
                shown[i] = (ch, px)
            }
            x += g.advance
            i += 1
        }
        for j in i..<cells.count where !cells[j].isHidden {
            cells[j].isHidden = true
            shown[j] = (" ", -1)
        }
        width = x
    }
}

/// The glyphs of a character set side by side in one small bitmap.
struct GlyphStrip {
    struct Glyph {
        var contentsRect: CGRect
        var advance: CGFloat
        var pixelWidth: CGFloat
    }

    let image: CGImage?
    let glyphs: [Character: Glyph]

    init(characters: [Character], font: NSFont, color: NSColor, scale: CGFloat, lineHeight: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true]
        let gap = 2   // pixels between glyphs, so no glyph's edge bleeds into a neighbour
        let lines = characters.map { CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attrs)) }
        let advances = lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }
        let widths = advances.map { Int(($0 * scale).rounded(.up)) }
        let width = widths.reduce(0) { $0 + $1 + gap }, height = Int((lineHeight * scale).rounded(.up))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { image = nil; glyphs = [:]; return }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(color.cgColor)
        ctx.setShouldSmoothFonts(false)
        // The baseline sits where a text layer of this line height puts it: one ascender below the top.
        let baseline = lineHeight - font.ascender
        var map: [Character: Glyph] = [:]
        var x = 0
        for (i, line) in lines.enumerated() {
            ctx.textPosition = CGPoint(x: CGFloat(x) / scale, y: baseline)
            CTLineDraw(line, ctx)
            map[characters[i]] = Glyph(contentsRect: CGRect(x: CGFloat(x) / CGFloat(width), y: 0,
                                                            width: CGFloat(widths[i]) / CGFloat(width), height: 1),
                                       advance: advances[i], pixelWidth: CGFloat(widths[i]))
            x += widths[i] + gap
        }
        image = ctx.makeImage()
        glyphs = map
    }
}
