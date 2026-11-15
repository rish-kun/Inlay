import CoreGraphics

/// Snapping to things in the screenshot: rect edges move onto nearby strong colour edges,
/// and a click can select the uniform region under it. Reads only small bands or a bounded
/// window of pixels, never the whole image.
public enum EdgeSnapper {
    /// Minimum edge strength (summed |ΔR|+|ΔG|+|ΔB| across the edge, averaged along it).
    static let threshold = 60

    /// `rect` with each edge moved independently onto the strongest colour edge within
    /// `radius` px, if that edge is clear (≥ threshold and at least twice what's at the
    /// current position). Edges land on pixel boundaries.
    public static func snap(_ rect: CGRect, in image: CGImage, radius: Int = 6) -> CGRect {
        let r = rect.standardized
        let ys = (Int(r.minY.rounded()), Int(r.maxY.rounded())), xs = (Int(r.minX.rounded()), Int(r.maxX.rounded()))
        let minX = snapEdge(image, vertical: true, at: xs.0, span: ys, radius: radius)
        let maxX = snapEdge(image, vertical: true, at: xs.1, span: ys, radius: radius)
        let minY = snapEdge(image, vertical: false, at: ys.0, span: xs, radius: radius)
        let maxY = snapEdge(image, vertical: false, at: ys.1, span: xs, radius: radius)
        guard let minX, let maxX, let minY, let maxY, maxX > minX, maxY > minY else { return rect }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The best boundary near `at` (a boundary `c` lies between pixels c-1 and c), or `at`.
    private static func snapEdge(_ image: CGImage, vertical: Bool, at: Int, span: (Int, Int), radius: Int) -> Int? {
        let along = vertical ? image.height : image.width, across = vertical ? image.width : image.height
        let s0 = max(0, min(span.0, span.1)), s1 = min(along, max(span.0, span.1))
        guard s1 - s0 >= 2 else { return at }
        let lo = max(1, at - radius), hi = min(across - 1, at + radius)
        guard hi >= lo else { return at }
        // The band of lines lo-1 ... hi, across the whole span.
        let band = vertical ? CGRect(x: lo - 1, y: s0, width: hi - lo + 2, height: s1 - s0)
                            : CGRect(x: s0, y: lo - 1, width: s1 - s0, height: hi - lo + 2)
        let px = PixelReader.sample(image, pixelRect: band)
        let bw = Int(band.width)
        guard px.count == bw * Int(band.height) else { return at }
        func strength(_ c: Int) -> Int {
            // Boundary between line c-1 and c, relative to the band.
            let k = c - (lo - 1)
            var total = 0, n = 0
            for t in 0..<(s1 - s0) {
                let a = vertical ? px[t * bw + k - 1] : px[(k - 1) * bw + t]
                let b = vertical ? px[t * bw + k] : px[k * bw + t]
                total += abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b))
                n += 1
            }
            return n > 0 ? total / n : 0
        }
        var best = at, bestStrength = -1
        for c in lo...hi {
            let s = strength(c)
            if s > bestStrength || (s == bestStrength && abs(c - at) < abs(best - at)) { best = c; bestStrength = s }
        }
        let current = (lo...hi).contains(at) ? strength(at) : 0
        return bestStrength >= threshold && bestStrength >= current * 2 ? best : at
    }

    /// The bounding box of the 4-connected region around `p` whose colour is within
    /// `tolerance` (per channel) of `p`'s, searched in a window of at most `limit`×`limit`
    /// px. Nil when the region reaches the window or image edge (it isn't a bounded
    /// object) or is smaller than 4×4.
    public static func floodBounds(at p: CGPoint, in image: CGImage, tolerance: Int = 12, limit: Int = 1200) -> CGRect? {
        let iw = image.width, ih = image.height
        let px = Int(p.x), py = Int(p.y)
        guard px >= 0, py >= 0, px < iw, py < ih else { return nil }
        let w = min(limit, iw), h = min(limit, ih)
        let wx = min(max(px - w / 2, 0), iw - w), wy = min(max(py - h / 2, 0), ih - h)
        // One VM-backed bitmap for the window (BGRA, matching captures: no conversion).
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: rgbColorSpace(for: image),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: -wx, y: wy + h - ih, width: iw, height: ih))
        let buf = data.assumingMemoryBound(to: UInt8.self)
        let sx = px - wx, sy = py - wy
        let si = (sy * w + sx) * 4
        let seed = (Int(buf[si]), Int(buf[si + 1]), Int(buf[si + 2]))
        @inline(__always) func matches(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return abs(Int(buf[i]) - seed.0) <= tolerance && abs(Int(buf[i + 1]) - seed.1) <= tolerance && abs(Int(buf[i + 2]) - seed.2) <= tolerance
        }
        var visited = [Bool](repeating: false, count: w * h)
        var stack = [(sx, sy)]
        var minX = sx, maxX = sx, minY = sy, maxY = sy
        // Scanline fill: the stack holds one seed per span, not one per pixel.
        while let (x, y) = stack.popLast() {
            guard !visited[y * w + x], matches(x, y) else { continue }
            var l = x, r = x
            while l > 0, !visited[y * w + l - 1], matches(l - 1, y) { l -= 1 }
            while r < w - 1, !visited[y * w + r + 1], matches(r + 1, y) { r += 1 }
            for i in l...r { visited[y * w + i] = true }
            minX = min(minX, l); maxX = max(maxX, r); minY = min(minY, y); maxY = max(maxY, y)
            for ny in [y - 1, y + 1] where ny >= 0 && ny < h {
                var i = l
                while i <= r {
                    if !visited[ny * w + i], matches(i, ny) {
                        stack.append((i, ny))
                        while i <= r, matches(i, ny) { i += 1 }
                    }
                    i += 1
                }
            }
        }
        guard minX > 0, minY > 0, maxX < w - 1, maxY < h - 1, maxX - minX >= 3, maxY - minY >= 3 else { return nil }
        return CGRect(x: wx + minX, y: wy + minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
