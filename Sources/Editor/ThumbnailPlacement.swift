import CoreGraphics

/// Where the post-capture card goes, in AppKit screen coordinates (y up).
public enum ThumbnailPlacement {
    /// Space between the pointer's hot spot and the card.
    static let gap: CGFloat = 10
    /// How far the arrow cursor reaches right of and below its hot spot, cleared when the card sits there.
    static let arrowReach: CGFloat = 26
    /// Kept clear inside the screen's visible frame.
    static let margin: CGFloat = 8

    /// The card's origin for a selection that ended at `point`. The card sits above and to the
    /// left of the pointer, the side the arrow cursor doesn't cover; it flips right or below where
    /// the screen runs out, and always stays inside `visibleFrame`.
    public static func origin(at point: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGPoint {
        let area = visibleFrame.insetBy(dx: margin, dy: margin)
        var y = point.y + gap
        let below = y + size.height > area.maxY
        if below { y = point.y - arrowReach - size.height }
        var x = point.x - gap - size.width
        if x < area.minX { x = point.x + (below ? arrowReach : gap) }
        return CGPoint(x: max(area.minX, min(x, area.maxX - size.width)),
                       y: max(area.minY, min(y, area.maxY - size.height)))
    }

    /// Bottom-right of the screen, for captures that don't end at a selection (full screen, window, scroll).
    public static func corner(size: CGSize, visibleFrame: CGRect) -> CGPoint {
        CGPoint(x: visibleFrame.maxX - size.width - 16, y: visibleFrame.minY + 16)
    }
}
