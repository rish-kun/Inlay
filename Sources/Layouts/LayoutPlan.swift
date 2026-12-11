import Annotations
import CoreGraphics

/// How several images are arranged into one.
public enum LayoutKind: String, CaseIterable, Codable, Sendable {
    /// Uniform cells in rows, each image fitted into its cell.
    case grid
    /// Columns of equal width; each image keeps its aspect and goes into the shortest column so
    /// far. Cards of different lengths (posts, messages) pack without empty cells.
    case masonry
    /// One strip, every image the same height.
    case row
    /// One strip, every image the same width.
    case column
    /// Overlapping cards, tops in step, each one further back a little up, to the right and turned: a fanned deck.
    case stack

    public var title: String {
        switch self {
        case .grid: "Grid"
        case .masonry: "Masonry"
        case .row: "Row"
        case .column: "Column"
        case .stack: "Stack"
        }
    }

    /// Whether the column count applies.
    public var hasColumns: Bool { self == .grid || self == .masonry }
}

/// Where an image sits in a grid cell of a different shape.
public enum LayoutAlignment: String, CaseIterable, Codable, Sendable {
    case top, center, bottom
}

/// What the tiles sit on.
public enum LayoutBackground: Hashable, Sendable {
    case transparent
    /// A backdrop fill: a solid colour, a gradient or a mesh (pictures aren't drawn here).
    case fill(Backdrop.Fill)
    /// A backdrop's background drawn from a picture: a stored photo, a built-in scene, or any
    /// fill with a finish (`BackgroundPicture`), prepared in the layout's shape.
    case backdrop(Backdrop)
}

/// Everything about a layout but its images. Lengths are in points; the output's pixels per point
/// come from the images (`LayoutPlan.scale`).
public struct LayoutOptions: Hashable, Sendable {
    public var kind: LayoutKind
    /// Grid and masonry columns; nil picks them from the number of images (`autoColumns`).
    public var columns: Int?
    /// Between tiles.
    public var gap: CGFloat
    /// Around the tiles, to the picture's edge.
    public var padding: CGFloat
    /// Each tile's corners.
    public var cornerRadius: CGFloat
    /// Each tile's drop shadow, 0…1 (as a backdrop's).
    public var shadow: Double
    public var background: LayoutBackground
    /// Grid only: where an image shorter than its cell sits in it.
    public var alignment: LayoutAlignment
    /// Stack only: how far the backmost card is turned, in degrees (clockwise); the cards between
    /// turn in proportion.
    public var rotation: CGFloat
    /// The widest the picture may be, padding included; the tiles shrink to fit. Nil: no limit.
    public var maxWidth: CGFloat?
    /// Grows the shorter side of the picture to this aspect, the tiles centred.
    public var aspect: Backdrop.Aspect

    public init(kind: LayoutKind = .grid, columns: Int? = nil, gap: CGFloat = 24, padding: CGFloat = 48, cornerRadius: CGFloat = 12,
                shadow: Double = 0.3, background: LayoutBackground = .transparent, alignment: LayoutAlignment = .center,
                rotation: CGFloat = 4, maxWidth: CGFloat? = nil, aspect: Backdrop.Aspect = .free) {
        self.kind = kind
        self.columns = columns
        self.gap = gap
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.background = background
        self.alignment = alignment
        self.rotation = rotation
        self.maxWidth = maxWidth
        self.aspect = aspect
    }
}

/// One image's place in the picture, in output pixels (top-left origin): its rect before it's
/// turned, and the turn about the rect's centre (degrees, clockwise; only a stack turns).
public struct LayoutTile: Equatable, Sendable {
    public var frame: CGRect
    public var rotation: CGFloat
    public init(frame: CGRect, rotation: CGFloat = 0) {
        self.frame = frame
        self.rotation = rotation
    }
}

/// Where everything goes, before anything is drawn.
public struct LayoutPlan: Equatable, Sendable {
    /// The picture, in pixels.
    public var canvas: CGSize
    /// Output pixels per point: the largest of the images' (so no Retina image is scaled down),
    /// lower only where the picture would pass `LayoutEngine.maxOutputPixels`.
    public var scale: CGFloat
    /// In the images' order.
    public var tiles: [LayoutTile]
    /// The columns a grid or masonry used.
    public var columns: Int?
}

/// The geometry of layouts: pure, deterministic, no drawing (`LayoutRenderer` draws a plan).
public enum LayoutEngine {
    /// As `EditorDocument.maxOutputPixels`: a bigger picture is drawn at fewer pixels per point.
    public static let maxOutputPixels: CGFloat = 100_000_000
    /// Inputs past this many are refused by the callers.
    public static let maxImages = 64

    /// Columns for `count` images when none are asked for: a strip for up to three, then about
    /// square for a grid; masonry stays narrower, as its columns run long.
    public static func autoColumns(_ count: Int, kind: LayoutKind) -> Int {
        guard count > 3 else { return max(count, 1) }
        switch kind {
        case .masonry: return count <= 4 ? 2 : count <= 9 ? 3 : 4
        default: return Int(Double(count).squareRoot().rounded(.up))
        }
    }

    /// The plan for images of `sizes` (pixels), each at its own `scales` (pixels per point).
    public static func plan(sizes: [CGSize], scales: [CGFloat], options o: LayoutOptions) -> LayoutPlan {
        let n = sizes.count
        guard n > 0 else { return LayoutPlan(canvas: CGSize(width: 1, height: 1), scale: 1, tiles: [], columns: nil) }
        let points = zip(sizes, scales).map { s, k -> CGSize in
            let k = max(k, 0.01)
            return CGSize(width: max(s.width, 1) / k, height: max(s.height, 1) / k)
        }
        let columns = o.kind.hasColumns ? min(max(o.columns ?? autoColumns(n, kind: o.kind), 1), n) : nil
        let gap = max(o.gap, 0), pad = max(o.padding, 0)

        // The base length: tiles share a width (or a row's height) near the middle of the images'
        // own, so a small one isn't stretched far nor a large one shrunk far.
        var base = o.kind == .row ? median(points.map(\.height)) : median(points.map(\.width))
        var arranged = arrange(points, kind: o.kind, base: base, gap: gap, columns: columns ?? 1, options: o)
        if let maxWidth = o.maxWidth, arranged.size.width + 2 * pad > maxWidth {
            // The widest base that fits (the width only grows with it).
            let target = max(maxWidth - 2 * pad, 1)
            var lo: CGFloat = 0, hi = base
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                if arrange(points, kind: o.kind, base: mid, gap: gap, columns: columns ?? 1, options: o).size.width <= target { lo = mid } else { hi = mid }
            }
            base = max(lo, 1)
            arranged = arrange(points, kind: o.kind, base: base, gap: gap, columns: columns ?? 1, options: o)
        }

        // Padding, then the aspect grows the shorter side (as a backdrop's does), the tiles centred.
        var canvas = CGSize(width: arranged.size.width + 2 * pad, height: arranged.size.height + 2 * pad)
        let block = canvas
        if let ratio = o.aspect.ratio {
            if canvas.width / canvas.height < ratio { canvas.width = canvas.height * ratio } else { canvas.height = canvas.width / ratio }
        }
        let origin = CGPoint(x: (canvas.width - block.width) / 2 + pad, y: (canvas.height - block.height) / 2 + pad)

        // Pixels: the largest scale among the images, lower if the picture would pass the cap.
        var scale = scales.max() ?? 1
        if canvas.width * canvas.height * scale * scale > maxOutputPixels {
            scale = (maxOutputPixels / (canvas.width * canvas.height)).squareRoot()
        }
        func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() }
        let tiles = arranged.tiles.map { t -> LayoutTile in
            let r = t.frame.offsetBy(dx: origin.x, dy: origin.y)
            let x0 = px(r.minX), y0 = px(r.minY)
            return LayoutTile(frame: CGRect(x: x0, y: y0, width: max(px(r.maxX) - x0, 1), height: max(px(r.maxY) - y0, 1)), rotation: t.rotation)
        }
        let size = CGSize(width: max(px(canvas.width), 1), height: max(px(canvas.height), 1))
        return LayoutPlan(canvas: size, scale: scale, tiles: tiles, columns: columns)
    }

    /// The tiles in points from (0, 0), and the size they take.
    static func arrange(_ p: [CGSize], kind: LayoutKind, base: CGFloat, gap: CGFloat, columns: Int,
                        options o: LayoutOptions) -> (tiles: [LayoutTile], size: CGSize) {
        func aspect(_ s: CGSize) -> CGFloat { s.height / s.width }
        switch kind {
        case .grid:
            // Every cell the base wide and as tall as the middle aspect makes it.
            let cell = CGSize(width: base, height: base * median(p.map(aspect)))
            let rows = (p.count + columns - 1) / columns
            let width = CGFloat(columns) * cell.width + CGFloat(columns - 1) * gap
            let tiles = p.enumerated().map { i, s -> LayoutTile in
                let row = i / columns, col = i % columns
                // A last row that isn't full is centred.
                let inRow = row == rows - 1 ? p.count - row * columns : columns
                let rowWidth = CGFloat(inRow) * cell.width + CGFloat(inRow - 1) * gap
                let cellX = (width - rowWidth) / 2 + CGFloat(col) * (cell.width + gap)
                let cellY = CGFloat(row) * (cell.height + gap)
                let k = min(cell.width / s.width, cell.height / s.height)
                let fit = CGSize(width: s.width * k, height: s.height * k)
                let y = switch o.alignment {
                case .top: cellY
                case .center: cellY + (cell.height - fit.height) / 2
                case .bottom: cellY + cell.height - fit.height
                }
                return LayoutTile(frame: CGRect(x: cellX + (cell.width - fit.width) / 2, y: y, width: fit.width, height: fit.height))
            }
            return (tiles, CGSize(width: width, height: CGFloat(rows) * cell.height + CGFloat(rows - 1) * gap))

        case .masonry:
            var heights = [CGFloat](repeating: 0, count: columns)
            let tiles = p.map { s -> LayoutTile in
                // The shortest column; the leftmost of equals.
                let col = heights.indices.min { heights[$0] < heights[$1] || (heights[$0] == heights[$1] && $0 < $1) } ?? 0
                let h = base * aspect(s)
                let frame = CGRect(x: CGFloat(col) * (base + gap), y: heights[col], width: base, height: h)
                heights[col] += h + gap
                return LayoutTile(frame: frame)
            }
            let used = heights.filter { $0 > 0 }
            return (tiles, CGSize(width: CGFloat(columns) * base + CGFloat(columns - 1) * gap, height: max((used.max() ?? gap) - gap, 1)))

        case .row:
            var x: CGFloat = 0
            let tiles = p.map { s -> LayoutTile in
                let w = base / aspect(s)
                defer { x += w + gap }
                return LayoutTile(frame: CGRect(x: x, y: 0, width: w, height: base))
            }
            return (tiles, CGSize(width: x - gap, height: base))

        case .column:
            var y: CGFloat = 0
            let tiles = p.map { s -> LayoutTile in
                let h = base * aspect(s)
                defer { y += h + gap }
                return LayoutTile(frame: CGRect(x: 0, y: y, width: base, height: h))
            }
            return (tiles, CGSize(width: base, height: y - gap))

        case .stack:
            // The first card in front; each one behind it steps up and to the right, by the gap and
            // a little of the card's own size, turned a little more.
            let step = CGVector(dx: gap + 0.04 * base, dy: 0.6 * (gap + 0.04 * base))
            let last = CGFloat(max(p.count - 1, 1))
            var cards: [(center: CGPoint, size: CGSize, angle: CGFloat)] = []
            for (k, s) in p.enumerated() {
                // Tops in step, so cards of different lengths still fan evenly from the top.
                let size = CGSize(width: base, height: base * aspect(s))
                cards.append((CGPoint(x: CGFloat(k) * step.dx, y: -CGFloat(k) * step.dy + size.height / 2), size, o.rotation * CGFloat(k) / last))
            }
            // What each card covers once turned, so nothing turned is cut off.
            var bounds = CGRect.null
            for c in cards {
                let t = c.angle * .pi / 180
                let hw = abs(c.size.width / 2 * cos(t)) + abs(c.size.height / 2 * sin(t))
                let hh = abs(c.size.width / 2 * sin(t)) + abs(c.size.height / 2 * cos(t))
                bounds = bounds.union(CGRect(x: c.center.x - hw, y: c.center.y - hh, width: 2 * hw, height: 2 * hh))
            }
            let tiles = cards.map { c in
                LayoutTile(frame: CGRect(x: c.center.x - c.size.width / 2 - bounds.minX, y: c.center.y - c.size.height / 2 - bounds.minY,
                                         width: c.size.width, height: c.size.height), rotation: c.angle)
            }
            return (tiles, bounds.size)
        }
    }

    /// The middle value (the mean of the middle two for an even count).
    static func median(_ v: [CGFloat]) -> CGFloat {
        let s = v.sorted()
        guard !s.isEmpty else { return 1 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
