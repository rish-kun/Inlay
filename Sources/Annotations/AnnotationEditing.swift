import CoreGraphics

/// A drag handle on a selected annotation. Corners and edges are numbered clockwise:
/// corners from the top-left (0 TL, 1 TR, 2 BR, 3 BL), edges from the top (0 top, 1 right,
/// 2 bottom, 3 left).
public enum Handle: Hashable, Sendable {
    case corner(Int)
    case edge(Int)
    case start
    case end
    case control
    /// A callout's detail: dragging inside it moves just the detail (it has no dot of its own).
    case source
    /// A corner of a callout's detail (numbered as box corners): resizing it sets the zoom.
    case sourceCorner(Int)
}

/// Pure editing of annotation geometry: handles, reshaping and moving. Points are image pixels.
public enum AnnotationEditing {
    /// The handles a selected annotation shows, with their positions.
    public static func handles(for a: Annotation) -> [(Handle, CGPoint)] {
        if case .magnifier(_, let r, let z, let k?) = a.shape, let box = a.shape.box {
            // The lens resizes like a box; the detail has a dot at each corner (a circle's on its
            // rim) and moves by a drag inside it.
            let s = k.sourceRect(radius: r, zoom: z)
            let corners: [CGPoint] = k.lens == .circle
                ? [(-1, -1), (1, -1), (1, 1), (-1, 1)].map { CGPoint(x: s.midX + $0.0 * s.width / 2 / 2.squareRoot(), y: s.midY + $0.1 * s.height / 2 / 2.squareRoot()) }
                : [CGPoint(x: s.minX, y: s.minY), CGPoint(x: s.maxX, y: s.minY), CGPoint(x: s.maxX, y: s.maxY), CGPoint(x: s.minX, y: s.maxY)]
            // A lift sits on its detail, so the lens's own handles are the only ones it needs.
            guard k.look != .lift else { return boxHandles(box) }
            return boxHandles(box) + corners.enumerated().map { (.sourceCorner($0.offset), $0.element) } + [(.source, k.source)]
        }
        if let box = a.shape.box { return boxHandles(box) }
        switch a.shape {
        case .line(let from, let to):
            return [(.start, from), (.end, to)]
        case .arrow(let from, let to, let control):
            var h: [(Handle, CGPoint)] = [(.start, from), (.end, to)]
            if control != nil || a.style.arrow == .curved {
                h.append((.control, control ?? CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)))
            }
            return h
        default:
            return []
        }
    }

    /// `a` with `handle` dragged to `p`. `constrain` (Shift) keeps rects square and snaps
    /// line ends to 45°.
    public static func reshaped(_ a: Annotation, handle: Handle, to p: CGPoint, constrain: Bool) -> Annotation {
        var out = a
        if let box = a.shape.box {
            switch a.shape {
            case .magnifier(let c, let r, let z, let k?):
                switch handle {
                case .source:
                    var moved = k
                    moved.source = p
                    out.shape = .magnifier(center: c, radius: r, zoom: z, callout: moved)
                case .sourceCorner:
                    // The detail grows or shrinks about its centre; the lens keeps its size, so the zoom follows.
                    let dx = abs(p.x - k.source.x), dy = abs(p.y - k.source.y)
                    let half = k.lens == .circle ? hypot(dx, dy) : max(dy, dx / k.lensAspect)
                    let zoom = MagnifierCallout.clampZoom(r / max(half, 0.5))
                    out.shape = .magnifier(center: c, radius: r, zoom: zoom, callout: k)
                    out.style.sizeStep = AnnotationStyle.step(nearestZoom: zoom, lift: k.look == .lift)
                default:
                    // A circle stays round; a rounded lens keeps its proportions unless Shift frees them.
                    let aspect = k.lens == .circle || constrain || box.height == 0 ? nil : box.width / box.height
                    out.shape = a.shape.withBox(reshapedBox(box, handle: handle, to: p, square: k.lens == .circle, aspect: aspect))
                }
            case .magnifier:
                out.shape = a.shape.withBox(reshapedBox(box, handle: handle, to: p, square: true))
            case .image:
                // Images keep their proportions unless Shift frees them.
                let aspect = constrain || box.height == 0 ? nil : box.width / box.height
                out.shape = a.shape.withBox(reshapedBox(box, handle: handle, to: p, square: false, aspect: aspect))
            case .conceal(_, let mode, _):
                // Words under the new area are found again (stale boxes would leave new text readable).
                out.shape = .conceal(reshapedBox(box, handle: handle, to: p, square: constrain), mode: mode, regions: [])
            default:
                out.shape = a.shape.withBox(reshapedBox(box, handle: handle, to: p, square: constrain))
            }
            return out
        }
        switch a.shape {
        case .line(let from, let to):
            switch handle {
            case .start: out.shape = .line(from: constrain ? snapped45(from: to, to: p) : p, to: to)
            case .end: out.shape = .line(from: from, to: constrain ? snapped45(from: from, to: p) : p)
            default: break
            }
        case .arrow(let from, let to, let control):
            switch handle {
            case .start: out.shape = .arrow(from: constrain ? snapped45(from: to, to: p) : p, to: to, control: control)
            case .end: out.shape = .arrow(from: from, to: constrain ? snapped45(from: from, to: p) : p, control: control)
            case .control: out.shape = .arrow(from: from, to: to, control: p)
            default: break
            }
        default:
            break
        }
        return out
    }

    /// `a` translated by (dx, dy).
    public static func moved(_ a: Annotation, dx: CGFloat, dy: CGFloat) -> Annotation {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        var out = a
        switch a.shape {
        case .arrow(let f, let t, let c): out.shape = .arrow(from: m(f), to: m(t), control: c.map(m))
        case .line(let f, let t): out.shape = .line(from: m(f), to: m(t))
        case .rect, .oval, .highlight, .spotlight, .image: out.shape = a.shape.withBox(a.shape.box!.offsetBy(dx: dx, dy: dy))
        case .conceal(let r, let mode, _):
            // Text regions belong to the pixels under the old rect; they're re-detected.
            out.shape = .conceal(r.offsetBy(dx: dx, dy: dy), mode: mode, regions: [])
        case .magnifier(let c, let r, let z, var k):
            if let source = k?.source { k?.source = m(source) }
            out.shape = .magnifier(center: m(c), radius: r, zoom: z, callout: k)
        case .freehand(let pts): out.shape = .freehand(pts.map(m))
        case .text(let o, let s): out.shape = .text(origin: m(o), string: s)
        case .counter(let c, let n): out.shape = .counter(center: m(c), number: n)
        case .ruler(let f, let t, let label): out.shape = .ruler(from: m(f), to: m(t), label: label)
        }
        return out
    }

    /// `a` dragged by (dx, dy): a callout's lens moves and its detail stays where it is; anything
    /// else moves whole.
    public static func dragged(_ a: Annotation, dx: CGFloat, dy: CGFloat) -> Annotation {
        guard case .magnifier(let c, let r, let z, let k?) = a.shape, k.look != .lift else { return moved(a, dx: dx, dy: dy) }
        var out = a
        out.shape = .magnifier(center: CGPoint(x: c.x + dx, y: c.y + dy), radius: r, zoom: z, callout: k)
        return out
    }

    /// `a` on an `imageSize` image turned a quarter turn (Image ▸ Rotate): every point goes
    /// where its pixel goes. Text stays upright and inside the image; see `textOrigin`.
    public static func rotated(_ a: Annotation, clockwise: Bool, imageSize: CGSize, scale: CGFloat) -> Annotation {
        func p(_ q: CGPoint) -> CGPoint { rotated(q, clockwise: clockwise, imageSize: imageSize) }
        func r(_ box: CGRect) -> CGRect { rotated(box, clockwise: clockwise, imageSize: imageSize) }
        var out = a
        out.turns = (a.turns + (clockwise ? 1 : 3)) % 4
        switch a.shape {
        case .arrow(let f, let t, let c): out.shape = .arrow(from: p(f), to: p(t), control: c.map(p))
        case .line(let f, let t): out.shape = .line(from: p(f), to: p(t))
        case .freehand(let pts): out.shape = .freehand(pts.map(p))
        case .counter(let c, let n): out.shape = .counter(center: p(c), number: n)
        case .ruler(let f, let t, let label): out.shape = .ruler(from: p(f), to: p(t), label: label)
        case .magnifier(let c, let radius, let zoom, var k):
            // A rounded lens turns on its side: its width becomes its height.
            var newRadius = radius
            if var turned = k {
                turned.source = p(turned.source)
                if turned.lens == .rounded { newRadius = radius * turned.lensAspect; turned.aspect = 1 / turned.lensAspect }
                k = turned
            }
            out.shape = .magnifier(center: p(c), radius: newRadius, zoom: zoom, callout: k)
        case .conceal(let box, let mode, let regions): out.shape = .conceal(r(box), mode: mode, regions: regions.map(r))
        case .rect, .oval, .highlight, .spotlight, .image: out.shape = a.shape.withBox(r(a.shape.box!))
        case .text(let origin, let string):
            let fontSize = a.style.fontSize * scale
            let size = AnnotationGeometry.textSize(string, fontSize: fontSize)
            let held = a.textAnchor.flatMap { $0.origin == origin ? $0.point : nil }
            let anchor = p(held ?? textAnchor(origin: origin, size: size, turns: a.turns))
            let placed = textOrigin(anchor: anchor, size: size, turns: out.turns, imageSize: CGSize(width: imageSize.height, height: imageSize.width),
                                    pad: AnnotationGeometry.textPadding(a.style.text, fontSize: fontSize))
            out.shape = .text(origin: placed, string: string)
            out.textAnchor = placed == textOrigin(anchor: anchor, size: size, turns: out.turns) ? nil : .init(point: anchor, origin: placed)
        }
        return out
    }

    /// Where upright text of `size` goes after `turns` quarter turns, from its anchor: the start
    /// of the line as placed, which turns with its pixel. The text keeps to the side of the
    /// turned line's footprint that faced away from the pixels below it as placed (what it
    /// labels, often more text): after one clockwise turn it starts at the footprint's left
    /// edge, after a counter-clockwise one it ends at its right edge, after a half turn it
    /// covers it; centred along it. The anchor turns exactly, so turning back always restores it.
    public static func textOrigin(anchor q: CGPoint, size s: CGSize, turns: Int) -> CGPoint {
        switch turns & 3 {
        case 1: CGPoint(x: q.x - s.height / 2, y: q.y + s.width / 2 - s.height / 2)
        case 2: CGPoint(x: q.x - s.width, y: q.y - s.height / 2)
        case 3: CGPoint(x: q.x + s.height / 2 - s.width, y: q.y - s.width / 2 - s.height / 2)
        default: CGPoint(x: q.x, y: q.y - s.height / 2)
        }
    }

    /// `textOrigin`, kept inside an `imageSize` image with `pad` around the text: where the side
    /// of its footprint it takes would cross the image's edge, it takes the other side (after a
    /// clockwise turn it then ends at the footprint's right edge, after a counter-clockwise one
    /// it starts at its left edge), and whatever still crosses is pulled in. Unturned text goes
    /// back exactly where it was placed.
    public static func textOrigin(anchor q: CGPoint, size s: CGSize, turns: Int, imageSize: CGSize, pad: CGFloat) -> CGPoint {
        var o = textOrigin(anchor: q, size: s, turns: turns)
        guard turns & 3 != 0 else { return o }
        let minX = pad, maxX = imageSize.width - pad - s.width
        switch turns & 3 {
        case 1 where o.x > maxX: o.x = textOrigin(anchor: q, size: s, turns: 3).x
        case 3 where o.x < minX: o.x = textOrigin(anchor: q, size: s, turns: 1).x
        default: break
        }
        o.x = min(max(o.x, minX), max(minX, maxX))
        o.y = min(max(o.y, pad), max(pad, imageSize.height - pad - s.height))
        return o
    }

    /// The inverse of `textOrigin`: the anchor of text at `origin`.
    public static func textAnchor(origin o: CGPoint, size s: CGSize, turns: Int) -> CGPoint {
        switch turns & 3 {
        case 1: CGPoint(x: o.x + s.height / 2, y: o.y - s.width / 2 + s.height / 2)
        case 2: CGPoint(x: o.x + s.width, y: o.y + s.height / 2)
        case 3: CGPoint(x: o.x + s.width - s.height / 2, y: o.y + s.width / 2 + s.height / 2)
        default: CGPoint(x: o.x, y: o.y + s.height / 2)
        }
    }

    /// Where pixel position `q` of an `imageSize` image lands after a quarter turn (top-left origin).
    public static func rotated(_ q: CGPoint, clockwise: Bool, imageSize: CGSize) -> CGPoint {
        clockwise ? CGPoint(x: imageSize.height - q.y, y: q.x) : CGPoint(x: q.y, y: imageSize.width - q.x)
    }

    public static func rotated(_ box: CGRect, clockwise: Bool, imageSize: CGSize) -> CGRect {
        let a = rotated(CGPoint(x: box.minX, y: box.minY), clockwise: clockwise, imageSize: imageSize)
        let b = rotated(CGPoint(x: box.maxX, y: box.maxY), clockwise: clockwise, imageSize: imageSize)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// `b` snapped to the nearest 45° direction from `a`, keeping its distance.
    public static func snapped45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let len = hypot(b.x - a.x, b.y - a.y)
        let angle = (atan2(b.y - a.y, b.x - a.x) / (.pi / 4)).rounded() * (.pi / 4)
        var p = CGPoint(x: a.x + len * cos(angle), y: a.y + len * sin(angle))
        // Remove floating-point noise on the axis we snapped to.
        if abs(p.x - a.x) < 0.0001 { p.x = a.x }
        if abs(p.y - a.y) < 0.0001 { p.y = a.y }
        return p
    }

    // MARK: Boxes

    static func boxHandles(_ r: CGRect) -> [(Handle, CGPoint)] {
        [(.corner(0), CGPoint(x: r.minX, y: r.minY)), (.edge(0), CGPoint(x: r.midX, y: r.minY)),
         (.corner(1), CGPoint(x: r.maxX, y: r.minY)), (.edge(1), CGPoint(x: r.maxX, y: r.midY)),
         (.corner(2), CGPoint(x: r.maxX, y: r.maxY)), (.edge(2), CGPoint(x: r.midX, y: r.maxY)),
         (.corner(3), CGPoint(x: r.minX, y: r.maxY)), (.edge(3), CGPoint(x: r.minX, y: r.midY))]
    }

    /// Moves the dragged corner or edge to `p`, keeping the opposite side fixed.
    /// `aspect` (width/height) keeps the box's proportions on corner drags.
    static func reshapedBox(_ r: CGRect, handle: Handle, to p: CGPoint, square: Bool, aspect: CGFloat? = nil) -> CGRect {
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch handle {
        case .corner(let i):
            // The fixed corner is the opposite one.
            let fixed = [CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY), CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY)][i & 3]
            var dx = p.x - fixed.x, dy = p.y - fixed.y
            if square || aspect != nil {
                let ratio = square ? 1 : max(aspect!, 0.0001)
                // Follow whichever axis the pointer moved further along, in proportion.
                if abs(dx) / ratio >= abs(dy) {
                    dy = (dy < 0 ? -1 : 1) * abs(dx) / ratio
                } else {
                    dx = (dx < 0 ? -1 : 1) * abs(dy) * ratio
                }
            }
            return CGRect(x: fixed.x, y: fixed.y, width: dx, height: dy).standardized
        case .edge(let i):
            switch i & 3 {
            case 0: minY = p.y
            case 1: maxX = p.x
            case 2: maxY = p.y
            default: minX = p.x
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).standardized
        default:
            return r
        }
    }
}
