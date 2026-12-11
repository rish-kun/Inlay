import CoreGraphics
import Foundation

// The small toolkit the background finishes and the built-in scenes are drawn with: one float
// channel at a time (rows top first, sRGB-encoded 0…1), blurs made of box passes, and noise from an
// integer hash. Nothing reads a clock or a random source, so the same input gives the same pixels.

/// One channel of floats, shared across the threads of a pass (each writes only its own rows).
final class Plane: @unchecked Sendable {
    let w: Int
    let h: Int
    let p: UnsafeMutablePointer<Float>

    init(_ w: Int, _ h: Int, fill: Float = 0) {
        self.w = w
        self.h = h
        p = .allocate(capacity: w * h)
        p.initialize(repeating: fill, count: w * h)
    }

    deinit { p.deallocate() }

    var count: Int { w * h }

    func copy() -> Plane {
        let c = Plane(w, h)
        c.p.update(from: p, count: count)
        return c
    }

    @inline(__always) subscript(x: Int, y: Int) -> Float {
        get { p[y * w + x] }
        set { p[y * w + x] = newValue }
    }

    /// The value at a pixel, the edge's beyond the edge.
    @inline(__always) func clamped(_ x: Int, _ y: Int) -> Float {
        p[min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)]
    }

    /// Bilinear between pixel centres, the edge's beyond the edge.
    @inline(__always) func sample(_ x: Float, _ y: Float) -> Float {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        let tx = x - Float(x0), ty = y - Float(y0)
        let a = clamped(x0, y0), b = clamped(x0 + 1, y0), c = clamped(x0, y0 + 1), d = clamped(x0 + 1, y0 + 1)
        return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
    }
}

/// Three planes: a picture's red, green and blue.
struct RGBPlanes: Sendable {
    let r: Plane
    let g: Plane
    let b: Plane
    var w: Int { r.w }
    var h: Int { r.h }
    var all: [Plane] { [r, g, b] }

    init(_ w: Int, _ h: Int) { r = Plane(w, h); g = Plane(w, h); b = Plane(w, h) }
    init(r: Plane, g: Plane, b: Plane) { self.r = r; self.g = g; self.b = b }

    func copy() -> RGBPlanes { RGBPlanes(r: r.copy(), g: g.copy(), b: b.copy()) }

    /// Rec. 709 weights on the encoded values: close enough to how light a colour looks.
    func luma() -> Plane {
        let l = Plane(w, h)
        Par.each(l.count) { i in l.p[i] = 0.2126 * r.p[i] + 0.7152 * g.p[i] + 0.0722 * b.p[i] }
        return l
    }

    /// `image` drawn into `w`×`h` sRGB (high-quality scaling), its transparency over black.
    static func from(_ image: CGImage, width w: Int, height h: Int) -> RGBPlanes? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = ctx.data else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = Bytes(p: data.assumingMemoryBound(to: UInt8.self))
        let out = RGBPlanes(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x, j = i * 4
                out.r.p[i] = Float(px[j]) / 255
                out.g.p[i] = Float(px[j + 1]) / 255
                out.b.p[i] = Float(px[j + 2]) / 255
            }
        }
        return out
    }

    /// An opaque sRGB image. A trace of ordered noise under a quarter of a level keeps smooth
    /// gradients (skies, washes) from banding at 8 bits; it's the same noise every time.
    func image() -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = ctx.data else { return nil }
        let px = Bytes(p: data.assumingMemoryBound(to: UInt8.self))
        let rp = r, gp = g, bp = b, w = w
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x, j = i * 4
                let d = (Noise.hash(x, y, 0x5EED) - 0.5) * 0.9
                px[j] = Self.byte(rp.p[i], d)
                px[j + 1] = Self.byte(gp.p[i], d)
                px[j + 2] = Self.byte(bp.p[i], d)
                px[j + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    /// A 0…1 value as a byte, nudged by `d` levels; anything not a number is black.
    @inline(__always) static func byte(_ v: Float, _ d: Float) -> UInt8 {
        let x = v * 255 + d
        return x.isNaN ? 0 : UInt8(min(max(x, 0), 255).rounded())
    }

    /// `a` mixed toward `b` by `t` (0: all `a`).
    static func mix(_ a: RGBPlanes, _ b: RGBPlanes, _ t: Float) -> RGBPlanes {
        guard t < 1 else { return b }
        let out = RGBPlanes(a.w, a.h)
        for (o, (x, y)) in zip(out.all, zip(a.all, b.all)) {
            Par.each(o.count) { i in o.p[i] = x.p[i] + (y.p[i] - x.p[i]) * t }
        }
        return out
    }
}

/// A context's bytes, written by the threads of one pass (each its own rows).
struct Bytes: @unchecked Sendable {
    let p: UnsafeMutablePointer<UInt8>
    @inline(__always) subscript(i: Int) -> UInt8 {
        get { p[i] }
        nonmutating set { p[i] = newValue }
    }
}

/// Work spread over every core.
enum Par {
    /// `body(y)` for each row, in bands.
    static func rows(_ h: Int, _ body: @Sendable (Int) -> Void) {
        let bands = min(h, max(1, ProcessInfo.processInfo.activeProcessorCount * 4))
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            for y in (h * i / bands)..<(h * (i + 1) / bands) { body(y) }
        }
    }

    /// `body(i)` for each of `n` items, in chunks.
    static func each(_ n: Int, _ body: @Sendable (Int) -> Void) {
        let chunks = min(n, max(1, ProcessInfo.processInfo.activeProcessorCount * 4))
        guard chunks > 0 else { return }
        DispatchQueue.concurrentPerform(iterations: chunks) { c in
            for i in (n * c / chunks)..<(n * (c + 1) / chunks) { body(i) }
        }
    }
}

enum Blur {
    /// A box mean over `2r + 1` pixels each way, the edge's values carried past the edge.
    static func box(_ src: Plane, radius r: Int) -> Plane {
        guard r > 0 else { return src.copy() }
        let w = src.w, h = src.h
        let tmp = Plane(w, h), out = Plane(w, h)
        let n = Float(2 * r + 1)
        // Across each row: a running sum.
        Par.rows(h) { y in
            let row = src.p + y * w, o = tmp.p + y * w
            var sum: Float = 0
            for i in -r...r { sum += row[min(max(i, 0), w - 1)] }
            for x in 0..<w {
                o[x] = sum / n
                sum += row[min(x + r + 1, w - 1)] - row[max(x - r, 0)]
            }
        }
        // Down each column, a band of columns at a time so rows are read in order.
        let bands = max(1, min(w / 16, ProcessInfo.processInfo.activeProcessorCount * 2))
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            let x0 = w * band / bands, x1 = w * (band + 1) / bands
            guard x0 < x1 else { return }
            var sum = [Float](repeating: 0, count: x1 - x0)
            for i in -r...r {
                let row = tmp.p + min(max(i, 0), h - 1) * w
                for x in x0..<x1 { sum[x - x0] += row[x] }
            }
            for y in 0..<h {
                let o = out.p + y * w
                let add = tmp.p + min(y + r + 1, h - 1) * w, drop = tmp.p + max(y - r, 0) * w
                for x in x0..<x1 {
                    o[x] = sum[x - x0] / n
                    sum[x - x0] += add[x] - drop[x]
                }
            }
        }
        return out
    }

    /// Three box passes: close to a Gaussian of about `sigma` pixels.
    static func gaussian(_ src: Plane, sigma: Float) -> Plane {
        let r = Int(sigma.rounded())
        guard r > 0 else { return src.copy() }
        return box(box(box(src, radius: r), radius: r), radius: r)
    }

    static func gaussian(_ src: RGBPlanes, sigma: Float) -> RGBPlanes {
        RGBPlanes(r: gaussian(src.r, sigma: sigma), g: gaussian(src.g, sigma: sigma), b: gaussian(src.b, sigma: sigma))
    }

    /// The mean of the `n`×`n` square whose top-left corner is each pixel (for Kuwahara's quadrants).
    static func anchored(_ src: Plane, size n: Int) -> Plane {
        let w = src.w, h = src.h
        let tmp = Plane(w, h), out = Plane(w, h)
        let inv = 1 / Float(n)
        Par.rows(h) { y in
            let row = src.p + y * w, o = tmp.p + y * w
            var sum: Float = 0
            for i in 0..<n { sum += row[min(i, w - 1)] }
            for x in 0..<w {
                o[x] = sum * inv
                sum += row[min(x + n, w - 1)] - row[x]
            }
        }
        let bands = max(1, min(w / 16, ProcessInfo.processInfo.activeProcessorCount * 2))
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            let x0 = w * band / bands, x1 = w * (band + 1) / bands
            guard x0 < x1 else { return }
            var sum = [Float](repeating: 0, count: x1 - x0)
            for i in 0..<n {
                let row = tmp.p + min(i, h - 1) * w
                for x in x0..<x1 { sum[x - x0] += row[x] }
            }
            for y in 0..<h {
                let o = out.p + y * w
                let add = tmp.p + min(y + n, h - 1) * w, drop = tmp.p + y * w
                for x in x0..<x1 {
                    o[x] = sum[x - x0] * inv
                    sum[x - x0] += add[x] - drop[x]
                }
            }
        }
        return out
    }
}

enum Noise {
    /// 0…1 from an integer hash of a lattice point and a seed.
    @inline(__always) static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 ^ UInt32(truncatingIfNeeded: y) &* 0xD816_3841 ^ seed &* 0xCB1A_B31F
        h ^= h >> 16; h = h &* 0x7FEB_352D; h ^= h >> 15; h = h &* 0x846C_A68B; h ^= h >> 16
        return Float(h & 0xFF_FFFF) / Float(0xFF_FFFF)
    }

    /// Smooth value noise, 0…1, one lattice cell per unit.
    @inline(__always) static func value(_ x: Float, _ y: Float, _ seed: UInt32) -> Float {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        var tx = x - Float(x0), ty = y - Float(y0)
        tx = tx * tx * (3 - 2 * tx)
        ty = ty * ty * (3 - 2 * ty)
        let a = hash(x0, y0, seed), b = hash(x0 + 1, y0, seed), c = hash(x0, y0 + 1, seed), d = hash(x0 + 1, y0 + 1, seed)
        return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
    }

    /// Fractal value noise, 0…1: `octaves` layers, each twice as fine and half as strong.
    @inline(__always) static func fbm(_ x: Float, _ y: Float, octaves: Int, _ seed: UInt32) -> Float {
        var sum: Float = 0, amp: Float = 0.5, total: Float = 0, fx = x, fy = y
        for o in 0..<octaves {
            sum += value(fx, fy, seed &+ UInt32(o) &* 1013) * amp
            total += amp
            amp *= 0.5
            // A turn between octaves keeps the lattice from lining up.
            let nx = fx * 1.6 + fy * 1.2, ny = -fx * 1.2 + fy * 1.6
            fx = nx + 17.3
            fy = ny + 5.7
        }
        return sum / total
    }
}

enum Tone {
    @inline(__always) static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    @inline(__always) static func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }

    /// The levels that put the darkest and lightest 1.5% at the ends: (low, scale) so that
    /// `(v - low) * scale` runs 0…1. A flat picture keeps its levels.
    static func levels(_ l: Plane) -> (low: Float, scale: Float) {
        var hist = [Int](repeating: 0, count: 256)
        let step = max(1, l.count / 200_000)
        var n = 0
        for i in stride(from: 0, to: l.count, by: step) {
            hist[Int(clamp01(l.p[i]) * 255)] += 1
            n += 1
        }
        let cut = max(1, n * 15 / 1000)
        var acc = 0, lo = 0, hi = 255
        for (i, c) in hist.enumerated() { acc += c; if acc >= cut { lo = i; break } }
        acc = 0
        for (i, c) in hist.enumerated().reversed() { acc += c; if acc >= cut { hi = i; break } }
        guard hi - lo > 12 else { return (0, 1) }
        // At most 1.6×: a soft gradient keeps its middle tones rather than splitting into black and white.
        let scale = min(255 / Float(hi - lo), 1.6)
        let mid = Float(lo + hi) / 2 / 255
        return (mid - 0.5 / scale, scale)
    }

    /// `l` stretched to its levels, in place.
    static func stretch(_ l: Plane) {
        let (low, scale) = levels(l)
        Par.each(l.count) { i in l.p[i] = clamp01((l.p[i] - low) * scale) }
    }

    /// `l` given more contrast about its own middle, in place: its darkest and lightest 1.5% spread
    /// toward 0.08…0.92 (by at most `maxGain`×), but a light picture stays light and a dark one
    /// dark, so a pale gradient doesn't turn into a flat mid-grey.
    static func keyed(_ l: Plane, maxGain: Float) {
        var hist = [Int](repeating: 0, count: 256)
        let step = max(1, l.count / 200_000)
        var n = 0, sum: Float = 0
        for i in stride(from: 0, to: l.count, by: step) {
            let v = clamp01(l.p[i])
            hist[Int(v * 255)] += 1
            sum += v
            n += 1
        }
        let cut = max(1, n * 15 / 1000)
        var acc = 0, lo = 0, hi = 255
        for (i, c) in hist.enumerated() { acc += c; if acc >= cut { lo = i; break } }
        acc = 0
        for (i, c) in hist.enumerated().reversed() { acc += c; if acc >= cut { hi = i; break } }
        let mean = sum / Float(max(n, 1))
        let gain = min(0.84 / max(Float(hi - lo) / 255, 0.001), maxGain)
        Par.each(l.count) { i in l.p[i] = clamp01(mean + (l.p[i] - mean) * gain) }
    }

    /// A Euclidean spot: 0 at a cell's centre rising to 1 at its corners, for print screens. Ink
    /// goes where a pixel's darkness is above it, so dots grow, touch, then leave holes.
    @inline(__always) static func spot(_ x: Float, _ y: Float, cos c: Float, sin s: Float, spacing: Float) -> Float {
        let u = (x * c + y * s) / spacing, v = (-x * s + y * c) / spacing
        let ax = abs(u - u.rounded()) * 2, ay = abs(v - v.rounded()) * 2
        if ax + ay <= 1 { return (ax * ax + ay * ay) / 2 }
        return 1 - ((1 - ax) * (1 - ax) + (1 - ay) * (1 - ay)) / 2
    }
}
