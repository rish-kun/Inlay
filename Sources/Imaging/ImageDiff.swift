import CoreGraphics

// Before and after: which pixels changed between two images, grouped into boxes. Pure and
// deterministic (no AppKit, no randomness, no threads), so the CLI, the Compare window and the
// tests all get the same answer for the same pixels.
//
// Two steps, so a threshold slider is cheap: `ImageDiff.prepare` draws both images into one
// canvas and keeps each pixel's largest channel difference (one byte a pixel); `regions` then
// thresholds that map and groups what's left, without touching the images again.

/// How two images of different sizes are lined up.
public enum DiffAlignment: String, Sendable, CaseIterable {
    /// Both from the top-left corner (a page that grew at the bottom keeps its top aligned).
    case topLeft = "top-left"
    /// Centred on each other.
    case center
    /// The after image stretched to the before image's size.
    case scale
}

/// Where each image sits in the comparison canvas, in pixels, top-left origin, y down.
public struct DiffGeometry: Equatable, Sendable {
    public var canvas: CGSize
    public var before: CGRect
    public var after: CGRect

    public init(before b: CGSize, after a: CGSize, alignment: DiffAlignment) {
        switch alignment {
        case .scale:
            canvas = b
            before = CGRect(origin: .zero, size: b)
            after = CGRect(origin: .zero, size: b)
        case .topLeft:
            canvas = CGSize(width: max(b.width, a.width), height: max(b.height, a.height))
            before = CGRect(origin: .zero, size: b)
            after = CGRect(origin: .zero, size: a)
        case .center:
            let c = CGSize(width: max(b.width, a.width), height: max(b.height, a.height))
            canvas = c
            // Whole pixels, so nothing is resampled; an odd difference leaves the extra pixel on the right/bottom.
            before = CGRect(x: ((c.width - b.width) / 2).rounded(.down), y: ((c.height - b.height) / 2).rounded(.down), width: b.width, height: b.height)
            after = CGRect(x: ((c.width - a.width) / 2).rounded(.down), y: ((c.height - a.height) / 2).rounded(.down), width: a.width, height: a.height)
        }
    }
}

/// What counts as a change, and how changes group.
public struct DiffOptions: Equatable, Sendable {
    /// A pixel changed when one of its channels (red, green, blue or alpha) moved by more than
    /// this, 0–255. The default ignores antialiasing and colour-management noise but catches any
    /// real edit; 0 reports every changed bit.
    public var threshold: Int = 24
    /// Regions with fewer changed pixels than this are dropped as specks.
    public var minArea: Int = 8
    /// Changes this many pixels apart or closer join into one box (a changed line of text is one
    /// region, not a box per letter).
    public var mergeDistance: Int = 8
    public var alignment: DiffAlignment = .topLeft

    public init(threshold: Int = 24, minArea: Int = 8, mergeDistance: Int = 8, alignment: DiffAlignment = .topLeft) {
        self.threshold = threshold
        self.minArea = minArea
        self.mergeDistance = mergeDistance
        self.alignment = alignment
    }
}

/// One box of change, in canvas pixels (top-left origin), and how many changed pixels it holds.
public struct DiffRegion: Equatable, Sendable {
    public var rect: CGRect
    public var pixels: Int
    public init(rect: CGRect, pixels: Int) {
        self.rect = rect
        self.pixels = pixels
    }
}

/// The answer.
public struct DiffResult: Equatable, Sendable {
    public var geometry: DiffGeometry
    public var beforeSize: CGSize
    public var afterSize: CGSize
    /// Changed pixels inside the regions kept (specks below `minArea` don't count).
    public var changedPixels: Int
    public var regions: [DiffRegion]
    public var options: DiffOptions

    public var width: Int { Int(geometry.canvas.width) }
    public var height: Int { Int(geometry.canvas.height) }
    public var sizeMismatch: Bool { beforeSize != afterSize }
    /// Nothing changed beyond the threshold and min area, and the sizes match.
    public var identical: Bool { regions.isEmpty && !sizeMismatch }
    /// Changed pixels as a percentage of the canvas, rounded to 3 decimals so the JSON is stable.
    public var changedPercent: Double {
        let total = max(width * height, 1)
        return (Double(changedPixels) * 100 / Double(total) * 1000).rounded() / 1000
    }
}

/// Both images in one canvas and each pixel's difference; reused while only the options change.
public final class PreparedDiff: @unchecked Sendable {
    public let geometry: DiffGeometry
    public let beforeSize: CGSize
    public let afterSize: CGSize
    public let alignment: DiffAlignment
    /// Per canvas pixel, row-major from the top: the largest channel difference, 0–255.
    let delta: [UInt8]
    public let width: Int
    public let height: Int

    init(geometry: DiffGeometry, beforeSize: CGSize, afterSize: CGSize, alignment: DiffAlignment, delta: [UInt8]) {
        self.geometry = geometry
        self.beforeSize = beforeSize
        self.afterSize = afterSize
        self.alignment = alignment
        self.delta = delta
        width = Int(geometry.canvas.width)
        height = Int(geometry.canvas.height)
    }

    /// A pixel's difference (tests and the difference view).
    public func delta(x: Int, y: Int) -> UInt8 { delta[y * width + x] }

    /// Changed pixels as a mask, row-major from the top: 255 changed, 0 not.
    public func mask(threshold: Int) -> [UInt8] {
        let t = UInt8(clamping: max(threshold, 0))
        return delta.map { $0 > t ? 255 : 0 }
    }
}

public enum ImageDiff {
    /// The largest canvas compared, in pixels (about two 8K screens side by side); past it,
    /// `prepare` returns nil rather than allocate gigabytes.
    public static let maxPixels = 120_000_000

    /// Compares `before` and `after` in one go.
    public static func compare(_ before: CGImage, _ after: CGImage, options: DiffOptions = DiffOptions()) -> DiffResult? {
        prepare(before, after, alignment: options.alignment).map { regions($0, options: options) }
    }

    /// Draws both images into one canvas (sRGB, 8 bits, as `alignment` lines them up) and keeps
    /// each pixel's largest channel difference. Where only one image covers the canvas the other
    /// counts as transparent, so a page that grew shows its new part as changed.
    public static func prepare(_ before: CGImage, _ after: CGImage, alignment: DiffAlignment) -> PreparedDiff? {
        let bSize = CGSize(width: before.width, height: before.height), aSize = CGSize(width: after.width, height: after.height)
        let g = DiffGeometry(before: bSize, after: aSize, alignment: alignment)
        let w = Int(g.canvas.width), h = Int(g.canvas.height)
        guard w > 0, h > 0, w * h <= maxPixels,
              let b = pixels(before, in: g.before, canvas: g.canvas), let a = pixels(after, in: g.after, canvas: g.canvas) else { return nil }
        var delta = [UInt8](repeating: 0, count: w * h)
        b.withUnsafeBufferPointer { bp in
            a.withUnsafeBufferPointer { ap in
                delta.withUnsafeMutableBufferPointer { dp in
                    for i in 0..<(w * h) {
                        let x = bp[i], y = ap[i]
                        // Most pixels of a before/after pair are the same: one compare decides them.
                        if x == y { continue }
                        var m: UInt32 = 0
                        for shift in stride(from: UInt32(0), to: 32, by: 8) {
                            let p = (x >> shift) & 0xFF, q = (y >> shift) & 0xFF
                            let d = p > q ? p - q : q - p
                            if d > m { m = d }
                        }
                        dp[i] = UInt8(m)
                    }
                }
            }
        }
        return PreparedDiff(geometry: g, beforeSize: bSize, afterSize: aSize, alignment: alignment, delta: delta)
    }

    /// `image` drawn at `rect` in a transparent canvas, as 32-bit RGBA words row-major from the top.
    static func pixels(_ image: CGImage, in rect: CGRect, canvas: CGSize) -> [UInt32]? {
        let w = Int(canvas.width), h = Int(canvas.height)
        var buffer = [UInt32](repeating: 0, count: w * h)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            // Both images go through the same sRGB context, so a P3 capture and an sRGB file of
            // the same screen compare equal instead of differing everywhere by a few levels.
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = rect.size == CGSize(width: image.width, height: image.height) ? .none : .high
            ctx.setBlendMode(.copy)
            // CG's origin is bottom-left; the canvas rects are top-left.
            ctx.draw(image, in: CGRect(x: rect.minX, y: canvas.height - rect.maxY, width: rect.width, height: rect.height))
            return true
        }
        return ok ? buffer : nil
    }

    /// The regions of `prepared` under `options` (its alignment is the one prepared with).
    public static func regions(_ prepared: PreparedDiff, options: DiffOptions) -> DiffResult {
        let w = prepared.width, h = prepared.height
        let t = UInt8(clamping: max(0, min(options.threshold, 255)))
        let merge = max(0, options.mergeDistance)
        // Changed pixels are gathered in small cells first: each cell keeps its exact changed-pixel
        // bounds and count, and neighbouring cells join. That bounds the work and memory by the
        // canvas size / cell², whatever the noise, and keeps boxes pixel-exact.
        let cell = max(2, min(4, (merge + 1) / 2))
        let cw = (w + cell - 1) / cell, ch = (h + cell - 1) / cell
        var count = [Int32](repeating: 0, count: cw * ch)
        // Bounds within the canvas, kept per cell; only read where count > 0.
        var minX = [Int32](repeating: 0, count: cw * ch), minY = minX, maxX = minX, maxY = minX
        prepared.delta.withUnsafeBufferPointer { d in
            for y in 0..<h {
                let row = y * w, cy = (y / cell) * cw
                var x = 0
                while x < w {
                    if d[row + x] > t {
                        let c = cy + x / cell
                        if count[c] == 0 {
                            minX[c] = Int32(x); maxX[c] = Int32(x); minY[c] = Int32(y); maxY[c] = Int32(y)
                        } else {
                            if Int32(x) < minX[c] { minX[c] = Int32(x) }
                            if Int32(x) > maxX[c] { maxX[c] = Int32(x) }
                            maxY[c] = Int32(y)   // rows are visited top to bottom
                        }
                        count[c] += 1
                    }
                    x += 1
                }
            }
        }

        // Connected cells (8-neighbours), labelled with a stack-based flood fill in scan order, so
        // labels and therefore output order are deterministic.
        var label = [Int32](repeating: -1, count: cw * ch)
        var boxes: [(r: CGRect, n: Int)] = []
        var stack: [Int] = []
        for start in 0..<(cw * ch) where count[start] > 0 && label[start] < 0 {
            let id = Int32(boxes.count)
            var bx0 = Int32.max, by0 = Int32.max, bx1 = Int32.min, by1 = Int32.min, n = 0
            label[start] = id
            stack.append(start)
            while let c = stack.popLast() {
                bx0 = min(bx0, minX[c]); by0 = min(by0, minY[c]); bx1 = max(bx1, maxX[c]); by1 = max(by1, maxY[c])
                n += Int(count[c])
                let cx = c % cw, cy = c / cw
                for ny in max(cy - 1, 0)...min(cy + 1, ch - 1) {
                    for nx in max(cx - 1, 0)...min(cx + 1, cw - 1) {
                        let k = ny * cw + nx
                        if count[k] > 0 && label[k] < 0 {
                            label[k] = id
                            stack.append(k)
                        }
                    }
                }
            }
            boxes.append((CGRect(x: Int(bx0), y: Int(by0), width: Int(bx1 - bx0) + 1, height: Int(by1 - by0) + 1), n))
        }

        let merged = mergeBoxes(boxes, distance: merge)
        let kept = merged.filter { $0.n >= max(options.minArea, 1) }
            .sorted { ($0.r.minY, $0.r.minX) < ($1.r.minY, $1.r.minX) }
        return DiffResult(geometry: prepared.geometry, beforeSize: prepared.beforeSize, afterSize: prepared.afterSize,
                          changedPixels: kept.reduce(0) { $0 + $1.n },
                          regions: kept.map { DiffRegion(rect: $0.r, pixels: $0.n) },
                          options: DiffOptions(threshold: Int(t), minArea: options.minArea, mergeDistance: merge, alignment: prepared.alignment))
    }

    /// Joins boxes whose gap (on both axes) is at most `distance`, until none are that close.
    /// A sweep along x keeps it near-linear for the usual handful of boxes, and bounded for many.
    static func mergeBoxes(_ input: [(r: CGRect, n: Int)], distance: Int) -> [(r: CGRect, n: Int)] {
        var boxes = input
        let d = CGFloat(distance)
        var changed = true
        while changed && boxes.count > 1 {
            changed = false
            boxes.sort { ($0.r.minX, $0.r.minY) < ($1.r.minX, $1.r.minY) }
            var alive = [Bool](repeating: true, count: boxes.count)
            for i in boxes.indices where alive[i] {
                var j = i + 1
                while j < boxes.count, boxes[j].r.minX <= boxes[i].r.maxX + d {
                    if alive[j] {
                        let a = boxes[i].r, b = boxes[j].r
                        let gapX = max(a.minX, b.minX) - min(a.maxX, b.maxX)
                        let gapY = max(a.minY, b.minY) - min(a.maxY, b.maxY)
                        if gapX <= d && gapY <= d {
                            boxes[i] = (a.union(b), boxes[i].n + boxes[j].n)
                            alive[j] = false
                            changed = true
                        }
                    }
                    j += 1
                }
            }
            boxes = boxes.indices.filter { alive[$0] }.map { boxes[$0] }
        }
        return boxes
    }
}
