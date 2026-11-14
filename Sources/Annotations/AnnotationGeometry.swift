import CoreGraphics
import CoreText
import Foundation

/// The single source of annotation geometry, shared by on-screen shape layers and export.
///
/// `scale` is the capture's pixels-per-point: style sizes are in points, so a 3 pt
/// stroke is 6 px on a Retina capture (as in Shottr).
public enum AnnotationGeometry {
    // MARK: Paths

    /// The path to stroke: the arrow's shaft (stopping at the head), a line, a rect/oval
    /// outline or a smoothed freehand stroke. Text has none.
    public static func strokePath(_ a: Annotation, scale: CGFloat = 1) -> CGPath? {
        let w = a.style.strokeWidth * scale
        switch a.shape {
        case .arrow(let from, let to):
            let len = hypot(to.x - from.x, to.y - from.y)
            let head = headLength(w)
            guard len > head else { return nil }
            let k = (len - head) / len
            let base = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)
            return linePath(from, base)
        case .line(let from, let to): return linePath(from, to)
        case .rect(let r): return CGPath(rect: r, transform: nil)
        case .oval(let r): return CGPath(ellipseIn: r, transform: nil)
        case .freehand(let pts): return smoothPath(pts)
        case .text: return nil
        }
    }

    /// The arrow head, or the rect/oval interior when filled.
    public static func fillPath(_ a: Annotation, scale: CGFloat = 1) -> CGPath? {
        switch a.shape {
        case .arrow(let from, let to): return arrowPath(from: from, to: to, width: a.style.strokeWidth * scale)
        case .rect(let r) where a.style.fill != .none: return CGPath(rect: r, transform: nil)
        case .oval(let r) where a.style.fill != .none: return CGPath(ellipseIn: r, transform: nil)
        default: return nil
        }
    }

    /// The arrow head: a filled triangle pointing at `to`.
    public static func arrowPath(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPath {
        let len = max(hypot(to.x - from.x, to.y - from.y), 0.001)
        let ux = (to.x - from.x) / len, uy = (to.y - from.y) / len
        let head = min(headLength(width), len), half = max(5, width * 2)
        let base = CGPoint(x: to.x - ux * head, y: to.y - uy * head)
        let path = CGMutablePath()
        path.move(to: to)
        path.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
        path.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
        path.closeSubpath()
        return path
    }

    private static func headLength(_ width: CGFloat) -> CGFloat { max(10, width * 4) }

    private static func linePath(_ a: CGPoint, _ b: CGPoint) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    /// Catmull-Rom spline through the points, as cubic Béziers.
    private static func smoothPath(_ pts: [CGPoint]) -> CGPath? {
        guard let first = pts.first else { return nil }
        let path = CGMutablePath()
        path.move(to: first)
        guard pts.count > 2 else {
            pts.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    // MARK: Bounds and hit-testing

    /// Everything the annotation paints, including stroke width and arrow head.
    public static func bounds(_ a: Annotation, scale: CGFloat = 1) -> CGRect {
        if case .text(let origin, let string) = a.shape {
            return CGRect(origin: origin, size: textSize(string, fontSize: a.style.fontSize * scale))
        }
        var r = CGRect.null
        let w = a.style.strokeWidth * scale
        if let s = strokePath(a, scale: scale) { r = r.union(s.boundingBoxOfPath.insetBy(dx: -w, dy: -w)) }
        if let f = fillPath(a, scale: scale) { r = r.union(f.boundingBoxOfPath) }
        return r.isNull ? .zero : r
    }

    public static func hitTest(_ a: Annotation, _ p: CGPoint, tolerance t: CGFloat, scale: CGFloat = 1) -> Bool {
        if case .text = a.shape { return bounds(a, scale: scale).insetBy(dx: -t, dy: -t).contains(p) }
        if let f = fillPath(a, scale: scale), f.contains(p) { return true }
        guard let s = strokePath(a, scale: scale) else { return false }
        let hit = s.copy(strokingWithWidth: a.style.strokeWidth * scale + 2 * t, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return hit.contains(p)
    }

    /// Size of (possibly multi-line) text in the system font.
    public static func textSize(_ string: String, fontSize: CGFloat) -> CGSize {
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)!
        let lineHeight = (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
        let lines = string.components(separatedBy: "\n")
        var width: CGFloat = 0
        for line in lines {
            let attr = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            width = max(width, CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attr), nil, nil, nil))
        }
        return CGSize(width: max(width.rounded(.up), fontSize / 2), height: lineHeight * CGFloat(lines.count))
    }
}
