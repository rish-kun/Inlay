import CoreGraphics
import Foundation

/// The built-in scenes, drawn in code (no pictures ship with the app): wind ripples in sand,
/// misty ridges, a sky of clouds, warm paper, an aurora, soft pastel blooms. Each is a function of
/// position and a fixed seed, laid out in fractions of the picture with features sized by its
/// longer side, so a small preview and a full-size render show the same scene.
public enum BuiltinBackgrounds {
    public static func render(_ scene: BuiltinBackground, width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0 else { return nil }
        let out = RGBPlanes(w, h)
        let u = Float(max(w, h)) / 1600
        let fw = Float(w), fh = Float(h)
        let shade: @Sendable (Int, Int) -> SIMD3<Float>
        switch scene {
        case .dunes: shade = { x, y in dunes(Float(x), Float(y), u, fw, fh) }
        case .clouds: shade = { x, y in clouds(Float(x), Float(y), u, fw, fh) }
        case .paper: shade = { x, y in paper(Float(x), Float(y), u, fw, fh, x, y) }
        case .aurora: shade = { x, y in aurora(Float(x), Float(y), u, fw, fh, x, y) }
        case .bloom: shade = { x, y in bloom(Float(x), Float(y), u, fw, fh, x, y) }
        case .ridges:
            let lines = ridgeLines(w, u: u, fh: fh)
            shade = { x, y in ridges(Float(x), Float(y), fw, fh, lines: lines, column: x) }
        }
        Par.rows(h) { y in
            for x in 0..<w {
                let c = shade(x, y), i = y * w + x
                out.r.p[i] = Tone.clamp01(c.x); out.g.p[i] = Tone.clamp01(c.y); out.b.p[i] = Tone.clamp01(c.z)
            }
        }
        return out.image()
    }

    @inline(__always) private static func hex(_ v: UInt32) -> SIMD3<Float> {
        SIMD3(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    @inline(__always) private static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }

    /// Wind ripples in warm sand, lit low from the left, over the slow swell of dunes.
    private static func dunes(_ x: Float, _ y: Float, _ u: Float, _ w: Float, _ h: Float) -> SIMD3<Float> {
        let fx = x / u, fy = y / u
        let swell = Noise.fbm(fx / 520, fy / 300, octaves: 4, 0xD0)
        // Phase in ripples: a gentle bend (a ripple or two over the picture), never a whorl.
        let warp = Noise.fbm(fx / 420, fy / 420, octaves: 3, 0xD1) * 2.4 + swell * 1.4
        let phase = (fy * 0.93 + fx * 0.36) / 22 + warp
        // Ripples are steeper on their lee side: a second harmonic skews the wave.
        let slope = cos(phase * 2 * .pi) + 0.38 * cos(phase * 4 * .pi + 0.6)
        let fade = 0.55 + 0.45 * Tone.smoothstep(0.15, 0.75, Noise.fbm(fx / 260, fy / 260, octaves: 2, 0xD2))
        let duneLight = (Noise.fbm((fx + 6) / 520, fy / 300, octaves: 4, 0xD0) - swell) * 24
        var l = 0.56 + 0.2 * slope * fade + duneLight + 0.12 * (1 - y / h)
        l += (Noise.hash(Int(x), Int(y), 0xD3) - 0.5) * 0.05
        let shadow = hex(0xB07A4F), mid = hex(0xDDB07E), light = hex(0xF6DFBD)
        let c = l < 0.55 ? mix(shadow, mid, Tone.clamp01(l / 0.55)) : mix(mid, light, Tone.clamp01((l - 0.55) / 0.45))
        // A pale haze toward the top, as on a bright day.
        return mix(c, hex(0xF5E6D2), 0.25 * Tone.smoothstep(0.5, 0, y / h))
    }

    /// Six ridgelines, palest far away (the haze between them), with mist pooled in the valleys
    /// and a warm glow low in the sky. Heights per column, worked out once.
    private static func ridgeLines(_ w: Int, u: Float, fh: Float) -> [[Float]] {
        (0..<6).map { i -> [Float] in
            let base = fh * (0.38 + Float(i) * 0.095), amp = fh * (0.13 + Float(i) * 0.015)
            let scale = 900 - Float(i) * 110
            return (0..<w).map { x in
                let n = Noise.fbm(Float(x) / u / scale + Float(i) * 7.1, Float(i) * 3.3, octaves: 5, 0xA0 &+ UInt32(i))
                // Ridged: sharper peaks than plain noise gives.
                let ridge = 1 - abs(2 * n - 1)
                return base - amp * (0.35 + 0.65 * ridge) + amp * 0.3
            }
        }
    }

    private static func ridges(_ x: Float, _ y: Float, _ w: Float, _ h: Float, lines: [[Float]], column: Int) -> SIMD3<Float> {
        let t = y / h
        var c = mix(hex(0xDCE5F0), hex(0xF8E4D3), Tone.smoothstep(0.05, 0.5, t))
        let dx = (x - w * 0.7) / w, dy = (y - h * 0.4) / h
        c = mix(c, hex(0xFFF1E0), 0.55 * exp(-(dx * dx + dy * dy) / 0.02))
        let far = hex(0xC3CCDD), near = hex(0x344260), mist = hex(0xE9EDF3)
        for i in 0..<lines.count {
            let top = lines[i][column]
            let cover = Tone.clamp01(y - top + 0.5)
            guard cover > 0 else { continue }
            let k = Float(i) / Float(lines.count - 1)
            var layer = mix(far, near, pow(k, 1.3))
            // Lighter toward its own foot: mist lying level in the valley in front of it.
            let foot = h * (0.38 + Float(i) * 0.095) + h * 0.06
            layer = mix(layer, mist, (0.5 - 0.32 * k) * Tone.smoothstep(foot - h * 0.12, foot + h * 0.04, y))
            c = mix(c, layer, cover)
        }
        return c
    }

    /// Soft cumulus in a blue sky: warped noise thresholded softly, shaded underneath.
    private static func clouds(_ x: Float, _ y: Float, _ u: Float, _ w: Float, _ h: Float) -> SIMD3<Float> {
        let fx = x / u, fy = y / u
        let sky = mix(hex(0x4E8FD8), hex(0xD5E7F6), Tone.smoothstep(0, 1, y / h))
        let wx = fx + 90 * Noise.fbm(fx / 400, fy / 400, octaves: 3, 0xC0)
        let wy = fy + 60 * Noise.fbm(fx / 400 + 5, fy / 400 + 9, octaves: 3, 0xC1)
        func density(_ ox: Float, _ oy: Float) -> Float {
            Tone.smoothstep(0.47, 0.72, Noise.fbm((wx + ox) / 420, (wy + oy) / 240, octaves: 6, 0xC2))
        }
        let d = density(0, 0)
        guard d > 0 else { return sky }
        // Shade where more cloud lies above toward the light (the sky's top).
        let above = density(0, -28)
        let shadow = Tone.clamp01((d - above) * 1.6 + 0.15)
        let cloud = mix(hex(0xFFFFFF), hex(0xAEBDD3), shadow * 0.8)
        return mix(sky, cloud, d)
    }

    /// Warm paper: a faint mottle, fibres and tooth.
    private static func paper(_ x: Float, _ y: Float, _ u: Float, _ w: Float, _ h: Float, _ ix: Int, _ iy: Int) -> SIMD3<Float> {
        let fx = x / u, fy = y / u
        let mottle = Noise.fbm(fx / 160, fy / 160, octaves: 4, 0xE0)
        let fibre = Noise.value(fx / 1.4, fy / 11, 0xE1) * 0.5 + Noise.value(fx / 11, fy / 1.4, 0xE2) * 0.5
        let tooth = Noise.hash(ix, iy, 0xE3)
        let dx = x / w - 0.5, dy = y / h - 0.5
        let k = 1 - 0.045 * mottle - 0.02 * fibre - 0.018 * tooth - 0.06 * (dx * dx + dy * dy)
        return hex(0xF3EDE2) * k
    }

    /// Curtains of light over a night sky: three bands, brightest at their lower edge, with fine
    /// upright rays fading upward, and a few stars.
    private static func aurora(_ x: Float, _ y: Float, _ u: Float, _ w: Float, _ h: Float, _ ix: Int, _ iy: Int) -> SIMD3<Float> {
        let fx = x / u
        var c = mix(hex(0x060A1C), hex(0x0F1C36), Tone.smoothstep(0, 1, y / h))
        for k in 0..<3 {
            let kf = Float(k)
            let curve = h * (0.36 + 0.13 * kf) + h * 0.16 * (Noise.fbm(fx / 760 + kf * 3.1, kf, octaves: 3, 0xF0) - 0.5) * 2
            let rays = 0.55 + 0.45 * Noise.value(fx / 5 + kf * 50, y / u / 420, 0xF1 &+ UInt32(k))
            let i: Float = y < curve ? exp(-(curve - y) / (h * (0.17 - 0.03 * kf))) * rays * 0.85 : exp(-pow((y - curve) / (h * 0.05), 2)) * 0.7
            let strength = 0.8 - 0.2 * kf
            c += auroraColours[k] * (i * strength * (0.6 + 0.4 * Noise.fbm(fx / 300, kf * 2, octaves: 2, 0xF2)))
        }
        let star = Noise.hash(ix, iy, 0xF3)
        if star > 0.9993 && y < h * 0.75 { c += SIMD3(repeating: (star - 0.9993) / 0.0007 * 0.7) }
        return c
    }

    private static let auroraColours = [hex(0x39E8A0), hex(0x2AC2DC), hex(0x8B5CF6)]
    /// Centre x, y (fractions), radius (of the height) and colour.
    private static let bloomBlobs: [(Float, Float, Float, SIMD3<Float>)] = [
        (0.18, 0.22, 0.36, hex(0xFFC6A5)), (0.78, 0.18, 0.4, hex(0xCDB9FF)), (0.28, 0.88, 0.42, hex(0xB5EDD6)),
        (0.88, 0.82, 0.38, hex(0xA9CEFF)), (0.56, 0.52, 0.26, hex(0xFFB7CB)),
    ]

    /// Soft pastel colour fields on warm white, their shapes warped so nothing looks drawn.
    private static func bloom(_ x: Float, _ y: Float, _ u: Float, _ w: Float, _ h: Float, _ ix: Int, _ iy: Int) -> SIMD3<Float> {
        let fx = x / u, fy = y / u
        let wx = x / w + 0.09 * (Noise.fbm(fx / 500, fy / 500, octaves: 3, 0xB0) - 0.5)
        let wy = y / h + 0.09 * (Noise.fbm(fx / 500 + 4, fy / 500 + 2, octaves: 3, 0xB1) - 0.5)
        let aspect = w / h
        var c = hex(0xF8F4EF)
        for (bx, by, r, colour) in bloomBlobs {
            let dx = (wx - bx) * aspect, dy = wy - by
            let wgt = exp(-(dx * dx + dy * dy) / (2 * r * r * 0.35))
            c = mix(c, colour, wgt * 0.88)
        }
        return c + SIMD3(repeating: (Noise.hash(ix, iy, 0xB2) - 0.5) * 0.012)
    }
}
