import AppKit
import Capture
import Imaging
import SnaplineUI

/// The overlay's layer tree for one display. All updates are cheap re-frames
/// inside a transaction with implicit animations disabled — never full redraws.
@MainActor
final class OverlayLayers {
    let image = CALayer()
    /// The four dim rects, in one layer so the dim can fade in as a whole.
    private let dim = CALayer()
    private let dims = (0..<4).map { _ in CALayer() }
    private let border = CALayer()
    private let handles = (0..<8).map { _ in CALayer() }
    /// Thin lines across the display through the pointer (when turned on): a one-pixel light line
    /// edged by a faint dark one each side, so it reads over light and dark screens alike.
    private let crosshair = (0..<2).map { _ in CALayer() }
    private(set) var crosshairPoint: CGPoint?
    /// The size label: a pill on the toast's surface.
    private let sizeLabel = SLCaptureSurfaceLayer(cornerRadius: OverlayLayers.labelHeight / 2)
    let sizeText = GlyphLabel(characters: "0123456789×", font: OverlayLayers.labelFont, color: SLTheme.label)
    private var dark: Bool?
    let loupe = LoupeLayer()
    /// The all-in-one mode bar (hidden otherwise).
    let bar = ModeBarLayer()
    /// Hold-Z magnification: the frozen image again, 10× about the pointer, over everything else.
    private let zoom = CALayer()
    static let zoomFactor: CGFloat = 10
    private var scale: CGFloat = 1
    /// How the selection is drawn now; restyled only when it changes, not on every drag event.
    private enum Chrome { case none, area, window }
    private var chrome: Chrome?
    /// The size text's width the label was last laid out for.
    private var labelTextWidth: CGFloat = -1

    private static let handleSide: CGFloat = 7
    private static let dimColor = NSColor(white: 0, alpha: 0.35).cgColor
    private static var labelFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .medium) }
    private static let labelHeight: CGFloat = 22
    private static let labelPadding: CGFloat = 10

    /// `scale`: the display's, so the labels' glyphs are rendered now rather than when the overlay comes up.
    init(root: CALayer, scale: CGFloat) {
        image.contentsGravity = .resize
        image.magnificationFilter = .nearest
        root.addSublayer(image)
        dim.actions = Self.noActions
        root.addSublayer(dim)
        for d in dims {
            d.backgroundColor = Self.dimColor
            dim.addSublayer(d)
        }
        for line in crosshair {
            line.backgroundColor = NSColor(white: 0, alpha: 0.28).cgColor
            line.isHidden = true
            line.actions = Self.noActions
            let core = CALayer()
            core.backgroundColor = NSColor(white: 1, alpha: 0.9).cgColor
            core.actions = Self.noActions
            line.addSublayer(core)
            root.addSublayer(line)
        }
        border.borderWidth = 1
        root.addSublayer(border)
        for h in handles {
            h.backgroundColor = NSColor.white.cgColor
            h.borderColor = NSColor(white: 0, alpha: 0.5).cgColor
            h.borderWidth = 0.5
            root.addSublayer(h)
        }
        sizeLabel.body.addSublayer(sizeText.layer)
        sizeLabel.layer.isHidden = true
        root.addSublayer(sizeLabel.layer)
        root.addSublayer(loupe.layer)
        root.addSublayer(bar.layer)
        zoom.contentsGravity = .resize
        zoom.magnificationFilter = .nearest
        zoom.isHidden = true
        root.addSublayer(zoom)
        for l in [image, border, zoom] + dims + handles { l.actions = Self.noActions }
        self.scale = scale
        sizeText.setScale(scale)
        loupe.setScale(scale)
        setAppearance(dark: NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    /// The size pill in the light or dark appearance (re-rendering its glyphs only on a change).
    func setAppearance(dark: Bool) {
        guard dark != self.dark else { return }
        self.dark = dark
        sizeLabel.apply(dark: dark, scale: scale)
        sizeText.setColor(NSColor(cgColor: SLCaptureSurface.resolve(SLTheme.label, dark: dark)) ?? SLTheme.label)
    }

    /// Fades the dim in (when the overlay comes up), on the render server.
    func fadeInDim() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.14
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dim.add(fade, forKey: "fade")
    }

    /// Lines through `p` across `bounds`, or none (nil). Each sits on whole device pixels.
    func setCrosshair(_ p: CGPoint?, bounds: CGRect) {
        crosshairPoint = p
        guard let p else {
            for l in crosshair where !l.isHidden { l.isHidden = true }
            return
        }
        let px = 1 / scale
        let c = OverlayGeometry.crosshairLines(at: p, bounds: bounds, scale: scale)
        crosshair[0].frame = c.vertical.insetBy(dx: -px, dy: 0)
        crosshair[1].frame = c.horizontal.insetBy(dx: 0, dy: -px)
        crosshair[0].sublayers?.first?.frame = CGRect(x: px, y: 0, width: px, height: c.vertical.height)
        crosshair[1].sublayers?.first?.frame = CGRect(x: 0, y: px, width: c.horizontal.width, height: px)
        for l in crosshair where l.isHidden { l.isHidden = false }
    }

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "hidden": NSNull(), "borderColor": NSNull(), "backgroundColor": NSNull(), "contentsRect": NSNull(),
    ]

    func setFrozen(_ img: CGImage?, bounds: CGRect, scale: CGFloat) {
        image.frame = bounds
        image.contents = img
        zoom.frame = bounds
        zoom.contents = img
        if img == nil { zoom.isHidden = true }
        loupe.setImage(img)
        guard img != nil else { return }   // released: keep the scale and glyphs for next time
        if scale != self.scale {
            // The pill's text is placed and its hairline drawn on this scale's device pixels.
            labelTextWidth = -1
            if let dark { sizeLabel.apply(dark: dark, scale: scale) }
        }
        self.scale = scale
        sizeText.setScale(scale)
        loupe.setScale(scale)
    }

    /// Shows the frozen image `zoomFactor`× about `cursor` (local points) over the whole display, or hides it (nil).
    func setZoom(cursor: CGPoint?, bounds: CGRect) {
        guard let cursor else {
            if !zoom.isHidden { zoom.isHidden = true }
            return
        }
        zoom.contentsRect = OverlayGeometry.zoomContentsRect(cursor: cursor, bounds: bounds, factor: Self.zoomFactor)
        if zoom.isHidden { zoom.isHidden = false }
    }

    /// `selection` in local points. `highlight` styles it as a hovered window instead of an area.
    /// The size label goes by the selection's corner nearest `cursor` (bottom right without one),
    /// below the notch band (`safeTop`) and clear of `avoid` (the loupe's frame) where it can.
    func update(bounds: CGRect, selection: CGRect?, pixelSize: CGSize?, highlight: Bool,
                cursor: CGPoint? = nil, safeTop: CGFloat = 0, avoid: CGRect? = nil) {
        // Snapped to device pixels: crisp edges, and exactly the pixels an area capture copies.
        let sel = selection.map { OverlayGeometry.pixelAligned($0, scale: scale) }
        for (layer, r) in zip(dims, OverlayGeometry.dimRects(bounds: bounds, hole: sel)) { layer.frame = r }
        setChrome(sel == nil ? .none : highlight ? .window : .area)
        guard let sel else {
            if !sizeLabel.layer.isHidden { sizeLabel.layer.isHidden = true }
            return
        }
        border.frame = sel

        if !highlight {
            let s = Self.handleSide
            let xs = [sel.minX, sel.midX, sel.maxX], ys = [sel.minY, sel.midY, sel.maxY]
            let points = [(0, 2), (1, 2), (2, 2), (2, 1), (2, 0), (1, 0), (0, 0), (0, 1)].map { CGPoint(x: xs[$0.0], y: ys[$0.1]) }
            for (h, p) in zip(handles, points) {
                h.frame = CGRect(origin: OverlayGeometry.pixelSnapped(CGPoint(x: p.x - s / 2, y: p.y - s / 2), scale: scale),
                                 size: CGSize(width: s, height: s))
            }
        }

        if let px = pixelSize {
            let text = "\(Int(px.width))×\(Int(px.height))"
            sizeText.set(text)
            // Digits are monospaced: the width only changes with the character count.
            var size = sizeLabel.frame.size
            if sizeText.width != labelTextWidth {
                labelTextWidth = sizeText.width
                size = CGSize(width: sizeText.width.rounded(.up) + 2 * Self.labelPadding, height: Self.labelHeight)
                let x = OverlayGeometry.pixelSnapped(CGPoint(x: (size.width - sizeText.width) / 2, y: 0), scale: scale).x
                sizeText.layer.frame = CGRect(x: x, y: ((Self.labelHeight - sizeText.lineHeight) / 2).rounded(),
                                              width: sizeText.width, height: sizeText.lineHeight)
            }
            let frame = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: size, bounds: bounds, safeTop: safeTop,
                                                       cursor: cursor ?? CGPoint(x: sel.maxX, y: sel.minY), avoid: avoid)
            sizeLabel.setFrame(CGRect(origin: OverlayGeometry.pixelSnapped(frame.origin, scale: scale), size: frame.size))
            if sizeLabel.layer.isHidden { sizeLabel.layer.isHidden = false }
        } else if !sizeLabel.layer.isHidden {
            sizeLabel.layer.isHidden = true
        }
    }

    private func setChrome(_ c: Chrome) {
        guard c != chrome else { return }
        chrome = c
        border.isHidden = c == .none
        border.borderWidth = c == .window ? 2 : 1
        // The area's border stays white (the dim outside supplies its contrast); a picked window
        // takes the accent (the system's).
        border.borderColor = (c == .window ? SLTheme.accentOnImage : NSColor.white).cgColor
        border.backgroundColor = c == .window ? SLTheme.accentOnImage.withAlphaComponent(0.14).cgColor : nil
        for h in handles { h.isHidden = c != .area }
    }
}
