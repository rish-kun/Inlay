import CoreGraphics
import CoreText
import Foundation

/// The single source of annotation geometry, shared by on-screen shape layers and export.
///
/// `scale` is the capture's pixels-per-point: style sizes are in points, so a 3 pt
/// stroke is 6 px on a Retina capture (as in Shottr).
public enum AnnotationGeometry {
    // MARK: Paths

    /// The path to stroke: the arrow's shaft (stopping at its head or heads), a line, a
    /// rect/oval outline (sketchy for the hand-drawn fill) or a smoothed freehand stroke.
    /// Text has none.
    public static func strokePath(_ a: Annotation, scale: CGFloat = 1) -> CGPath? {
        let w = a.style.strokeWidth * scale
        switch a.shape {
        case .arrow(let from, let to, let control):
            return arrowShaft(a, from: from, to: to, control: control, width: w)
        case .line(let from, let to): return linePath(from, to)
        case .rect(let r):
            let p = CGPath(rect: r, transform: nil)
            return a.style.fill == .handDrawn ? HandDrawn.doublePass(p, seed: HandDrawn.seed(a.id), amplitude: sketchAmplitude(w)) : p
        case .oval(let r):
            let p = CGPath(ellipseIn: r, transform: nil)
            return a.style.fill == .handDrawn ? HandDrawn.doublePass(p, seed: HandDrawn.seed(a.id), amplitude: sketchAmplitude(w)) : p
        case .freehand(let pts): return smoothPath(pts)
        case .magnifier(let c, let r, let z, let k?):
            // The lens's ring and the detail's outline (what selects it is the lens: see `fillPath`).
            let l = k.layout(center: c, radius: r, zoom: z, scale: scale)
            let p = CGMutablePath()
            p.addPath(l.lensPath)
            p.addPath(l.sourcePath)
            return p
        case .magnifier(let c, let r, _, nil): return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        case .ruler(let from, let to, _):
            // The line plus a perpendicular tick at each end.
            let p = CGMutablePath()
            p.move(to: from); p.addLine(to: to)
            let len = max(hypot(to.x - from.x, to.y - from.y), 0.001)
            let nx = -(to.y - from.y) / len * 5 * scale, ny = (to.x - from.x) / len * 5 * scale
            for e in [from, to] { p.move(to: CGPoint(x: e.x - nx, y: e.y - ny)); p.addLine(to: CGPoint(x: e.x + nx, y: e.y + ny)) }
            return p
        case .text, .highlight, .counter, .spotlight, .image, .conceal: return nil
        }
    }

    /// Arrow heads (none for hand-drawn arrows, whose heads are open strokes), or the
    /// rect/oval interior when filled.
    public static func fillPath(_ a: Annotation, scale: CGFloat = 1) -> CGPath? {
        switch a.shape {
        case .arrow(let from, let to, let control):
            guard a.style.arrow != .handDrawn else { return nil }
            let w = a.style.strokeWidth * scale
            let (startDir, endDir) = arrowDirections(from: from, to: to, control: control)
            let heads = CGMutablePath()
            heads.addPath(arrowPath(tip: to, direction: endDir, width: w, maxLength: chord(from, to)))
            if a.style.arrow == .double {
                heads.addPath(arrowPath(tip: from, direction: startDir, width: w, maxLength: chord(from, to)))
            }
            return heads
        case .highlight(let r), .image(_, let r), .conceal(let r, _, _): return CGPath(rect: r, transform: nil)
        case .magnifier(let c, let r, let z, let k?): return k.layout(center: c, radius: r, zoom: z, scale: scale).lensPath
        case .magnifier(let c, let r, _, nil): return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        case .counter(let c, _):
            let r = a.style.counterRadius * scale
            return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        case .rect(let r) where a.style.fillsInterior: return CGPath(rect: r, transform: nil)
        case .oval(let r) where a.style.fillsInterior: return CGPath(ellipseIn: r, transform: nil)
        default: return nil
        }
    }

    /// The arrow head: a filled triangle pointing at `to`.
    public static func arrowPath(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPath {
        arrowPath(tip: to, direction: unit(CGPoint(x: to.x - from.x, y: to.y - from.y)), width: width, maxLength: chord(from, to))
    }

    /// A filled head at `tip`, pointing along the unit vector `direction`.
    static func arrowPath(tip: CGPoint, direction d: CGPoint, width: CGFloat, maxLength: CGFloat) -> CGPath {
        let head = min(headLength(width), max(maxLength, 0.001)), half = max(5, width * 2)
        let base = CGPoint(x: tip.x - d.x * head, y: tip.y - d.y * head)
        let path = CGMutablePath()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: base.x - d.y * half, y: base.y + d.x * half))
        path.addLine(to: CGPoint(x: base.x + d.y * half, y: base.y - d.x * half))
        path.closeSubpath()
        return path
    }

    /// Unit directions the arrow points at its start (backwards) and end (forwards).
    static func arrowDirections(from: CGPoint, to: CGPoint, control: CGPoint?) -> (start: CGPoint, end: CGPoint) {
        let c = control ?? to
        var end = unit(CGPoint(x: to.x - c.x, y: to.y - c.y))
        if control == nil || hypot(to.x - c.x, to.y - c.y) < 0.001 { end = unit(CGPoint(x: to.x - from.x, y: to.y - from.y)) }
        let c0 = control ?? from
        var start = unit(CGPoint(x: from.x - c0.x, y: from.y - c0.y))
        if control == nil || hypot(from.x - c0.x, from.y - c0.y) < 0.001 { start = unit(CGPoint(x: from.x - to.x, y: from.y - to.y)) }
        return (start, end)
    }

    private static func arrowShaft(_ a: Annotation, from: CGPoint, to: CGPoint, control: CGPoint?, width w: CGFloat) -> CGPath? {
        let len = chord(from, to)
        let head = headLength(w)
        let (startDir, endDir) = arrowDirections(from: from, to: to, control: control)
        if a.style.arrow == .handDrawn {
            // Full-length wobbly shaft plus an open, two-stroke head.
            let shaft = CGMutablePath()
            shaft.move(to: from)
            if let control { shaft.addQuadCurve(to: to, control: control) } else { shaft.addLine(to: to) }
            let out = CGMutablePath()
            out.addPath(HandDrawn.path(shaft, seed: HandDrawn.seed(a.id), amplitude: sketchAmplitude(w)))
            let h = min(head * 1.1, len * 0.6), half = max(5, w * 2.2)
            let base = CGPoint(x: to.x - endDir.x * h, y: to.y - endDir.y * h)
            out.move(to: CGPoint(x: base.x - endDir.y * half, y: base.y + endDir.x * half))
            out.addLine(to: to)
            out.addLine(to: CGPoint(x: base.x + endDir.y * half, y: base.y - endDir.x * half))
            return out
        }
        let double = a.style.arrow == .double
        guard len > head * (double ? 2 : 1) else { return nil }
        // Trim the shaft so its round cap hides under the head.
        let end = CGPoint(x: to.x - endDir.x * head, y: to.y - endDir.y * head)
        let start = double ? CGPoint(x: from.x - startDir.x * head, y: from.y - startDir.y * head) : from
        let p = CGMutablePath()
        p.move(to: start)
        if let control { p.addQuadCurve(to: end, control: control) } else { p.addLine(to: end) }
        return p
    }

    private static func sketchAmplitude(_ w: CGFloat) -> CGFloat { max(1, w * 0.6) }
    private static func chord(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
    private static func unit(_ v: CGPoint) -> CGPoint {
        let l = hypot(v.x, v.y)
        return l < 0.0001 ? CGPoint(x: 1, y: 0) : CGPoint(x: v.x / l, y: v.y / l)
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
            let fs = a.style.fontSize * scale
            let r = CGRect(origin: origin, size: textSize(string, fontSize: fs))
            return r.insetBy(dx: -textPadding(a.style.text, fontSize: fs), dy: -textPadding(a.style.text, fontSize: fs))
        }
        if case .spotlight(let box, _) = a.shape { return box }
        if case .magnifier(let c, let r, let z, let k?) = a.shape { return k.layout(center: c, radius: r, zoom: z, scale: scale).bounds }
        if case .ruler = a.shape, let line = strokePath(a, scale: scale) {
            return line.boundingBoxOfPath.insetBy(dx: -2 * scale, dy: -2 * scale).union(rulerLabelRect(a, scale: scale))
        }
        var r = CGRect.null
        let w = a.style.strokeWidth * scale
        if let s = strokePath(a, scale: scale) { r = r.union(s.boundingBoxOfPath.insetBy(dx: -w, dy: -w)) }
        if let f = fillPath(a, scale: scale) { r = r.union(f.boundingBoxOfPath) }
        return r.isNull ? .zero : r
    }

    /// What the annotation adds to the canvas (see `EditorDocument.canvasRect`): everything it
    /// paints, except that a blur, erase, highlight or magnifier shows the image's pixels and has
    /// nothing to show past the image (`imageRect`), and a spotlight only dims the image. A
    /// callout's lens is a picture of its own, so it may hang past the image like any shape.
    public static func extent(_ a: Annotation, scale: CGFloat, imageRect: CGRect) -> CGRect {
        switch a.shape {
        case .spotlight: .null
        // The lens and its ring may hang past the image; its detail's outline, which marks pixels, may not.
        case .magnifier(let c, let r, let z, let k?):
            { l in l.lens.insetBy(dx: -l.border, dy: -l.border).union(l.bounds.intersection(imageRect)) }(k.layout(center: c, radius: r, zoom: z, scale: scale))
        case .conceal, .highlight, .magnifier: bounds(a, scale: scale).intersection(imageRect)
        default: bounds(a, scale: scale)
        }
    }

    /// `a` as drawn: a blur, erase or highlight is kept to the image, whose pixels it shows (nil
    /// when it misses the image); anything else as it is.
    public static func clampedToImage(_ a: Annotation, imageRect: CGRect) -> Annotation? {
        let r: CGRect
        switch a.shape {
        case .conceal(let box, _, _), .highlight(let box): r = box.intersection(imageRect)
        default: return a
        }
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        var out = a
        out.shape = a.shape.withBox(r)
        return out
    }

    public static func hitTest(_ a: Annotation, _ p: CGPoint, tolerance t: CGFloat, scale: CGFloat = 1) -> Bool {
        if case .text = a.shape { return bounds(a, scale: scale).insetBy(dx: -t, dy: -t).contains(p) }
        // A spotlight is grabbed by its outline only, so drawing inside it still works.
        if case .spotlight(let box, let oval) = a.shape {
            let outline = oval ? CGPath(ellipseIn: box, transform: nil) : CGPath(rect: box, transform: nil)
            return outline.copy(strokingWithWidth: 2 * t + 2 * scale, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(p)
        }
        if let f = fillPath(a, scale: scale), f.contains(p) { return true }
        // A callout is picked up by its lens only: drawing over the detail it marks still works.
        if case .magnifier(_, _, _, _?) = a.shape { return false }
        guard let s = strokePath(a, scale: scale) else { return false }
        let hit = s.copy(strokingWithWidth: a.style.strokeWidth * scale + 2 * t, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return hit.contains(p)
    }

    /// The ruler label's pill, centred on the line.
    public static func rulerLabelRect(_ a: Annotation, scale: CGFloat) -> CGRect {
        guard case .ruler(let from, let to, let label) = a.shape else { return .null }
        let size = textSize(label, fontSize: rulerFontSize * scale)
        let w = size.width + 10 * scale, h = size.height + 4 * scale
        return CGRect(x: (from.x + to.x) / 2 - w / 2, y: (from.y + to.y) / 2 - h / 2, width: w, height: h)
    }

    public static let rulerFontSize: CGFloat = 11

    /// How far a text style paints outside the glyph box: the background pill's padding,
    /// or half the outline's width.
    public static func textPadding(_ style: TextStyle, fontSize: CGFloat) -> CGFloat {
        switch style {
        case .plain: 0
        case .background: fontSize * 0.3
        case .outline: fontSize * 0.09
        }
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
