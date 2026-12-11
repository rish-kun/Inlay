import CoreGraphics
import Foundation

// A guide out of the app: one tall image, a Markdown folder (guide.md and its pictures), or a PDF
// (one step per page, or steps flowing down the pages). Pure drawing; no app state.
//
// The look follows a well-set help article: a bold title, then each step as a numbered badge and
// its caption over the screenshot, the screenshots on cards of one width so the page reads as a
// column, with generous room between steps.

public enum GuideExporter {
    public struct Step: @unchecked Sendable {
        public var image: CGImage
        /// Pixels per point.
        public var scale: CGFloat
        public var caption: String
        public init(image: CGImage, scale: CGFloat, caption: String) {
            self.image = image
            self.scale = max(scale, 1)
            self.caption = caption
        }
        var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
    }

    public enum PDFLayout: String, Sendable, CaseIterable {
        /// Each step on a page of its own (the title on the first).
        case pages
        /// Steps one after another, a step moving to the next page when it doesn't fit.
        case flow
    }

    /// What surrounds the tall image: nothing (a white page), or a backdrop drawn by the caller
    /// behind a white sheet that holds the guide.
    public struct ImageOptions: Sendable {
        public var accent: CGColor
        /// Draws the background into a y-down context the given size (pixels); nil: a plain page.
        public var backdrop: (@Sendable (CGContext, CGSize) -> Void)?
        /// The most pixels the image may have (it is drawn at a lower scale past this).
        public var maxPixels: CGFloat
        public init(accent: CGColor = GuideExporter.blue, backdrop: (@Sendable (CGContext, CGSize) -> Void)? = nil, maxPixels: CGFloat = 120_000_000) {
            self.accent = accent
            self.backdrop = backdrop
            self.maxPixels = maxPixels
        }
    }

    /// The system blue the numbered badges use.
    public static let blue = PublishColor.hex(0x0A72EF)
    static let ink = PublishColor.hex(0x1D1D1F)
    static let secondaryInk = PublishColor.hex(0x6E6E73)

    // MARK: Metrics (points)

    static let margin: CGFloat = 64
    static let minContent: CGFloat = 560, maxContent: CGFloat = 960
    static let titleSize: CGFloat = 34, subtitleSize: CGFloat = 14
    static let captionSize: CGFloat = 17, captionLeading: CGFloat = 1.4
    static let badge: CGFloat = 28
    static let headerToCard: CGFloat = 16, stepGap: CGFloat = 52, titleGap: CGFloat = 44
    static let cardRadius: CGFloat = 10
    /// A screenshot narrower than this share of the column is shown at its own size on a tinted
    /// card, not blown up: a menu or a button scaled to a page's width reads as a mistake.
    static let smallShare: CGFloat = 0.6
    static let smallPad: CGFloat = 32
    /// The backdrop's room round the sheet.
    static let backdropPad: CGFloat = 72

    /// The column width: the widest screenshot, within reason.
    static func contentWidth(_ steps: [Step]) -> CGFloat {
        min(max(steps.map(\.pointSize.width).max() ?? minContent, minContent), maxContent)
    }

    static func title(_ s: String, align: PublishText.Align = .left) -> PublishText {
        PublishText(s, size: titleSize, weight: .bold, color: ink, align: align, leading: 1.18, tracking: -0.012)
    }

    static func subtitle(_ count: Int) -> PublishText {
        PublishText(count == 1 ? "1 step" : "\(count) steps", size: subtitleSize, weight: .medium, color: secondaryInk)
    }

    static func caption(_ s: String) -> PublishText {
        PublishText(s, size: captionSize, weight: .medium, color: ink, leading: captionLeading)
    }

    /// The screenshot's size on a card of width `w` (and the card's height).
    static func card(_ step: Step, width w: CGFloat, maxHeight: CGFloat = .infinity) -> (card: CGSize, image: CGSize) {
        let p = step.pointSize
        if p.width < w * smallShare {
            var size = p
            let room = maxHeight - 2 * smallPad
            if size.height > room, room > 0 { size = CGSize(width: size.width * room / size.height, height: room) }
            return (CGSize(width: w, height: size.height + 2 * smallPad), size)
        }
        var size = CGSize(width: w, height: p.height * w / max(p.width, 1))
        if size.height > maxHeight { size = CGSize(width: size.width * maxHeight / size.height, height: maxHeight) }
        return (CGSize(width: w, height: size.height), size)
    }

    /// The badge and caption row's height.
    static func headerHeight(_ caption: String, width: CGFloat) -> CGFloat {
        max(badge, Self.caption(caption).height(width: width - badge - 12))
    }

    // MARK: Tall image

    /// Where everything goes in the tall image, in points.
    struct TallLayout {
        var size: CGSize
        var sheet: CGRect
        var titleRect: CGRect
        var subtitleRect: CGRect
        var steps: [(badge: CGRect, caption: CGRect, card: CGRect, image: CGRect)]
    }

    static func tallLayout(title: String, steps: [Step], backdrop: Bool) -> TallLayout {
        let w = contentWidth(steps)
        let outer = backdrop ? backdropPad : 0
        let left = outer + margin
        var y = outer + margin
        let titleH = Self.title(title).height(width: w)
        let titleRect = CGRect(x: left, y: y, width: w, height: titleH)
        y += titleH + 6
        let subtitleRect = CGRect(x: left, y: y, width: w, height: subtitleSize * 1.3)
        y += subtitleRect.height + titleGap
        var placed: [(CGRect, CGRect, CGRect, CGRect)] = []
        for (i, s) in steps.enumerated() {
            if i > 0 { y += stepGap }
            let headH = headerHeight(s.caption, width: w)
            let capH = caption(s.caption).height(width: w - badge - 12)
            // The badge sits on the caption's first line; a one-line caption centres on the badge.
            let badgeRect = CGRect(x: left, y: y + max(0, (min(headH, captionSize * captionLeading) - badge) / 2), width: badge, height: badge)
            let capRect = CGRect(x: left + badge + 12, y: y + (capH < badge ? (badge - capH) / 2 : 0), width: w - badge - 12, height: max(capH, 1))
            y += headH + headerToCard
            let c = card(s, width: w)
            let cardRect = CGRect(x: left, y: y, width: w, height: c.card.height)
            let imageRect = CGRect(x: left + (w - c.image.width) / 2, y: y + (c.card.height - c.image.height) / 2,
                                   width: c.image.width, height: c.image.height)
            placed.append((badgeRect, capRect, cardRect, imageRect))
            y += c.card.height
        }
        y += margin
        let sheet = CGRect(x: outer, y: outer, width: w + 2 * margin, height: y - outer)
        return TallLayout(size: CGSize(width: sheet.maxX + outer, height: y + outer), sheet: sheet, titleRect: titleRect,
                          subtitleRect: subtitleRect, steps: placed.map { (badge: $0.0, caption: $0.1, card: $0.2, image: $0.3) })
    }

    /// One tall picture of the whole guide, at the screenshots' own sharpness (their largest pixels
    /// per point), lower only past `maxPixels`. Nil for no steps.
    public static func tallImage(title: String, steps: [Step], options: ImageOptions = ImageOptions()) -> CGImage? {
        guard !steps.isEmpty else { return nil }
        let layout = tallLayout(title: title, steps: steps, backdrop: options.backdrop != nil)
        var k = steps.map(\.scale).max() ?? 1
        let area = layout.size.width * layout.size.height
        if area * k * k > options.maxPixels { k = max(0.25, sqrt(options.maxPixels / area)) }
        // Image formats and viewers cope badly past 32k pixels on a side.
        k = min(k, 32_000 / layout.size.height)
        let w = Int((layout.size.width * k).rounded()), h = Int((layout.size.height * k).rounded())
        guard let ctx = PublishColor.bitmap(w, h, opaque: true) else { return nil }
        if let backdrop = options.backdrop {
            ctx.saveGState()
            backdrop(ctx, CGSize(width: w, height: h))
            ctx.restoreGState()
        }
        ctx.scaleBy(x: k, y: k)
        drawSheet(layout, backdrop: options.backdrop != nil, ctx: ctx)
        drawHeader(title: title, count: steps.count, title: layout.titleRect, subtitle: layout.subtitleRect, ctx: ctx)
        for (i, s) in steps.enumerated() {
            let p = layout.steps[i]
            drawStepHeader(i + 1, caption: s.caption, badge: p.badge, caption: p.caption, accent: options.accent, ctx: ctx)
            drawCard(s, card: p.card, image: p.image, ctx: ctx)
        }
        return ctx.makeImage()
    }

    static func drawSheet(_ l: TallLayout, backdrop: Bool, ctx: CGContext) {
        ctx.saveGState()
        if backdrop {
            let path = CGPath(roundedRect: l.sheet, cornerWidth: 18, cornerHeight: 18, transform: nil)
            ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 48, color: CGColor(gray: 0, alpha: 0.22))
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillPath()
        } else {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: l.size))
        }
        ctx.restoreGState()
    }

    static func drawHeader(title: String, count: Int, title titleRect: CGRect, subtitle: CGRect, ctx: CGContext) {
        Self.title(title).draw(in: titleRect, ctx: ctx)
        Self.subtitle(count).draw(in: subtitle, ctx: ctx)
    }

    static func drawStepHeader(_ n: Int, caption: String, badge: CGRect, caption capRect: CGRect, accent: CGColor, ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(accent)
        ctx.fillEllipse(in: badge)
        ctx.restoreGState()
        let num = PublishText("\(n)", size: n > 99 ? 11 : 14, weight: .semibold, color: CGColor(gray: 1, alpha: 1), align: .center, leading: 1)
        num.draw(in: CGRect(x: badge.minX, y: badge.midY - num.size * 0.52, width: badge.width, height: num.size * 1.1), ctx: ctx)
        Self.caption(caption).draw(in: capRect, ctx: ctx)
    }

    /// The card: a hairline-edged rounded rectangle with a soft shadow; the screenshot fills it,
    /// or sits at its own size on a light tint when it's small.
    static func drawCard(_ s: Step, card: CGRect, image: CGRect, ctx: CGContext) {
        let path = CGPath(roundedRect: card, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 18, color: CGColor(gray: 0, alpha: 0.10))
        ctx.addPath(path)
        ctx.setFillColor(PublishColor.hex(0xF5F5F7))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        PublishColor.drawUpright(s.image, in: image, ctx: ctx)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 0.25, dy: 0.25), cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.10))
        ctx.setLineWidth(0.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: PDF

    /// US Letter where the locale measures in inches, else A4 (points).
    public static var defaultPageSize: CGSize {
        Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// The guide as a PDF: text stays text (searchable, sharp), screenshots keep their pixels.
    public static func pdf(title: String, steps: [Step], layout: PDFLayout, pageSize: CGSize = defaultPageSize,
                           accent: CGColor = blue) -> Data? {
        guard !steps.isEmpty else { return nil }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Inlay"] as CFDictionary)
        else { return nil }
        // Smaller type than the image: a printed page is held closer than a screen.
        let m: CGFloat = 54
        let w = pageSize.width - 2 * m
        var y = m
        func begin() {
            ctx.beginPDFPage(nil)
            ctx.translateBy(x: 0, y: pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
            y = m
        }
        func end() { ctx.endPDFPage() }

        begin()
        let titleH = Self.title(title).height(width: w)
        drawHeader(title: title, count: steps.count, title: CGRect(x: m, y: y, width: w, height: titleH),
                   subtitle: CGRect(x: m, y: y + titleH + 6, width: w, height: subtitleSize * 1.3), ctx: ctx)
        y += titleH + 6 + subtitleSize * 1.3 + 32
        for (i, s) in steps.enumerated() {
            let headH = headerHeight(s.caption, width: w)
            let bottom = pageSize.height - m
            // The most a screenshot may take: a whole page under its header.
            let fullRoom = bottom - m - headH - headerToCard
            var c = card(s, width: w, maxHeight: fullRoom)
            let need = headH + headerToCard + c.card.height
            switch layout {
            case .pages:
                if i > 0 { end(); begin() }
                // On the title's page, the screenshot shares the page with the title.
                c = card(s, width: w, maxHeight: bottom - y - headH - headerToCard)
            case .flow:
                if i > 0 { y += 36 }
                if y + need > bottom, y > m { end(); begin() }
            }
            let capH = caption(s.caption).height(width: w - badge - 12)
            let badgeRect = CGRect(x: m, y: y + max(0, (min(headH, captionSize * captionLeading) - badge) / 2), width: badge, height: badge)
            let capRect = CGRect(x: m + badge + 12, y: y + (capH < badge ? (badge - capH) / 2 : 0), width: w - badge - 12, height: max(capH, 1))
            drawStepHeader(i + 1, caption: s.caption, badge: badgeRect, caption: capRect, accent: accent, ctx: ctx)
            y += headH + headerToCard
            let cardRect = CGRect(x: m + (w - c.card.width) / 2, y: y, width: c.card.width, height: c.card.height)
            let imageRect = CGRect(x: cardRect.minX + (c.card.width - c.image.width) / 2, y: y + (c.card.height - c.image.height) / 2,
                                   width: c.image.width, height: c.image.height)
            drawCard(s, card: cardRect, image: imageRect, ctx: ctx)
            y += c.card.height
        }
        end()
        ctx.closePDF()
        return data as Data
    }

    // MARK: Markdown

    /// `guide.md` for steps whose pictures are `images/step-01.png` and on.
    public static func markdown(title: String, captions: [String]) -> String {
        var lines = ["# \(title)", ""]
        for (i, c) in captions.enumerated() {
            let n = i + 1
            let text = c.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("## Step \(n)")
            lines.append("")
            if !text.isEmpty { lines += [text, ""] }
            let alt = text.isEmpty ? "Step \(n)" : text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "]", with: ")")
            lines += ["![\(alt)](\(imageName(n)))", ""]
        }
        return lines.joined(separator: "\n")
    }

    /// `images/step-01.png`: zero-padded so the files sort in step order.
    public static func imageName(_ n: Int) -> String { String(format: "images/step-%02d.png", n) }
}
