import CoreGraphics

/// What the canvas shows past the image when annotations extend it.
public enum ExtendedCanvas: String, Sendable, CaseIterable {
    /// Each side's own background colour (`EdgeFill`): it reads as a larger capture of the same window.
    case imageBackground
    /// Transparent: a checkerboard in the editor, alpha in PNG, white in JPEG.
    case transparent
}

/// The colours that fill an extended canvas, read from the image's outermost pixels (in the image's
/// own RGB space, so the fill meets the image without a seam).
///
/// A side's colour is its most common colour (5 bits per channel, alpha 3), the exact mean of the
/// pixels in that bucket: a dark sidebar along one side doesn't tint the others, and a fill of one
/// colour has no streaks (edge pixels repeated outwards would make them). A side whose top colour
/// covers under `minShare` of it (a gradient, noise) takes the dominant colour of all four edges.
///
/// Panels along one side go on past its neighbours too: where a side's edge starts or ends with a
/// stretch of the neighbouring side's colour (a sidebar reaching the bottom edge, a title bar reaching
/// the left one), that stretch of its band takes the neighbour's colour. So a window with a sidebar,
/// extended down, gets a longer sidebar, not a light notch under it.
public struct EdgeFill: Equatable, Sendable {
    public enum Side: Int, Sendable, CaseIterable {
        case top, right, bottom, left
        /// The neighbour at this side's start (its left end, or its top end) and at its end.
        var neighbours: (start: Side, end: Side) { self == .top || self == .bottom ? (.left, .right) : (.top, .bottom) }
    }

    /// Indexed by `Side.rawValue`.
    public var sides: [RGBA8]
    /// Corner `i` (0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left): the side whose colour it takes.
    public var corners: [Side]
    /// For each side, how far from its start and from its end (whole image pixels) its band continues
    /// the neighbour there instead.
    public var leads: [CGFloat], trails: [CGFloat]

    public init(sides: [RGBA8], corners: [Side], leads: [CGFloat] = [0, 0, 0, 0], trails: [CGFloat] = [0, 0, 0, 0]) {
        self.sides = sides
        self.corners = corners
        self.leads = leads
        self.trails = trails
    }

    public subscript(side: Side) -> RGBA8 { sides[side.rawValue] }

    /// The share of its edge the top colour must cover to stand for that side.
    public static let minShare = 0.4
    /// How deep each side's strip is, in pixels.
    static let strip: CGFloat = 2
    /// A side's samples along it at most (nearest neighbour, so colours stay exact).
    static let maxSamples = 512

    /// Whether every side's colour is opaque (nothing shows through it).
    public var isOpaque: Bool { sides.allSatisfy { $0.a == 255 } }

    /// The most common colour of `px` and the share of `px` its bucket covers; nil when empty.
    public static func dominant(_ px: [RGBA8]) -> (color: RGBA8, share: Double)? {
        guard !px.isEmpty else { return nil }
        var buckets: [UInt32: (r: Int, g: Int, b: Int, a: Int, n: Int)] = [:]
        buckets.reserveCapacity(64)
        for p in px {
            let key = UInt32(p.r >> 3) << 13 | UInt32(p.g >> 3) << 8 | UInt32(p.b >> 3) << 3 | UInt32(p.a >> 5)
            var s = buckets[key] ?? (0, 0, 0, 0, 0)
            s.r += Int(p.r); s.g += Int(p.g); s.b += Int(p.b); s.a += Int(p.a); s.n += 1
            buckets[key] = s
        }
        // Ties go to the smaller key, so the pick never depends on dictionary order.
        let top = buckets.max { $0.value.n != $1.value.n ? $0.value.n < $1.value.n : $0.key > $1.key }!.value
        func mean(_ v: Int) -> UInt8 { UInt8((v + top.n / 2) / top.n) }
        return (RGBA8(r: mean(top.r), g: mean(top.g), b: mean(top.b), a: mean(top.a)), Double(top.n) / Double(px.count))
    }

    /// The fill for `rect` of `image` (top-left pixels; the crop the canvas grows from). Nil if
    /// `rect` holds none of the image.
    public static func measure(_ image: CGImage, in rect: CGRect) -> EdgeFill? {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let dx = min(strip, r.width), dy = min(strip, r.height)
        let strips = [CGRect(x: r.minX, y: r.minY, width: r.width, height: dy), CGRect(x: r.maxX - dx, y: r.minY, width: dx, height: r.height),
                      CGRect(x: r.minX, y: r.maxY - dy, width: r.width, height: dy), CGRect(x: r.minX, y: r.minY, width: dx, height: r.height)]
        var px: [[RGBA8]] = [], lines: [[RGBA8]] = []
        for (i, s) in strips.enumerated() {
            let p = PixelReader.sample(image, pixelRect: s, fitting: maxSamples, smooth: false, convertToSRGB: false)
            let (w, h) = PixelReader.fittedSize(s, maxSide: maxSamples)
            guard p.count == w * h else { return nil }
            px.append(p)
            // The outermost pixels along the side, from its start (samples are row-major).
            switch Side(rawValue: i)! {
            case .top: lines.append(Array(p[0..<w]))
            case .bottom: lines.append(Array(p[(h - 1) * w..<h * w]))
            case .left: lines.append((0..<h).map { p[$0 * w] })
            case .right: lines.append((0..<h).map { p[$0 * w + w - 1] })
            }
        }
        let lengths = [r.width, r.height, r.width, r.height]
        guard var fill = resolve(strips: px, lines: lines, lengths: lengths) else { return nil }
        // Sampled, a stretch's end is good to a sample (~3 px on a 1686 px edge): read the edge's own
        // pixels around it for the exact one, so a sidebar goes on at its own width.
        for side in Side.allCases {
            let i = side.rawValue, step = lengths[i] / CGFloat(lines[i].count)
            guard step > 1 else { continue }
            let (a, b) = side.neighbours
            if fill.leads[i] > 0 { fill.leads[i] = refined(image, r, side, fill.leads[i], fromEnd: false, colour: fill[a], step: step) }
            if fill.trails[i] > 0 {
                fill.trails[i] = min(refined(image, r, side, fill.trails[i], fromEnd: true, colour: fill[b], step: step), lengths[i] - fill.leads[i])
            }
        }
        return fill
    }

    /// The stretch of `side`'s edge (of `r`) about `approx` pixels long from its start (or end) that is
    /// `colour`, measured on the edge's own pixels within a few samples' `step` of its sampled end.
    private static func refined(_ image: CGImage, _ r: CGRect, _ side: Side, _ approx: CGFloat, fromEnd: Bool, colour: RGBA8, step: CGFloat) -> CGFloat {
        let length = side == .top || side == .bottom ? r.width : r.height
        let lo = max(0, (approx - 2 * step).rounded(.down)), hi = min(length, (approx + 2 * step).rounded(.up))
        // The window [lo, hi) counted from the start, or from the end.
        let a = fromEnd ? length - hi : lo, n = hi - lo
        let rect: CGRect = switch side {
        case .top: CGRect(x: r.minX + a, y: r.minY, width: n, height: 1)
        case .bottom: CGRect(x: r.minX + a, y: r.maxY - 1, width: n, height: 1)
        case .left: CGRect(x: r.minX, y: r.minY + a, width: 1, height: n)
        case .right: CGRect(x: r.maxX - 1, y: r.minY + a, width: 1, height: n)
        }
        var line = PixelReader.sample(image, pixelRect: rect, convertToSRGB: false)
        guard !line.isEmpty else { return approx }
        if fromEnd { line.reverse() }
        return lo + CGFloat(run(line, matching: colour))
    }

    /// The fill from each side's samples (top, right, bottom, left), the outermost of them along each
    /// side from its start, and the sides' lengths in pixels.
    static func resolve(strips px: [[RGBA8]], lines: [[RGBA8]], lengths: [CGFloat]) -> EdgeFill? {
        guard let all = dominant(px.flatMap { $0 }) else { return nil }
        let sides = px.map { p in dominant(p).flatMap { $0.share >= minShare ? $0.color : nil } ?? all.color }
        // A corner continues the adjacent side nearer to the image's own corner pixel: past a dark
        // sidebar's bottom-left corner, the dark left; past a title bar's top-left, the title bar.
        // Ties (the common uniform background) go to the left or right side.
        let adjacent: [(Side, Side)] = [(.left, .top), (.right, .top), (.right, .bottom), (.left, .bottom)]
        let cornerPixels = [lines[0].first, lines[0].last, lines[2].last, lines[2].first]
        let picks = adjacent.enumerated().map { i, pair -> Side in
            guard let c = cornerPixels[i] else { return pair.0 }
            return distance(c, sides[pair.1.rawValue]) < distance(c, sides[pair.0.rawValue]) ? pair.1 : pair.0
        }
        // How much of each side's edge, from either end, is its neighbour's colour (when that differs).
        func stretch(_ line: [RGBA8], _ own: RGBA8, _ other: RGBA8, length: CGFloat) -> CGFloat {
            guard !line.isEmpty, !close(own, other) else { return 0 }
            let n = run(line, matching: other)
            return n < 2 ? 0 : (CGFloat(n) / CGFloat(line.count) * length).rounded()
        }
        var leads: [CGFloat] = [], trails: [CGFloat] = []
        for side in Side.allCases {
            let i = side.rawValue, (a, b) = side.neighbours
            let lead = stretch(lines[i], sides[i], sides[a.rawValue], length: lengths[i])
            let trail = stretch(Array(lines[i].reversed()), sides[i], sides[b.rawValue], length: lengths[i])
            leads.append(lead)
            trails.append(min(trail, lengths[i] - lead))
        }
        return EdgeFill(sides: sides, corners: picks, leads: leads, trails: trails)
    }

    /// How many of `line`'s first samples are `c` (the end of the last match), over gaps of up to 2%
    /// (a row's highlight or a 1 px border cut by the edge).
    static func run(_ line: [RGBA8], matching c: RGBA8) -> Int {
        let gap = max(2, line.count / 50)
        var end = 0, miss = 0
        for (i, p) in line.enumerated() {
            if close(p, c) { end = i + 1; miss = 0 } else { miss += 1; if miss > gap { break } }
        }
        return end
    }

    /// Whether two colours are the same to the eye (each channel within 8).
    static func close(_ a: RGBA8, _ b: RGBA8) -> Bool {
        abs(Int(a.r) - Int(b.r)) <= 8 && abs(Int(a.g) - Int(b.g)) <= 8 && abs(Int(a.b) - Int(b.b)) <= 8 && abs(Int(a.a) - Int(b.a)) <= 8
    }

    static func distance(_ a: RGBA8, _ b: RGBA8) -> Int {
        func d(_ x: UInt8, _ y: UInt8) -> Int { (Int(x) - Int(y)) * (Int(x) - Int(y)) }
        return d(a.r, b.r) + d(a.g, b.g) + d(a.b, b.b) + d(a.a, b.a)
    }

    /// What to paint past `image` (the image's part of the canvas) within `canvas`, both in the same
    /// pixels: each side's band in its colour (its leading and trailing stretches in its neighbours'),
    /// each corner in its side's. Empty regions are left out.
    public func regions(canvas: CGRect, image shown: CGRect) -> [(rect: CGRect, color: RGBA8)] {
        guard !shown.isNull else { return [] }
        let xs = [canvas.minX, shown.minX, shown.maxX, canvas.maxX], ys = [canvas.minY, shown.minY, shown.maxY, canvas.maxY]
        var out: [(rect: CGRect, color: RGBA8)] = []
        func add(_ r: CGRect, _ side: Side) { if r.width > 0, r.height > 0 { out.append((r, self[side])) } }
        // The 3×3 grid around the image; corners first.
        for (c, r, side) in [(0, 0, corners[0]), (2, 0, corners[1]), (0, 2, corners[3]), (2, 2, corners[2])] {
            add(CGRect(x: xs[c], y: ys[r], width: xs[c + 1] - xs[c], height: ys[r + 1] - ys[r]), side)
        }
        // Each band in up to three parts along it: the start's neighbour, its own colour, the end's neighbour.
        for side in Side.allCases {
            let i = side.rawValue, (a, b) = side.neighbours
            let horizontal = side == .top || side == .bottom
            let lo = horizontal ? shown.minX : shown.minY, hi = horizontal ? shown.maxX : shown.maxY
            let cuts = [lo, lo + leads[i], hi - trails[i], hi]
            let across: (CGFloat, CGFloat) = switch side {
            case .top: (ys[0], ys[1])
            case .bottom: (ys[2], ys[3])
            case .left: (xs[0], xs[1])
            case .right: (xs[2], xs[3])
            }
            for (k, colour) in [a, side, b].enumerated() {
                let r = horizontal ? CGRect(x: cuts[k], y: across.0, width: cuts[k + 1] - cuts[k], height: across.1 - across.0)
                                   : CGRect(x: across.0, y: cuts[k], width: across.1 - across.0, height: cuts[k + 1] - cuts[k])
                add(r, colour)
            }
        }
        return out
    }

    /// `c` as a colour in `space` (the image's, whose values `measure` read).
    public static func cgColor(_ c: RGBA8, space: CGColorSpace) -> CGColor {
        let comps: [CGFloat] = [CGFloat(c.r) / 255, CGFloat(c.g) / 255, CGFloat(c.b) / 255, CGFloat(c.a) / 255]
        return CGColor(colorSpace: space, components: comps) ?? CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: comps[3])
    }
}
