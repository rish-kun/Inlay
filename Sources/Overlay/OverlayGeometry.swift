import CoreGraphics

/// Pure layout maths for the selection overlay (display-local points, bottom-left origin).
enum OverlayGeometry {
    /// Top, bottom, left and right dim rects around `hole`. Without a hole the first covers everything.
    static func dimRects(bounds b: CGRect, hole: CGRect?) -> [CGRect] {
        guard let h = hole?.intersection(b), !h.isNull else { return [b, .zero, .zero, .zero] }
        return [
            CGRect(x: b.minX, y: h.maxY, width: b.width, height: b.maxY - h.maxY),
            CGRect(x: b.minX, y: b.minY, width: b.width, height: h.minY - b.minY),
            CGRect(x: b.minX, y: h.minY, width: h.minX - b.minX, height: h.height),
            CGRect(x: h.maxX, y: h.minY, width: b.maxX - h.maxX, height: h.height),
        ]
    }

    static let loupeOffset: CGFloat = 20

    /// Below-right of the cursor; flips left/up near edges and stays under the notch band.
    static func loupeFrame(cursor c: CGPoint, size: CGSize, bounds b: CGRect, safeTop: CGFloat) -> CGRect {
        var x = c.x + loupeOffset
        if x + size.width > b.maxX { x = c.x - loupeOffset - size.width }
        var y = c.y - loupeOffset - size.height
        if y < b.minY { y = c.y + loupeOffset }
        let top = b.maxY - safeTop
        if y + size.height > top { y = top - size.height }
        return CGRect(x: max(b.minX, x), y: max(b.minY, y), width: size.width, height: size.height)
    }

    /// The loupe's `contentsRect` (unit space, bottom-left origin) for a `window`×`window`
    /// pixel neighbourhood centred on `cursorPixel` (top-left pixel coordinates).
    static func loupeContentsRect(cursorPixel p: CGPoint, imageSize s: CGSize, window: Int = 15) -> CGRect {
        let w = CGFloat(window), half = CGFloat(window / 2)
        let left = p.x.rounded(.down) - half
        let top = p.y.rounded(.down) - half
        return CGRect(x: left / s.width, y: 1 - (top + w) / s.height, width: w / s.width, height: w / s.height)
    }

    /// Just below the selection's bottom-right corner; inside the selection when there's no room below.
    static func sizeLabelFrame(selection sel: CGRect, labelSize s: CGSize, bounds b: CGRect) -> CGRect {
        let gap: CGFloat = 4
        let x = min(max(sel.maxX - s.width, b.minX), b.maxX - s.width)
        var y = sel.minY - s.height - gap
        if y < b.minY { y = sel.minY + gap }
        return CGRect(x: x, y: y, width: s.width, height: s.height)
    }

    /// `r` grown outward to whole device pixels at `scale`: the same pixels `ScreenGeometry.pixelRect` copies.
    static func pixelAligned(_ r: CGRect, scale s: CGFloat) -> CGRect {
        let minX = (r.minX * s).rounded(.down) / s, minY = (r.minY * s).rounded(.down) / s
        let maxX = (r.maxX * s).rounded(.up) / s, maxY = (r.maxY * s).rounded(.up) / s
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// `p` moved to the nearest device-pixel corner at `scale`.
    static func pixelSnapped(_ p: CGPoint, scale s: CGFloat) -> CGPoint {
        CGPoint(x: (p.x * s).rounded() / s, y: (p.y * s).rounded() / s)
    }
}
