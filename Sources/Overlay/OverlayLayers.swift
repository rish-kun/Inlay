import AppKit
import Capture
import Imaging
import SnaplineUI

/// The overlay's layer tree for one display. All updates are cheap re-frames
/// inside a transaction with implicit animations disabled — never full redraws.
@MainActor
final class OverlayLayers {
    let image = CALayer()
    private let dims = (0..<4).map { _ in CALayer() }
    private let border = CALayer()
    private let handles = (0..<8).map { _ in CALayer() }
    private let sizeLabel = CALayer()
    let sizeText = GlyphLabel(characters: "0123456789×", font: OverlayLayers.labelFont, color: SLTheme.hudText)
    let loupe = LoupeLayer()
    private var scale: CGFloat = 1
    /// How the selection is drawn now; restyled only when it changes, not on every drag event.
    private enum Chrome { case none, area, window }
    private var chrome: Chrome?
    /// The size text's width the label was last laid out for.
    private var labelTextWidth: CGFloat = -1

    private static let handleSide: CGFloat = 7
    private static let dimColor = NSColor(white: 0, alpha: 0.35).cgColor
    private static let labelFont = SLTheme.infoFont
    private static let labelHeight: CGFloat = 18

    /// `scale`: the display's, so the labels' glyphs are rendered now rather than when the overlay comes up.
    init(root: CALayer, scale: CGFloat) {
        image.contentsGravity = .resize
        image.magnificationFilter = .nearest
        root.addSublayer(image)
        for d in dims {
            d.backgroundColor = Self.dimColor
            root.addSublayer(d)
        }
        border.borderWidth = 1
        root.addSublayer(border)
        for h in handles {
            h.backgroundColor = NSColor.white.cgColor
            h.borderColor = NSColor(white: 0, alpha: 0.5).cgColor
            h.borderWidth = 0.5
            root.addSublayer(h)
        }
        sizeLabel.backgroundColor = SLTheme.hudBackground.cgColor
        sizeLabel.cornerRadius = 4
        // A faint rim, as on the loupe, keeps the dark label distinct over dark content.
        sizeLabel.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        sizeLabel.borderWidth = 0.5
        sizeLabel.addSublayer(sizeText.layer)
        root.addSublayer(sizeLabel)
        root.addSublayer(loupe.layer)
        for l in [image, border, sizeLabel] + dims + handles { l.actions = Self.noActions }
        self.scale = scale
        sizeText.setScale(scale)
        loupe.setScale(scale)
    }

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "hidden": NSNull(), "borderColor": NSNull(), "backgroundColor": NSNull(),
    ]

    func setFrozen(_ img: CGImage?, bounds: CGRect, scale: CGFloat) {
        image.frame = bounds
        image.contents = img
        loupe.setImage(img)
        guard img != nil else { return }   // released: keep the scale and glyphs for next time
        self.scale = scale
        sizeText.setScale(scale)
        loupe.setScale(scale)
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
            if !sizeLabel.isHidden { sizeLabel.isHidden = true }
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
            if sizeText.width != labelTextWidth {
                labelTextWidth = sizeText.width
                let labelWidth = sizeText.width.rounded(.up) + 12
                sizeLabel.bounds.size = CGSize(width: labelWidth, height: Self.labelHeight)
                let x = OverlayGeometry.pixelSnapped(CGPoint(x: (labelWidth - sizeText.width) / 2, y: 0), scale: scale).x
                sizeText.layer.frame = CGRect(x: x, y: ((Self.labelHeight - sizeText.lineHeight) / 2).rounded(),
                                              width: sizeText.width, height: sizeText.lineHeight)
            }
            let frame = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: sizeLabel.bounds.size, bounds: bounds, safeTop: safeTop,
                                                       cursor: cursor ?? CGPoint(x: sel.maxX, y: sel.minY), avoid: avoid)
            sizeLabel.frame = CGRect(origin: OverlayGeometry.pixelSnapped(frame.origin, scale: scale), size: frame.size)
            if sizeLabel.isHidden { sizeLabel.isHidden = false }
        } else if !sizeLabel.isHidden {
            sizeLabel.isHidden = true
        }
    }

    private func setChrome(_ c: Chrome) {
        guard c != chrome else { return }
        chrome = c
        border.isHidden = c == .none
        border.borderWidth = c == .window ? 2 : 1
        border.borderColor = (c == .window ? NSColor.systemBlue : NSColor.white).cgColor
        border.backgroundColor = c == .window ? NSColor.systemBlue.withAlphaComponent(0.15).cgColor : nil
        for h in handles { h.isHidden = c != .area }
    }
}
