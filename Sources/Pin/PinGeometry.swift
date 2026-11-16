import CoreGraphics

/// Pure sizing for pin windows.
public enum PinGeometry {
    public static let zoomRange: ClosedRange<CGFloat> = 0.1...4

    public static func clampedZoom(_ z: CGFloat) -> CGFloat { min(max(z, zoomRange.lowerBound), zoomRange.upperBound) }

    /// The pin's size in points: pixels / pixels-per-point × zoom.
    public static func size(imagePixels: CGSize, scale: CGFloat, zoom: CGFloat) -> CGSize {
        CGSize(width: (imagePixels.width / scale * zoom).rounded(), height: (imagePixels.height / scale * zoom).rounded())
    }

    /// A new pin's frame, centred in `visibleFrame` on whole points: a half-point origin on a 1x
    /// screen made the window a point taller than the image.
    public static func centered(_ size: CGSize, in visibleFrame: CGRect) -> CGRect {
        CGRect(x: (visibleFrame.midX - size.width / 2).rounded(), y: (visibleFrame.midY - size.height / 2).rounded(),
               width: size.width, height: size.height)
    }

    /// The frame at `zoom` that keeps `anchor` (a screen point inside `oldFrame`) over the
    /// same spot of the image.
    public static func frame(imagePixels: CGSize, scale: CGFloat, zoom: CGFloat, anchor: CGPoint, oldFrame: CGRect) -> CGRect {
        let size = size(imagePixels: imagePixels, scale: scale, zoom: zoom)
        let fx = oldFrame.width > 0 ? (anchor.x - oldFrame.minX) / oldFrame.width : 0.5
        let fy = oldFrame.height > 0 ? (anchor.y - oldFrame.minY) / oldFrame.height : 0.5
        return CGRect(x: (anchor.x - fx * size.width).rounded(), y: (anchor.y - fy * size.height).rounded(), width: size.width, height: size.height)
    }

    public static func zoomLabel(_ z: CGFloat) -> String { "\(Int((z * 100).rounded()))%" }
}
