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

    // MARK: Opacity

    /// 10% is the floor: below it a pin is all but invisible, and one that is also click-through
    /// could be forgotten on screen.
    public static let opacityRange: ClosedRange<CGFloat> = 0.1...1

    /// Clamped to the range and snapped to a whole percent, so values read back exactly as shown.
    public static func clampedOpacity(_ o: CGFloat) -> CGFloat {
        guard o.isFinite else { return 1 }
        return (min(max(o, opacityRange.lowerBound), opacityRange.upperBound) * 100).rounded() / 100
    }

    /// The number row, as in design tools: 1 is 10%, 9 is 90%, 0 is 100%.
    public static func opacity(forDigit c: Character) -> CGFloat? {
        guard let d = c.wholeNumberValue, c.isASCII else { return nil }
        return d == 0 ? 1 : CGFloat(d) / 10
    }

    /// ⌥-scroll: a wheel notch (`precise` false, delta about ±1) moves 5%; a trackpad's point
    /// deltas move half a percent per point, so a short swipe covers about a third of the range.
    public static func opacity(_ current: CGFloat, scrolledBy delta: CGFloat, precise: Bool) -> CGFloat {
        clampedOpacity(current + delta * (precise ? 0.005 : 0.05))
    }

    public static func opacityLabel(_ o: CGFloat) -> String { "Opacity \(Int((clampedOpacity(o) * 100).rounded()))%" }

    // MARK: Nudge

    public enum Direction: Sendable { case left, right, up, down }

    /// The origin moved one point (ten with Shift). AppKit coordinates, so up is +y.
    public static func nudged(_ origin: CGPoint, _ d: Direction, shift: Bool) -> CGPoint {
        let step: CGFloat = shift ? 10 : 1
        switch d {
        case .left: return CGPoint(x: origin.x - step, y: origin.y)
        case .right: return CGPoint(x: origin.x + step, y: origin.y)
        case .up: return CGPoint(x: origin.x, y: origin.y + step)
        case .down: return CGPoint(x: origin.x, y: origin.y - step)
        }
    }

    /// The arrow key `keyCode` (kVK_*Arrow) as a direction.
    public static func direction(keyCode: UInt16) -> Direction? {
        switch keyCode {
        case 123: .left
        case 124: .right
        case 126: .up
        case 125: .down
        default: nil
        }
    }

    // MARK: Screen coordinates

    /// AppKit's global frame (origin bottom-left of the main display, y up) to the CLI's global
    /// points (origin top-left of the main display, y down), and back: the flip is its own inverse.
    public static func flipped(_ r: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }
}
