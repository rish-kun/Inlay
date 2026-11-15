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
    private let sizeText = CATextLayer()
    let loupe = LoupeLayer()
    private var scale: CGFloat = 1

    private static let handleSide: CGFloat = 7
    private static let dimColor = NSColor(white: 0, alpha: 0.35).cgColor
    private static let labelFont = SLTheme.infoFont
    private static let labelHeight: CGFloat = 18

    init(root: CALayer) {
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
        sizeText.font = Self.labelFont
        sizeText.fontSize = Self.labelFont.pointSize
        sizeText.foregroundColor = SLTheme.hudText.cgColor
        sizeText.alignmentMode = .center
        sizeLabel.addSublayer(sizeText)
        root.addSublayer(sizeLabel)
        root.addSublayer(loupe.layer)
        for l in [image, border, sizeLabel, sizeText] + dims + handles { l.actions = Self.noActions }
    }

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "hidden": NSNull(), "string": NSNull(), "borderColor": NSNull(), "backgroundColor": NSNull(),
    ]

    func setFrozen(_ img: CGImage?, bounds: CGRect, scale: CGFloat) {
        image.frame = bounds
        image.contents = img
        self.scale = scale
        sizeText.contentsScale = scale
        loupe.setImage(img, scale: scale)
    }

    /// `selection` in local points. `highlight` styles it as a hovered window instead of an area.
    func update(bounds: CGRect, selection: CGRect?, pixelSize: CGSize?, highlight: Bool) {
        // Snapped to device pixels: crisp edges, and exactly the pixels an area capture copies.
        let sel = selection.map { OverlayGeometry.pixelAligned($0, scale: scale) }
        for (layer, r) in zip(dims, OverlayGeometry.dimRects(bounds: bounds, hole: sel)) { layer.frame = r }
        guard let sel else {
            border.isHidden = true
            sizeLabel.isHidden = true
            handles.forEach { $0.isHidden = true }
            return
        }
        border.isHidden = false
        border.frame = sel
        border.borderWidth = highlight ? 2 : 1
        border.borderColor = (highlight ? NSColor.systemBlue : NSColor.white).cgColor
        border.backgroundColor = highlight ? NSColor.systemBlue.withAlphaComponent(0.15).cgColor : nil

        let s = Self.handleSide
        let xs = [sel.minX, sel.midX, sel.maxX], ys = [sel.minY, sel.midY, sel.maxY]
        let points = [(0, 2), (1, 2), (2, 2), (2, 1), (2, 0), (1, 0), (0, 0), (0, 1)].map { CGPoint(x: xs[$0.0], y: ys[$0.1]) }
        for (h, p) in zip(handles, points) {
            h.isHidden = highlight
            h.frame = CGRect(origin: OverlayGeometry.pixelSnapped(CGPoint(x: p.x - s / 2, y: p.y - s / 2), scale: scale), size: CGSize(width: s, height: s))
        }

        if let px = pixelSize {
            let text = "\(Int(px.width))×\(Int(px.height))"
            let old = sizeText.string as? String
            if old != text { sizeText.string = text }
            // Digits are monospaced: the width only changes with the character count.
            if old?.count != text.count {
                let textWidth = (text as NSString).size(withAttributes: [.font: Self.labelFont]).width.rounded(.up)
                sizeLabel.bounds.size = CGSize(width: textWidth + 12, height: Self.labelHeight)
                let lineHeight = (Self.labelFont.ascender - Self.labelFont.descender + Self.labelFont.leading).rounded(.up)
                sizeText.frame = CGRect(x: 0, y: ((Self.labelHeight - lineHeight) / 2).rounded(), width: textWidth + 12, height: lineHeight)
            }
            let frame = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: sizeLabel.bounds.size, bounds: bounds)
            sizeLabel.frame = CGRect(origin: OverlayGeometry.pixelSnapped(frame.origin, scale: scale), size: frame.size)
            sizeLabel.isHidden = false
        } else {
            sizeLabel.isHidden = true
        }
    }
}
