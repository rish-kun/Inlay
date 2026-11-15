import Foundation

public enum ScrollDirection: Sendable { case down, up }

/// How the current frame relates to the previous one: the content moved `shift` rows
/// (up when scrolling down, down when scrolling up). `stickyTop`/`stickyBottom` are the
/// unchanged bands (fixed headers and footers).
public struct ScrollMatch: Equatable, Sendable {
    public var shift: Int
    public var stickyTop: Int
    public var stickyBottom: Int
    public var error: Double
    public init(shift: Int, stickyTop: Int, stickyBottom: Int, error: Double) {
        self.shift = shift
        self.stickyTop = stickyTop
        self.stickyBottom = stickyBottom
        self.error = error
    }
}

/// Finds how far a page scrolled between two frames: row-mean cross-correlation for a few
/// candidates, then exact row comparison. Columns that didn't change (fixed sidebars) are
/// ignored, and overlaps without texture are never trusted.
public enum ScrollMatcher {
    static let maxError = 6.0
    static let minTexture = 2.0

    public static func match(previous p: LumaProfile, current c: LumaProfile, direction: ScrollDirection, expected: Int? = nil) -> ScrollMatch? {
        guard p.columns == c.columns, p.height == c.height, p.height > 0 else { return nil }
        let h = p.height, cols = p.columns
        return p.rows.withUnsafeBufferPointer { pr in
            c.rows.withUnsafeBufferPointer { cr in
                // Columns that changed somewhere; static ones (sidebars, margins) carry no motion.
                var mask: [Int] = []
                for k in 0..<cols {
                    var d = 0
                    for y in 0..<h { d += abs(Int(pr[y * cols + k]) - Int(cr[y * cols + k])) }
                    if Double(d) / Double(h) >= 0.5 { mask.append(k) }
                }
                guard !mask.isEmpty else { return ScrollMatch(shift: 0, stickyTop: h, stickyBottom: 0, error: 0) }

                func rowDiff(_ py: Int, _ cy: Int) -> Double {
                    var d = 0
                    for k in mask { d += abs(Int(pr[py * cols + k]) - Int(cr[cy * cols + k])) }
                    return Double(d) / Double(mask.count)
                }
                var top = 0
                while top < h, rowDiff(top, top) <= 2 { top += 1 }
                var bottom = 0
                while bottom < h - top, rowDiff(h - 1 - bottom, h - 1 - bottom) <= 2 { bottom += 1 }
                let band = h - top - bottom
                guard band >= 32 else { return ScrollMatch(shift: 0, stickyTop: top, stickyBottom: bottom, error: 0) }

                var pm = [Double](repeating: 0, count: h), cm = [Double](repeating: 0, count: h)
                for y in 0..<h {
                    var a = 0, b = 0
                    for k in mask { a += Int(pr[y * cols + k]); b += Int(cr[y * cols + k]) }
                    pm[y] = Double(a) / Double(mask.count)
                    cm[y] = Double(b) / Double(mask.count)
                }
                let minOverlap = max(16, band / 5)
                var lo = 1, hi = band - minOverlap
                if let expected, expected > 0 {
                    lo = max(lo, Int(Double(expected) * 0.6))
                    hi = min(hi, Int(Double(expected) * 1.4))
                }
                guard hi >= lo else { return nil }
                // Down: current row y shows what the previous frame had at y + s. Up: the reverse.
                let down = direction == .down
                func pair(_ s: Int, _ i: Int) -> (prev: Int, cur: Int) { down ? (top + i + s, top + i) : (top + i, top + i + s) }
                // Coarse: row means, every other row (cheap; it only shortlists candidates).
                var coarse: [(s: Int, score: Double)] = []
                coarse.reserveCapacity(hi - lo + 1)
                pm.withUnsafeBufferPointer { pmp in
                    cm.withUnsafeBufferPointer { cmp in
                        for s in lo...hi {
                            let n = band - s
                            let pBase = down ? top + s : top, cBase = down ? top : top + s
                            var d = 0.0, i = 0
                            while i < n { d += abs(pmp[pBase + i] - cmp[cBase + i]); i += 2 }
                            coarse.append((s, d / Double((n + 1) / 2)))
                        }
                    }
                }
                // Best five, ties to the larger overlap (smaller shift); then exact rows.
                let candidates = coarse.sorted { $0.score != $1.score ? $0.score < $1.score : $0.s < $1.s }.prefix(5)
                var best: (s: Int, error: Double)?
                mask.withUnsafeBufferPointer { mk in
                    for cand in candidates {
                        let n = band - cand.s
                        let pBase = down ? top + cand.s : top, cBase = down ? top : top + cand.s
                        var d = 0
                        for i in 0..<n {
                            let po = (pBase + i) * cols, co = (cBase + i) * cols
                            for k in mk { d += abs(Int(pr[po + k]) - Int(cr[co + k])) }
                        }
                        let e = Double(d) / Double(n * mk.count)
                        if best == nil || e < best!.error || (e == best!.error && cand.s < best!.s) { best = (cand.s, e) }
                    }
                }
                guard let best, best.error <= maxError else { return nil }
                // A blank overlap matches at any shift; require texture where it matched.
                let n = band - best.s
                var mean = 0.0, sq = 0.0
                for i in 0..<n { let v = cm[pair(best.s, i).cur]; mean += v; sq += v * v }
                mean /= Double(n)
                guard sq / Double(n) - mean * mean >= minTexture else { return nil }
                return ScrollMatch(shift: best.s, stickyTop: top, stickyBottom: bottom, error: best.error)
            }
        }
    }
}
