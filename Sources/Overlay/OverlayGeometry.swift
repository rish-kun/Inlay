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

    /// The x (and y) of the lines between the loupe's zoomed pixels: `cells` across `side` points,
    /// each line one device pixel wide and centred on one, so it is drawn crisp.
    static func loupeGridLines(side: CGFloat, cells: Int, scale s: CGFloat) -> [CGFloat] {
        (1..<cells).map { (CGFloat($0) * side / CGFloat(cells) * s).rounded(.down) / s + 0.5 / s }
    }

    /// At the selection's corner nearest `cursor` (the one being dragged), so it reads beside the
    /// pointer: just outside the selection along its edge, else diagonally off the corner, else
    /// inside the corner. It never leaves `bounds` or reaches into the notch band (`safeTop`), and
    /// takes the first such place clear of `avoid` (the loupe) when there is one.
    static func sizeLabelFrame(selection sel: CGRect, labelSize s: CGSize, bounds full: CGRect, safeTop: CGFloat = 0,
                               cursor c: CGPoint, avoid: CGRect? = nil) -> CGRect {
        let gap: CGFloat = 4
        let b = CGRect(x: full.minX, y: full.minY, width: full.width, height: max(s.height, full.height - safeTop))
        let right = abs(c.x - sel.maxX) <= abs(c.x - sel.minX)
        let top = abs(c.y - sel.maxY) < abs(c.y - sel.minY)
        let along = right ? sel.maxX - s.width : sel.minX              // under/over the edge, flush with the corner
        let beside = right ? sel.maxX + gap : sel.minX - gap - s.width  // diagonally off the corner
        let outside = top ? sel.maxY + gap : sel.minY - gap - s.height
        let inside = top ? sel.maxY - gap - s.height : sel.minY + gap
        let places = [(along, outside), (beside, outside), (along, inside), (beside, inside)]
            .map { CGRect(origin: CGPoint(x: $0.0, y: $0.1), size: s) }
        let fits = places.filter { b.contains($0) }
        if let clear = fits.first(where: { p in avoid.map { !p.intersects($0) } ?? true }) { return clear }
        if let first = fits.first { return first }
        // Nothing fits as is (a selection filling the screen's edge): pull the inside place onto the screen.
        let r = places[2]
        return CGRect(x: min(max(r.minX, b.minX), b.maxX - s.width), y: min(max(r.minY, b.minY), b.maxY - s.height),
                      width: s.width, height: s.height)
    }

    /// `p` (display-local points, y up) in global CoreGraphics points (y down from the primary display's top).
    static func cgPoint(local p: CGPoint, displayFrame f: CGRect, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: p.x + f.minX, y: primaryHeight - (p.y + f.minY))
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
