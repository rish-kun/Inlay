import CoreGraphics
import Foundation

/// Sketchy, hand-drawn versions of paths. Deterministic: the same seed always gives the
/// same wobble, so an annotation looks identical on screen, after undo and in export.
public enum HandDrawn {
    /// `path` resampled every ~6 units and nudged perpendicular to itself by up to
    /// `amplitude`, with the nudges varying smoothly along the stroke.
    public static func path(_ path: CGPath, seed: UInt64, amplitude: CGFloat) -> CGPath {
        var rng = SplitMix64(seed: seed)
        let out = CGMutablePath()
        for sub in subpaths(of: path) {
            let pts = resample(sub.points, spacing: 6)
            guard pts.count > 1 else { continue }
            // One random offset every 4 samples, linearly blended in between.
            let anchors = (0...(pts.count / 4 + 1)).map { _ in CGFloat(rng.unit() * 2 - 1) * amplitude }
            var moved: [CGPoint] = []
            for (i, p) in pts.enumerated() {
                let prev = pts[max(i - 1, 0)], next = pts[min(i + 1, pts.count - 1)]
                let dx = next.x - prev.x, dy = next.y - prev.y
                let len = max(hypot(dx, dy), 0.0001)
                let t = CGFloat(i) / 4, k = Int(t), f = t - CGFloat(k)
                var off = anchors[k] * (1 - f) + anchors[min(k + 1, anchors.count - 1)] * f
                if sub.closed, i == pts.count - 1 { off = anchors[0] }   // close the loop where it started
                moved.append(CGPoint(x: p.x - dy / len * off, y: p.y + dx / len * off))
            }
            // Smooth through the midpoints so the wobble has no corners.
            out.move(to: moved[0])
            for i in 1..<(moved.count - 1) {
                let mid = CGPoint(x: (moved[i].x + moved[i + 1].x) / 2, y: (moved[i].y + moved[i + 1].y) / 2)
                out.addQuadCurve(to: mid, control: moved[i])
            }
            out.addLine(to: moved[moved.count - 1])
        }
        return out
    }

    /// Two offset passes, for closed outlines (Shottr's sketchy rectangle look).
    public static func doublePass(_ path: CGPath, seed: UInt64, amplitude: CGFloat) -> CGPath {
        let out = CGMutablePath()
        out.addPath(Self.path(path, seed: seed, amplitude: amplitude))
        out.addPath(Self.path(path, seed: seed &+ 1, amplitude: amplitude))
        return out
    }

    /// A stable seed from an annotation id.
    public static func seed(_ id: UUID) -> UInt64 {
        let b = id.uuid
        return [b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7].reduce(0) { $0 << 8 | UInt64($1) }
    }

    // MARK: Flattening

    struct Subpath { var points: [CGPoint]; var closed: Bool }

    static func subpaths(of path: CGPath) -> [Subpath] {
        var result: [Subpath] = []
        var current: [CGPoint] = []
        var closed = false
        func flush() {
            if current.count > 1 { result.append(Subpath(points: current, closed: closed)) }
            current = []; closed = false
        }
        path.applyWithBlock { el in
            let e = el.pointee
            let last = current.last ?? .zero
            switch e.type {
            case .moveToPoint:
                flush(); current = [e.points[0]]
            case .addLineToPoint:
                current.append(e.points[0])
            case .addQuadCurveToPoint:
                let c = e.points[0], p = e.points[1]
                for i in 1...12 {
                    let t = CGFloat(i) / 12, u = 1 - t
                    current.append(CGPoint(x: u * u * last.x + 2 * u * t * c.x + t * t * p.x, y: u * u * last.y + 2 * u * t * c.y + t * t * p.y))
                }
            case .addCurveToPoint:
                let c1 = e.points[0], c2 = e.points[1], p = e.points[2]
                for i in 1...16 {
                    let t = CGFloat(i) / 16, u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    current.append(CGPoint(x: a * last.x + b * c1.x + c * c2.x + d * p.x, y: a * last.y + b * c1.y + c * c2.y + d * p.y))
                }
            case .closeSubpath:
                if let first = current.first { current.append(first) }
                closed = true
                flush()
            @unknown default:
                break
            }
        }
        flush()
        return result
    }

    static func resample(_ pts: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard var prev = pts.first else { return [] }
        var out = [prev]
        var carry: CGFloat = 0
        for p in pts.dropFirst() {
            var seg = hypot(p.x - prev.x, p.y - prev.y)
            var start = prev
            while carry + seg >= spacing {
                let k = (spacing - carry) / seg
                let q = CGPoint(x: start.x + (p.x - start.x) * k, y: start.y + (p.y - start.y) * k)
                out.append(q)
                seg -= spacing - carry
                start = q
                carry = 0
            }
            carry += seg
            prev = p
        }
        if let last = pts.last, out.last != last { out.append(last) }
        return out
    }
}

/// Small, fast, seedable PRNG (SplitMix64).
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in 0..<1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
