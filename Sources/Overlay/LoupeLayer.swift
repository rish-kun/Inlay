import AppKit
import Imaging
import SnaplineUI

/// Pixel magnifier: shows the frozen image itself through `contentsRect`, so a mouse
/// move only changes a rect — nothing is cropped or copied per move.
@MainActor
final class LoupeLayer {
    let layer = CALayer()
    static let zoomSide: CGFloat = 120
    static let labelHeight: CGFloat = 20
    static var size: CGSize { CGSize(width: zoomSide, height: zoomSide + labelHeight) }

    private let zoom = CALayer()
    private let centerBox = CALayer()
    private let centerRing = CALayer()
    private let label = CATextLayer()
    private var imageSize: CGSize = .zero

    init() {
        layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "frame": NSNull()]
        layer.bounds = CGRect(origin: .zero, size: Self.size)
        layer.backgroundColor = SLTheme.hudBackground.cgColor
        layer.cornerRadius = 8
        layer.masksToBounds = true
        layer.borderColor = NSColor(white: 1, alpha: 0.6).cgColor
        layer.borderWidth = 1

        zoom.frame = CGRect(x: 0, y: Self.labelHeight, width: Self.zoomSide, height: Self.zoomSide)
        zoom.magnificationFilter = .nearest
        zoom.actions = ["contentsRect": NSNull(), "contents": NSNull()]
        layer.addSublayer(zoom)

        // The centre pixel's box: white inside a dark ring, visible on light and dark pixels alike.
        let cell = Self.zoomSide / 15
        centerBox.frame = CGRect(x: 7 * cell, y: Self.labelHeight + 7 * cell, width: cell, height: cell)
        centerBox.borderColor = NSColor.white.cgColor
        centerBox.borderWidth = 1
        centerRing.frame = centerBox.frame.insetBy(dx: -1, dy: -1)
        centerRing.borderColor = NSColor(white: 0, alpha: 0.6).cgColor
        centerRing.borderWidth = 1
        layer.addSublayer(centerRing)
        layer.addSublayer(centerBox)

        label.frame = CGRect(x: 0, y: 3, width: Self.zoomSide, height: 14)
        label.fontSize = 11
        label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        label.alignmentMode = .center
        label.foregroundColor = SLTheme.hudText.cgColor
        label.actions = ["string": NSNull()]
        layer.addSublayer(label)
    }

    var isHidden: Bool {
        get { layer.isHidden }
        set { layer.isHidden = newValue }
    }

    var frame: CGRect {
        get { layer.frame }
        set { layer.frame = newValue }
    }

    func setImage(_ image: CGImage?, scale: CGFloat) {
        zoom.contents = image
        imageSize = image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        label.contentsScale = scale
    }

    /// `pixel` is the cursor position in top-left image pixels.
    func show(pixel: CGPoint, hex: String) {
        guard imageSize != .zero else { return }
        zoom.contentsRect = OverlayGeometry.loupeContentsRect(cursorPixel: pixel, imageSize: imageSize)
        if label.string as? String != hex { label.string = hex }   // re-renders the text only when it changes
    }
}
