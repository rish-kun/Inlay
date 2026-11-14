import AppKit
import Capture
import Imaging

/// The overlay's layer tree for one display. All updates are cheap re-frames
/// inside a transaction with implicit animations disabled — never full redraws.
@MainActor
final class OverlayLayers {
    let image = CALayer()
    private let dims = (0..<4).map { _ in CALayer() }
    private let border = CALayer()
    private let handles = (0..<8).map { _ in CALayer() }
    private let sizeLabel = CATextLayer()
    let loupe = LoupeLayer()

    private static let handleSide: CGFloat = 7
    private static let dimColor = NSColor(white: 0, alpha: 0.35).cgColor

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
        sizeLabel.fontSize = 11
        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.foregroundColor = NSColor.white.cgColor
        sizeLabel.backgroundColor = NSColor(white: 0, alpha: 0.75).cgColor
        sizeLabel.cornerRadius = 4
        sizeLabel.alignmentMode = .center
        root.addSublayer(sizeLabel)
        root.addSublayer(loupe.layer)
        for l in [image, border, sizeLabel] + dims + handles { l.actions = Self.noActions }
    }

    private static let noActions: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "hidden": NSNull(), "string": NSNull(), "borderColor": NSNull(), "backgroundColor": NSNull(),
    ]

    func setFrozen(_ img: CGImage?, bounds: CGRect, scale: CGFloat) {
        image.frame = bounds
        image.contents = img
        sizeLabel.contentsScale = scale
        loupe.setImage(img, scale: scale)
    }

    /// `selection` in local points. `highlight` styles it as a hovered window instead of an area.
    func update(bounds: CGRect, selection: CGRect?, pixelSize: CGSize?, highlight: Bool) {
        for (layer, r) in zip(dims, OverlayGeometry.dimRects(bounds: bounds, hole: selection)) { layer.frame = r }
        guard let sel = selection else {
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
            h.frame = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
        }

        if let px = pixelSize {
            let text = "\(Int(px.width))×\(Int(px.height))"
            sizeLabel.string = text
            let width = CGFloat(text.count) * 7 + 12
            sizeLabel.frame = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: CGSize(width: width, height: 16), bounds: bounds)
            sizeLabel.isHidden = false
        } else {
            sizeLabel.isHidden = true
        }
    }
}
