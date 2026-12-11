import CoreGraphics
import Foundation
import Imaging

/// What turns a magnifier into a zoom callout: its lens sits at the annotation's `center` and
/// shows the detail around `source`, enlarged `zoom`×, the way product shots point out a small
/// label. The detail is exactly the lens's shape at 1/zoom of its size, so what the lens shows
/// and what the outline on the screenshot marks are always the same pixels.
public struct MagnifierCallout: Codable, Hashable, Sendable {
    public enum Lens: String, Codable, Sendable, CaseIterable { case circle, rounded }
    /// How the lens is tied to its detail: nothing, two thin lines, or a soft cone.
    public enum Connector: String, Codable, Sendable, CaseIterable { case none, lines, cone }
    /// The lens's finish. `ring`: a border in the annotation's colour. `glass`: a loupe of clear
    /// glass, a lit rim and a darker edge instead of a border. `lift`: the detail itself raised
    /// off the page a little bigger, borderless on a deep shadow (a card popping out of a shot).
    public enum Look: String, Codable, Sendable, CaseIterable { case ring, glass, lift }

    /// The centre of the detail shown, image pixels.
    public var source: CGPoint
    public var lens: Lens
    /// A rounded lens's width ÷ height; a circle ignores it.
    public var aspect: CGFloat
    /// Smooth magnification, for callouts; false shows pixels as squares, as the loupe does.
    public var smooth: Bool
    public var connector: Connector
    public var look: Look
    /// The detail's own corner radius (image pixels) when it was measured: a lifted card keeps its
    /// shape instead of showing the page in its corners. Nil: the lens's usual corner.
    public var corner: CGFloat?

    public init(source: CGPoint, lens: Lens = .circle, aspect: CGFloat = 1, smooth: Bool = true, connector: Connector = .lines,
                look: Look = .ring, corner: CGFloat? = nil) {
        self.source = source
        self.lens = lens
        self.aspect = aspect
        self.smooth = smooth
        self.connector = connector
        self.look = look
        self.corner = corner
    }

    private enum CodingKeys: String, CodingKey { case source, lens, aspect, smooth, connector, look, corner }

    /// Only `source` is required, so callouts kept by later versions with more options still open.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(CGPoint.self, forKey: .source)
        lens = try c.decodeIfPresent(Lens.self, forKey: .lens) ?? .circle
        aspect = try c.decodeIfPresent(CGFloat.self, forKey: .aspect) ?? 1
        smooth = try c.decodeIfPresent(Bool.self, forKey: .smooth) ?? true
        connector = try c.decodeIfPresent(Connector.self, forKey: .connector) ?? .lines
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? .ring
        corner = try c.decodeIfPresent(CGFloat.self, forKey: .corner)
    }

    /// The zooms a callout keeps to: from a lift's barely-bigger card to the loupe's 8×.
    public static let zoomRange: ClosedRange<CGFloat> = 1...8
    public static func clampZoom(_ z: CGFloat) -> CGFloat { min(max(z.isFinite ? z : 2, zoomRange.lowerBound), zoomRange.upperBound) }

    /// A magnifier's zoom times `factor`, as ⌥-scrolling over it does: within the zooms its kind
    /// offers (a lift's gentle range, else the loupe's up to 8×), widened to take in where it
    /// already is so a first step never jumps. A callout's and a loupe's lens keep their size and
    /// show more or less; a lift keeps its detail, its card growing or shrinking about it (as a
    /// new zoom from the options does). Nil when `shape` isn't a magnifier or nothing changes.
    public static func zoomed(_ shape: Shape, by factor: CGFloat) -> Shape? {
        guard case .magnifier(let c, let r, let z, let k) = shape, factor.isFinite, factor > 0 else { return nil }
        let lift = k?.look == .lift
        let range: ClosedRange<CGFloat> = lift ? AnnotationStyle.liftZooms[0]...AnnotationStyle.liftZooms[AnnotationStyle.liftZooms.count - 1]
            : 1.5...zoomRange.upperBound
        let lo = min(range.lowerBound, z), hi = max(range.upperBound, z)
        let zoom = min(max(z * factor, lo), hi)
        guard abs(zoom - z) > 0.0001 else { return nil }
        if lift, let k { return .magnifier(center: c, radius: r * zoom / max(z, 0.01), zoom: zoom, callout: k) }
        return .magnifier(center: c, radius: r, zoom: zoom, callout: k)
    }

    /// Width ÷ height of the lens (and of its detail).
    public var lensAspect: CGFloat { lens == .rounded ? min(max(aspect, 0.05), 20) : 1 }

    // MARK: Geometry

    /// The lens's box: `radius` is half its height (a circle's radius).
    public static func lensRect(center c: CGPoint, radius r: CGFloat, callout: MagnifierCallout?) -> CGRect {
        let w = 2 * r * (callout?.lensAspect ?? 1)
        return CGRect(x: c.x - w / 2, y: c.y - r, width: w, height: 2 * r)
    }

    /// The detail the lens shows: the lens's box at 1/zoom, about `source`.
    public func sourceRect(radius: CGFloat, zoom: CGFloat) -> CGRect {
        let h = 2 * radius / max(zoom, 0.01), w = h * lensAspect
        return CGRect(x: source.x - w / 2, y: source.y - h / 2, width: w, height: h)
    }

    /// The callout with its lens moved or resized to `r`. The detail stays: a bigger lens zooms
    /// in further (within `zoomRange`; past it the detail grows instead).
    func withLens(_ r: CGRect, center: CGPoint, radius: CGFloat, zoom: CGFloat) -> Shape {
        var k = self
        let newRadius: CGFloat
        if lens == .rounded {
            newRadius = r.height / 2
            if r.height > 0 { k.aspect = r.width / r.height }
        } else {
            newRadius = min(r.width, r.height) / 2
        }
        // A lift is its detail raised in place: a bigger lift takes in more of the page at the same zoom.
        if look == .lift {
            k.source = CGPoint(x: r.midX, y: r.midY)
            return .magnifier(center: k.source, radius: newRadius, zoom: zoom, callout: k)
        }
        let z = Self.clampZoom(zoom * newRadius / max(radius, 0.001))
        return .magnifier(center: CGPoint(x: r.midX, y: r.midY), radius: newRadius, zoom: z, callout: k)
    }

    /// The rounded lens's corner: proportional to a small lens, capped on a large one so it
    /// stays a card's corner and not a pill's.
    static func cornerRadius(_ r: CGRect, scale: CGFloat, look: Look = .ring) -> CGFloat {
        // A lifted card keeps a card's tighter corner.
        look == .lift ? min(min(r.width, r.height) * 0.12, 10 * scale) : min(min(r.width, r.height) * 0.22, 14 * scale)
    }

    static func outline(_ r: CGRect, lens: Lens, corner: CGFloat) -> CGPath {
        switch lens {
        case .circle: CGPath(ellipseIn: r, transform: nil)
        case .rounded:
            CGPath(roundedRect: r, cornerWidth: min(corner, r.width / 2), cornerHeight: min(corner, r.height / 2), transform: nil)
        }
    }

    /// The ring's width: a little heavier on a big lens, never thinner than a hairline stroke.
    static func borderWidth(_ lens: CGRect, scale: CGFloat) -> CGFloat {
        let side = min(lens.width, lens.height) / max(scale, 0.01)
        return min(max(side * 0.018, 2), 4) * scale
    }

    /// How far the lens's shadow reaches past it, image pixels.
    static func shadowReach(scale: CGFloat, look: Look) -> CGFloat { (look == .lift ? 56 : 34) * scale }

    /// Everything one callout draws, for its magnifier's values.
    public struct Layout {
        public var lens: CGRect
        public var source: CGRect
        public var lensPath: CGPath
        public var sourcePath: CGPath
        public var border: CGFloat
        /// The rounded lens's corner radius.
        public var corner: CGFloat
        /// The two lines from the detail to the lens (empty when one holds the other).
        public var bridges: [(CGPoint, CGPoint)]
        /// The detail and lens's convex hull: the cone.
        public var hull: CGPath?
        /// What the callout paints, without the lens's shadow.
        public var bounds: CGRect
    }

    public func layout(center: CGPoint, radius: CGFloat, zoom: CGFloat, scale: CGFloat) -> Layout {
        let lensRect = Self.lensRect(center: center, radius: radius, callout: self)
        let src = sourceRect(radius: radius, zoom: zoom)
        let corner = lens == .rounded ? self.corner.map { min($0 * zoom, lensRect.height / 2, lensRect.width / 2) }
            ?? Self.cornerRadius(lensRect, scale: scale, look: look) : Self.cornerRadius(lensRect, scale: scale, look: look)
        // The detail's outline is the lens's shape shrunk, corners and all, so the two read as one object.
        let lensPath = Self.outline(lensRect, lens: lens, corner: corner)
        let sourcePath = Self.outline(src, lens: lens, corner: corner / max(zoom, 0.01))
        let border = look == .ring ? Self.borderWidth(lensRect, scale: scale) : scale
        let (bridges, hull) = Self.bridges(Self.samples(src, lens: lens, corner: corner / max(zoom, 0.01)),
                                           Self.samples(lensRect, lens: lens, corner: corner))
        let bounds = lensRect.union(src).insetBy(dx: -border, dy: -border)
        return Layout(lens: lensRect, source: src, lensPath: lensPath, sourcePath: sourcePath, border: border, corner: corner,
                      bridges: bridges, hull: hull, bounds: bounds)
    }

    /// Points around the outline, dense enough that hull edges land on the tangents.
    static func samples(_ r: CGRect, lens: Lens, corner: CGFloat) -> [CGPoint] {
        switch lens {
        case .circle:
            let n = 180
            return (0..<n).map { i in
                let t = CGFloat(i) / CGFloat(n) * 2 * .pi
                return CGPoint(x: r.midX + r.width / 2 * cos(t), y: r.midY + r.height / 2 * sin(t))
            }
        case .rounded:
            let c = min(corner, r.width / 2, r.height / 2)
            let centres = [CGPoint(x: r.maxX - c, y: r.maxY - c), CGPoint(x: r.minX + c, y: r.maxY - c),
                           CGPoint(x: r.minX + c, y: r.minY + c), CGPoint(x: r.maxX - c, y: r.minY + c)]
            var out: [CGPoint] = []
            for (q, o) in centres.enumerated() {
                for i in 0...12 {
                    let t = (CGFloat(q) + CGFloat(i) / 12) * .pi / 2
                    out.append(CGPoint(x: o.x + c * cos(t), y: o.y + c * sin(t)))
                }
            }
            return out
        }
    }

    /// The convex hull of both outlines; its two edges that run from one outline to the other are
    /// the connector's lines (outer tangents). None when one outline holds the other.
    static func bridges(_ a: [CGPoint], _ b: [CGPoint]) -> ([(CGPoint, CGPoint)], CGPath?) {
        let tagged = (a.map { ($0, 0) } + b.map { ($0, 1) }).sorted { $0.0.x != $1.0.x ? $0.0.x < $1.0.x : $0.0.y < $1.0.y }
        guard tagged.count >= 3 else { return ([], nil) }
        func cross(_ o: CGPoint, _ p: CGPoint, _ q: CGPoint) -> CGFloat { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
        var lower: [(CGPoint, Int)] = [], upper: [(CGPoint, Int)] = []
        for p in tagged {
            while lower.count >= 2, cross(lower[lower.count - 2].0, lower[lower.count - 1].0, p.0) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in tagged.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2].0, upper[upper.count - 1].0, p.0) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        let hull = Array(lower.dropLast()) + Array(upper.dropLast())
        var out: [(CGPoint, CGPoint)] = []
        for i in hull.indices {
            let p = hull[i], q = hull[(i + 1) % hull.count]
            if p.1 != q.1 { out.append(p.1 == 0 ? (p.0, q.0) : (q.0, p.0)) }
        }
        guard out.count == 2 else { return ([], nil) }
        let path = CGMutablePath()
        path.addLines(between: hull.map(\.0))
        path.closeSubpath()
        return (out, path)
    }

    // MARK: Placement

    /// Where a lens of `size` goes beside the detail `source` without leaving `canvas` or covering
    /// the detail. Spots all round it, near and a little further out, are scored by how busy the
    /// image is under each (with `map`) and how far it sits from the detail, so the lens lands on
    /// the emptiest nearby space; the gentle diagonals win ties, as they angle the connector. When
    /// no spot fits, the one covering the least of the detail.
    public static func place(lens size: CGSize, beside source: CGRect, in canvas: CGRect, scale: CGFloat, map: DetailMap? = nil) -> CGPoint {
        let gap = max(12 * scale, min(size.width, size.height) * 0.3)
        let room = canvas.insetBy(dx: min(16 * scale, canvas.width / 4), dy: min(16 * scale, canvas.height / 4))
        let s = source, hw = size.width / 2, hh = size.height / 2
        let keepOff = s.insetBy(dx: -gap / 3, dy: -gap / 3)
        func rect(_ c: CGPoint) -> CGRect { CGRect(x: c.x - hw, y: c.y - hh, width: size.width, height: size.height) }
        // For each direction, the distance that just clears the detail by `gap`, then once more half as far again.
        var spots: [(point: CGPoint, distance: CGFloat, angle: CGFloat)] = []
        for i in 0..<12 {
            let angle = CGFloat(i) * .pi / 6 + .pi / 12   // 15°, 45°, 75°…: no spot sits square on an axis
            let u = CGPoint(x: cos(angle), y: sin(angle))
            let tx = abs(u.x) > 0.01 ? (s.width / 2 + hw + gap) / abs(u.x) : .infinity
            let ty = abs(u.y) > 0.01 ? (s.height / 2 + hh + gap) / abs(u.y) : .infinity
            let near = min(tx, ty)
            for t in [near, near + gap * 1.5] {
                spots.append((CGPoint(x: s.midX + u.x * t, y: s.midY + u.y * t), t, angle))
            }
        }
        let fits = spots.filter { room.contains(rect($0.point)) && !rect($0.point).intersects(keepOff) }
        if let closest = fits.map(\.distance).min() {
            func score(_ spot: (point: CGPoint, distance: CGFloat, angle: CGFloat)) -> CGFloat {
                let busy = map?.busyness(rect(spot.point)) ?? 0
                // Diagonals (45° off the axes) cost a touch less than spots nearer an axis.
                let diagonal = abs(sin(2 * spot.angle))
                return busy + 0.1 * (spot.distance / closest - 1) + 0.03 * (1 - diagonal)
            }
            if let best = fits.min(by: { score($0) < score($1) }) { return best.point }
        }
        // Nothing fits whole: pull each spot inside and take the one covering the least of the detail.
        func clamped(_ c: CGPoint) -> CGPoint {
            CGPoint(x: size.width >= room.width ? room.midX : min(max(c.x, room.minX + hw), room.maxX - hw),
                    y: size.height >= room.height ? room.midY : min(max(c.y, room.minY + hh), room.maxY - hh))
        }
        func covered(_ c: CGPoint) -> CGFloat {
            let i = rect(c).intersection(keepOff)
            return i.isNull ? 0 : i.width * i.height
        }
        return spots.map { clamped($0.point) }.min { covered($0) < covered($1) } ?? CGPoint(x: room.midX, y: room.midY)
    }

    /// The corner radius of the card filling `detail` (image pixels), read from `image`: along each
    /// corner's diagonal, how far the page's colour reaches before the card's own begins. A rounded
    /// corner of radius r leaves r(1 − 1/√2) of page on each axis there. The middle of the four,
    /// so one corner with content in it doesn't decide; nil when the corners don't agree on a card.
    public static func measuredCorner(of detail: CGRect, in image: CGImage) -> CGFloat? {
        let side = Int(min(min(detail.width, detail.height) / 2, 64))
        guard side >= 4 else { return nil }
        func close(_ a: RGBA8, _ b: RGBA8) -> Bool {
            abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b)) <= 24
        }
        var offsets: [CGFloat] = []
        let r = detail.integral
        // Each corner's square, and which way its diagonal runs into the card.
        let corners: [(CGRect, Bool, Bool)] = [
            (CGRect(x: r.minX, y: r.minY, width: CGFloat(side), height: CGFloat(side)), false, false),
            (CGRect(x: r.maxX - CGFloat(side), y: r.minY, width: CGFloat(side), height: CGFloat(side)), true, false),
            (CGRect(x: r.maxX - CGFloat(side), y: r.maxY - CGFloat(side), width: CGFloat(side), height: CGFloat(side)), true, true),
            (CGRect(x: r.minX, y: r.maxY - CGFloat(side), width: CGFloat(side), height: CGFloat(side)), false, true)]
        for (square, flipX, flipY) in corners {
            let px = PixelReader.sample(image, pixelRect: square, convertToSRGB: false)
            guard px.count == side * side else { continue }
            func at(_ k: Int) -> RGBA8 {
                let x = flipX ? side - 1 - k : k, y = flipY ? side - 1 - k : k
                return px[y * side + x]
            }
            // The card's colour a little in from the corner, where a card has padding.
            let card = at(side - 1)
            guard let k = (0..<side).first(where: { close(at($0), card) }) else { continue }
            offsets.append(CGFloat(k))
        }
        guard offsets.count >= 3 else { return nil }
        let middle = offsets.sorted()[offsets.count / 2]
        return middle / (1 - 1 / 2.squareRoot())
    }

    /// A callout magnifying `detail` `zoom`×. The lens takes the detail's shape: a circle around
    /// it, or for a rounded lens, its box enlarged. It goes at `center`, else beside the detail
    /// within `canvas`; a lift stays on its detail, and with `base`, keeps the card's own corners.
    public static func shape(detail: CGRect, zoom: CGFloat, lens: Lens, connector: Connector, look: Look = .ring, smooth: Bool = true,
                             at center: CGPoint? = nil, canvas: CGRect, scale: CGFloat, map: DetailMap? = nil, base: CGImage? = nil) -> Shape {
        let z = clampZoom(zoom)
        let half = lens == .circle ? hypot(detail.width, detail.height) / 2 : detail.height / 2
        let radius = max(half * z, 2)
        let source = CGPoint(x: detail.midX, y: detail.midY)
        let corner = look == .lift ? base.flatMap { measuredCorner(of: detail, in: $0) } : nil
        let k = MagnifierCallout(source: source, lens: lens, aspect: detail.height > 0 ? detail.width / detail.height : 1,
                                 smooth: smooth, connector: look == .lift ? .none : connector, look: look, corner: corner)
        let box = lensRect(center: .zero, radius: radius, callout: k)
        let c = center ?? (look == .lift ? source : place(lens: box.size, beside: k.sourceRect(radius: radius, zoom: z), in: canvas, scale: scale, map: map))
        return .magnifier(center: c, radius: radius, zoom: z, callout: k)
    }
}

/// The magnifier tool's options (kept in the style, like the other tools' modes).
public struct MagnifierOptions: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        /// A drag over a detail puts a lens showing it beside it.
        case callout
        /// A drag over a card raises it off the page in place.
        case lift
        /// The in-place pixel loupe, dragged out from its centre (Shottr's magnifier).
        case loupe
    }

    public var mode: Mode = .callout
    public var lens: MagnifierCallout.Lens = .circle
    public var connector: MagnifierCallout.Connector = .lines
    /// A callout's lens is glass instead of a coloured ring.
    public var glass = false

    public init(mode: Mode = .callout, lens: MagnifierCallout.Lens = .circle, connector: MagnifierCallout.Connector = .lines, glass: Bool = false) {
        self.mode = mode
        self.lens = lens
        self.connector = connector
        self.glass = glass
    }

    private enum CodingKeys: String, CodingKey { case mode, lens, connector, glass }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .callout
        lens = try c.decodeIfPresent(MagnifierCallout.Lens.self, forKey: .lens) ?? .circle
        connector = try c.decodeIfPresent(MagnifierCallout.Connector.self, forKey: .connector) ?? .lines
        glass = try c.decodeIfPresent(Bool.self, forKey: .glass) ?? false
    }

    /// The options a magnifier shape shows in the options bar (the rest kept from `self`).
    public func matching(_ shape: Shape) -> MagnifierOptions {
        guard case .magnifier(_, _, _, let k) = shape else { return self }
        var o = self
        guard let k else { o.mode = .loupe; return o }
        o.mode = k.look == .lift ? .lift : .callout
        o.lens = k.lens
        if k.look != .lift {
            o.connector = k.connector
            o.glass = k.look == .glass
        }
        return o
    }
}

// MARK: - Drawing

extension AnnotationRenderer {
    /// Draws a callout: connector and the detail's outline first, then the lens's shadow, the
    /// magnified pixels and the finish. Only the base image is magnified, as in the loupe. `ctx`
    /// is in image pixels, y down; shadows follow the context's scale, so export at any output
    /// scale matches the canvas.
    static func drawCallout(_ a: Annotation, center: CGPoint, radius: CGFloat, zoom: CGFloat, callout k: MagnifierCallout,
                            in ctx: CGContext, scale: CGFloat, base: CGImage?) {
        let l = k.layout(center: center, radius: radius, zoom: zoom, scale: scale)
        let color = a.style.color
        // Shadows ignore the context's transform: work out device units per image pixel, and an
        // offset `dy` image pixels down in device space.
        let m = ctx.ctm
        let unit = sqrt(abs(m.a * m.d - m.b * m.c))
        func shadow(dy: CGFloat, blur: CGFloat, alpha: CGFloat) {
            let off = CGSize(width: 0, height: dy).applying(CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: 0, ty: 0))
            ctx.setShadow(offset: off, blur: blur * unit, color: CGColor(gray: 0, alpha: alpha))
        }
        // A lift covers its own detail; a lens on top of its detail needs no tie to it either.
        let apart = k.look != .lift && !l.lens.insetBy(dx: -l.border, dy: -l.border).intersects(l.source)

        // The tie between detail and lens, under everything else.
        if apart, let hull = l.hull {
            switch k.connector {
            case .cone:
                ctx.saveGState()
                ctx.addPath(hull)
                ctx.addPath(l.sourcePath)
                ctx.clip(using: .evenOdd)
                // Strongest at the detail, fading towards the lens, as if light travelled out of it.
                let space = CGColorSpace(name: CGColorSpace.sRGB)!
                if let g = CGGradient(colorsSpace: space, colors: [color.with(alpha: 0.30).cgColor, color.with(alpha: 0.07).cgColor] as CFArray,
                                      locations: [0, 1]) {
                    ctx.drawLinearGradient(g, start: k.source, end: center, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                ctx.restoreGState()
            case .lines:
                ctx.saveGState()
                shadow(dy: 0, blur: 1.5 * scale, alpha: 0.25)
                for (p, q) in l.bridges { ctx.move(to: p); ctx.addLine(to: q) }
                ctx.setLineWidth(max(l.border * 0.4, scale))
                ctx.setLineCap(.round)
                ctx.setStrokeColor(color.cgColor)
                ctx.strokePath()
                ctx.restoreGState()
            case .none:
                break
            }
        }
        // The detail's outline, with a faint halo so it reads on light and dark pixels alike.
        if apart {
            ctx.saveGState()
            shadow(dy: 0, blur: 1.5 * scale, alpha: 0.3)
            ctx.addPath(l.sourcePath)
            ctx.setLineWidth(max(l.border * 0.55, 1.25 * scale))
            ctx.setStrokeColor(color.cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // The lens lifts off the page: a wide soft shadow and a tight contact one (deeper for a lift).
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        if k.look == .lift { shadow(dy: 16 * scale, blur: 40 * scale, alpha: 0.30) } else { shadow(dy: 8 * scale, blur: 22 * scale, alpha: 0.22) }
        ctx.addPath(l.lensPath); ctx.fillPath()
        shadow(dy: 1 * scale, blur: 3 * scale, alpha: 0.18)
        ctx.addPath(l.lensPath); ctx.fillPath()
        ctx.restoreGState()

        if let base {
            ctx.saveGState()
            ctx.addPath(l.lensPath)
            ctx.clip()
            ctx.interpolationQuality = k.smooth ? .high : .none
            // Only the detail's pixels (and a little around, for the filter), not the whole image.
            let image = CGRect(x: 0, y: 0, width: base.width, height: base.height)
            let crop = l.source.insetBy(dx: -2, dy: -2).integral.intersection(image)
            if !crop.isNull, crop.width >= 1, crop.height >= 1, let detail = base.cropping(to: crop) {
                let dest = CGRect(x: center.x + (crop.minX - k.source.x) * zoom, y: center.y + (crop.minY - k.source.y) * zoom,
                                  width: crop.width * zoom, height: crop.height * zoom)
                drawUpright(detail, in: dest, ctx: ctx)
            }
            ctx.restoreGState()
        }

        let corner = l.corner
        switch k.look {
        case .ring:
            // The ring, then a hairline just outside it so a light ring still has an edge on a light page.
            ctx.addPath(l.lensPath)
            ctx.setLineWidth(l.border)
            ctx.setStrokeColor(color.cgColor)
            ctx.strokePath()
            hairline(around: l.lens, inset: -l.border / 2, corner: corner, lens: k.lens, alpha: 0.14, in: ctx, scale: scale)
        case .glass:
            drawGlass(l, lens: k.lens, corner: corner, in: ctx, scale: scale, shadow: shadow)
        case .lift:
            // A lifted card has only its own edge: a hairline, and the faintest light along the top.
            hairline(around: l.lens, inset: 0, corner: corner, lens: k.lens, alpha: 0.12, in: ctx, scale: scale)
            ctx.saveGState()
            ctx.addPath(l.lensPath)
            ctx.clip()
            ctx.addPath(MagnifierCallout.outline(l.lens.insetBy(dx: scale / 2, dy: scale / 2), lens: k.lens, corner: max(corner - scale / 2, 0)))
            ctx.setLineWidth(scale)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    private static func hairline(around r: CGRect, inset: CGFloat, corner: CGFloat, lens: MagnifierCallout.Lens, alpha: CGFloat,
                                 in ctx: CGContext, scale: CGFloat) {
        ctx.addPath(MagnifierCallout.outline(r.insetBy(dx: inset, dy: inset), lens: lens, corner: corner - inset))
        ctx.setLineWidth(max(0.5 * scale, 0.5))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: alpha))
        ctx.strokePath()
    }

    /// A clear glass loupe: the edge darkens a little where the glass bends the light, a lit rim
    /// runs bright along the top and fades round the bottom, and a soft sheen sits up and to the
    /// left. No colour of its own, so it suits any screenshot.
    private static func drawGlass(_ l: MagnifierCallout.Layout, lens: MagnifierCallout.Lens, corner: CGFloat, in ctx: CGContext,
                                  scale: CGFloat, shadow: (CGFloat, CGFloat, CGFloat) -> Void) {
        let r = l.lens, side = min(r.width, r.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // The darker edge: an inner shadow, cast by everything outside the lens onto its inside.
        ctx.saveGState()
        ctx.addPath(l.lensPath)
        ctx.clip()
        let outside = CGMutablePath()
        outside.addRect(r.insetBy(dx: -side, dy: -side))
        outside.addPath(l.lensPath)
        shadow(0, max(side * 0.06, 3 * scale), 0.38)
        ctx.addPath(outside)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        // The sheen: a soft oval of light high on the glass.
        ctx.saveGState()
        ctx.addPath(l.lensPath)
        ctx.clip()
        let sheenCentre = CGPoint(x: r.minX + r.width * 0.32, y: r.minY + r.height * 0.18)
        if let g = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.30), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.translateBy(x: sheenCentre.x, y: sheenCentre.y)
            ctx.scaleBy(x: 1.6, y: 1)
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: side * 0.32, options: [])
        }
        ctx.restoreGState()
        // The rim: a bright band just inside the edge, lit from above.
        let rimWidth = max(min(side * 0.025, 3.5 * scale), 1.5 * scale)
        ctx.saveGState()
        ctx.addPath(l.lensPath)
        ctx.clip()
        // The inner half of a stroke along the edge: the band inside the lens.
        ctx.addPath(l.lensPath)
        ctx.setLineWidth(rimWidth * 2)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let g = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.95), CGColor(gray: 1, alpha: 0.35), CGColor(gray: 1, alpha: 0.6)] as CFArray,
                              locations: [0, 0.6, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.maxY), options: [])
        }
        ctx.restoreGState()
        // The glass's outer edge: a fine dark line, so the loupe holds its shape on white.
        hairline(around: r, inset: 0, corner: corner, lens: lens, alpha: 0.28, in: ctx, scale: scale)
    }

    /// The callout on its own, transparent around it, with the lens's shadow: what the canvas
    /// shows (export draws the same through `draw`). Nil when it's too big to hold as one bitmap.
    public static func calloutImage(_ a: Annotation, context: RenderContext, scale: CGFloat) -> (image: CGImage, rect: CGRect)? {
        guard case .magnifier(let c, let radius, let zoom, let k?) = a.shape else { return nil }
        let l = k.layout(center: c, radius: radius, zoom: zoom, scale: scale)
        let reach = MagnifierCallout.shadowReach(scale: scale, look: k.look)
        let r = l.bounds.union(l.lens.insetBy(dx: -reach, dy: -reach).offsetBy(dx: 0, dy: reach / 3)).integral
        guard r.width >= 1, r.height >= 1, r.width * r.height <= 64_000_000 else { return nil }
        let base = context.base
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        draw(a, in: ctx, scale: scale, context: context)
        return ctx.makeImage().map { ($0, r) }
    }
}

/// How busy each part of an image is, coarsely, so a callout's lens can go over empty space instead
/// of over something the reader wants to see: its edges' strength, plus how much its brightness
/// varies (a solid label or button is content, though flat inside). Built once per image from a
/// small grey copy, then any rect's busyness is a constant-time lookup.
public final class DetailMap: @unchecked Sendable {
    private let width: Int, height: Int
    /// Pixels of the image per cell.
    private let cell: CGFloat
    /// Summed-area tables, (width+1)×(height+1): edge strength (0…1 per cell), brightness, and its square.
    private let sums: [Double], tones: [Double], squares: [Double]

    public init?(_ image: CGImage, cells: Int = 160) {
        let side = max(image.width, image.height)
        guard side > 0 else { return nil }
        cell = CGFloat(side) / CGFloat(cells)
        let width = max(Int((CGFloat(image.width) / cell).rounded(.up)), 1)
        let height = max(Int((CGFloat(image.height) / cell).rounded(.up)), 1)
        self.width = width
        self.height = height
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let px = data.bindMemory(to: UInt8.self, capacity: width * height)
        // A bitmap context's first row in memory is the top of the image drawn into it.
        func g(_ x: Int, _ y: Int) -> Double { Double(px[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)]) / 255 }
        let n = (width + 1) * (height + 1)
        var s = [Double](repeating: 0, count: n), t = s, q = s
        for y in 0..<height {
            var row = 0.0, rowT = 0.0, rowQ = 0.0
            for x in 0..<width {
                let v = g(x, y)
                row += min(abs(g(x + 1, y) - g(x - 1, y)) + abs(g(x, y + 1) - g(x, y - 1)), 1)
                rowT += v
                rowQ += v * v
                let i = (y + 1) * (width + 1) + x + 1, above = y * (width + 1) + x + 1
                s[i] = s[above] + row
                t[i] = t[above] + rowT
                q[i] = q[above] + rowQ
            }
        }
        sums = s
        tones = t
        squares = q
    }

    /// The mean edge strength under `r` (image pixels), 0 (flat) to 1; past the image counts as flat.
    public func busyness(_ r: CGRect) -> CGFloat {
        let area = max(r.width * r.height / (cell * cell), 1)
        let x0 = min(max(Int(r.minX / cell), 0), width), x1 = min(max(Int((r.maxX / cell).rounded(.up)), 0), width)
        let y0 = min(max(Int(r.minY / cell), 0), height), y1 = min(max(Int((r.maxY / cell).rounded(.up)), 0), height)
        guard x1 > x0, y1 > y0 else { return 0 }
        let w = width + 1
        func total(_ a: [Double]) -> Double { a[y1 * w + x1] - a[y0 * w + x1] - a[y1 * w + x0] + a[y0 * w + x0] }
        let cells = Double((x1 - x0) * (y1 - y0))
        let mean = total(tones) / cells
        let spread = sqrt(max(total(squares) / cells - mean * mean, 0))
        // Past the image counts as flat: scale the inside's busyness by how much of `r` it covers.
        let inside = CGFloat(cells) / area
        return (CGFloat(total(sums) / cells) + 1.5 * CGFloat(spread)) * min(inside, 1)
    }
}
