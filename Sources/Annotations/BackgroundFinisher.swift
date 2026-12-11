import CoreGraphics
import Foundation

/// Draws a `BackgroundFinish` over a background picture. Only ever given the background: the
/// screenshot, device and annotations are composed over the result afterwards (`Exporter`,
/// `DeviceScene`), so no finish can blur, tint or print over the UI being shown.
///
/// Every length is a fraction of the picture's longer side, so a finish looks the same on a
/// 720-pixel preview as on the full-size render (only finer). The colour halftone reuses the
/// effects stack's own (`Halftone`); the rest are passes of our own over float planes. Deterministic: noise comes from fixed seeds.
public enum BackgroundFinisher {
    /// The longest side a finish is worked at by default: past it, the paint and print looks cost
    /// more than they show (the result is scaled to the canvas like any background picture).
    public static let workingSide = 2000

    /// `image` with `finish`, at most `maxSide` on its longer side (never enlarged). Nil only if
    /// it couldn't be drawn.
    public static func apply(_ finish: BackgroundFinish, to image: CGImage, maxSide: Int = workingSide) -> CGImage? {
        let k = min(1, CGFloat(maxSide) / CGFloat(max(image.width, image.height, 1)))
        let w = max(1, Int((CGFloat(image.width) * k).rounded())), h = max(1, Int((CGFloat(image.height) * k).rounded()))
        guard finish.isVisible else { return k < 1 ? RGBPlanes.from(image, width: w, height: h)?.image() : image }
        guard let src = RGBPlanes.from(image, width: w, height: h) else { return nil }
        let a = Float(finish.amount / 100)
        let out: RGBPlanes?
        switch finish.kind {
        case .softBlur: out = softBlur(src, a)
        case .cinematic: out = cinematic(src, a)
        case .flutedGlass: out = flutedGlass(src, a)
        case .halftone: out = halftone(src).map { RGBPlanes.mix(src, $0, a) }
        case .dither: out = dither(src).map { RGBPlanes.mix(src, $0, a) }
        case .newsprint: out = RGBPlanes.mix(src, newsprint(src), a)
        case .risograph: out = RGBPlanes.mix(src, risograph(src), a)
        case .oil: out = RGBPlanes.mix(src, oil(src), a)
        case .watercolor: out = RGBPlanes.mix(src, watercolor(src), a)
        case .ink: out = RGBPlanes.mix(src, ink(src), a)
        }
        return out?.image()
    }

    /// Pixels per 1/1600 of the longer side: the unit every length below is in.
    private static func unit(_ p: RGBPlanes) -> Float { Float(max(p.w, p.h)) / 1600 }

    // MARK: Soft focus, cinematic, fluted glass

    /// A wide, even blur: a background seen past a lens focused on the screenshot.
    static func softBlur(_ src: RGBPlanes, _ a: Float) -> RGBPlanes {
        Blur.gaussian(src, sigma: (2 + 34 * a) * unit(src))
    }

    /// A film grade: a gentle S-curve, teal in the shadows and amber in the highlights, lifted
    /// blacks, a little less saturation, a vignette and a trace of grain.
    static func cinematic(_ src: RGBPlanes, _ a: Float) -> RGBPlanes {
        let out = RGBPlanes(src.w, src.h)
        let w = src.w, h = src.h, u = unit(src)
        let cx = Float(w) / 2, cy = Float(h) / 2
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                var c = SIMD3<Float>(src.r.p[i], src.g.p[i], src.b.p[i])
                let s = c * c * (SIMD3(repeating: 3) - 2 * c)
                c += (s - c) * (0.55 * a)
                var l = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
                c += (SIMD3(repeating: l) - c) * (0.18 * a)
                let shadow = (1 - l) * (1 - l), high = l * l
                c += SIMD3<Float>(-0.09, 0.02, 0.075) * (shadow * a) + SIMD3<Float>(0.1, 0.03, -0.08) * (high * a)
                c = SIMD3(repeating: 0.035 * a) + c * (1 - 0.06 * a)
                let dx = (Float(x) - cx) / cx, dy = (Float(y) - cy) / cy
                let d = (dx * dx + dy * dy).squareRoot() / 1.4142
                c *= 1 - 0.6 * a * Tone.smoothstep(0.35, 1.05, d)
                l = Noise.hash(Int(Float(x) / max(u, 1)), Int(Float(y) / max(u, 1)), 0xC1E) - 0.5
                c += SIMD3(repeating: l * 0.035 * a)
                out.r.p[i] = Tone.clamp01(c.x); out.g.p[i] = Tone.clamp01(c.y); out.b.p[i] = Tone.clamp01(c.z)
            }
        }
        return out
    }

    /// Reeded glass: upright ribs, each a small cylindrical lens that shows a narrow, mirrored,
    /// softened slice of what's behind it, lit along one side and shaded along the other.
    static func flutedGlass(_ src: RGBPlanes, _ a: Float) -> RGBPlanes {
        let u = unit(src)
        let period = max(6, 38 * u)
        let soft = Blur.gaussian(src, sigma: (1.2 + 3 * a) * u)
        let out = RGBPlanes(src.w, src.h)
        let w = src.w, h = src.h
        // Ribs centred on the picture, so the pattern is symmetric whatever its width.
        let phase = (Float(w) / 2).truncatingRemainder(dividingBy: period) / period + 0.5
        Par.rows(h) { y in
            for x in 0..<w {
                var t = (Float(x) / period + 1 - phase).truncatingRemainder(dividingBy: 1)
                if t < 0 { t += 1 }
                // Across a rib the sample runs backwards over 0.6 of its width: a mirrored slice.
                let sx = Float(x) - (t - 0.5) * period * 1.6 * a
                let i = y * w + x
                let highlight = 0.13 * a * exp(-pow((t - 0.2) / 0.07, 2))
                let edge = 0.16 * a * exp(-pow((t - 0.985) / 0.035, 2)) + 0.08 * a * exp(-pow(t / 0.03, 2))
                let body = 1 + 0.05 * a * cos(2 * .pi * (t - 0.5))
                let k = body * (1 - edge), fy = Float(y)
                out.r.p[i] = Tone.clamp01(soft.r.sample(sx, fy) * k + highlight)
                out.g.p[i] = Tone.clamp01(soft.g.sample(sx, fy) * k + highlight)
                out.b.p[i] = Tone.clamp01(soft.b.sample(sx, fy) * k + highlight)
            }
        }
        return out
    }

    // MARK: Print

    /// The effects stack's colour halftone (`Halftone`), with big dots.
    static func halftone(_ src: RGBPlanes) -> RGBPlanes? {
        pixelPass(src) { px in Halftone.apply(px, spacing: Double(max(5, 17 * unit(src))), angle: .pi / 4) }
    }

    /// One-bit: Atkinson's dither (the early Mac's) in soft black ink on white, in square cells a
    /// couple of pixels across. It passes on only three-quarters of each cell's error, so lights
    /// and darks settle into clean paper and solid ink and midtones into an even, open texture
    /// instead of worms; a whisper of noise keeps a smooth gradient from banding into rows. The
    /// picture keeps its own key, so a pale background stays light and airy.
    static func dither(_ src: RGBPlanes) -> RGBPlanes? {
        let u = unit(src), w = src.w, h = src.h
        let l = src.luma()
        Tone.keyed(l, maxGain: 2.2)
        // A little lighter than the picture: open, airy midtones rather than a dense maze.
        Par.each(l.count) { i in l.p[i] = pow(l.p[i], 0.8) }
        let cell = max(2, Int((2.4 * u).rounded()))
        let cols = (w + cell - 1) / cell, rows = (h + cell - 1) / cell
        let small = Blur.gaussian(l, sigma: Float(cell) * 0.5)
        var work = [Float](repeating: 0, count: cols * rows)
        for cy in 0..<rows {
            for cx in 0..<cols {
                let v = small.clamped(cx * cell + cell / 2, cy * cell + cell / 2)
                work[cy * cols + cx] = v + (Noise.hash(cx, cy, 0xD17) - 0.5) * 0.06
            }
        }
        var on = [Bool](repeating: false, count: cols * rows)
        for cy in 0..<rows {
            for cx in 0..<cols {
                let k = cy * cols + cx
                let old = work[k], white = old > 0.5
                on[k] = white
                let e = (old - (white ? 1 : 0)) / 8
                for (dx, dy) in [(1, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (0, 2)] {
                    let x = cx + dx, y = cy + dy
                    if x >= 0, x < cols, y < rows { work[y * cols + x] += e }
                }
            }
        }
        let ink = SIMD3<Float>(0.12, 0.12, 0.135), paper = SIMD3<Float>(0.955, 0.952, 0.94)
        let out = RGBPlanes(w, h), bits = on
        Par.rows(h) { y in
            let row = (y / cell) * cols
            for x in 0..<w {
                let c = bits[row + x / cell] ? paper : ink
                let i = y * w + x
                out.r.p[i] = c.x; out.g.p[i] = c.y; out.b.p[i] = c.z
            }
        }
        return out
    }

    /// The planes run through a pass over 8-bit premultiplied pixels (the effects stack's format).
    private static func pixelPass(_ src: RGBPlanes, _ body: (Pixels) -> Void) -> RGBPlanes? {
        guard let image = src.image() else { return nil }
        let w = src.w, h = src.h
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        body(Pixels(base: data.assumingMemoryBound(to: UInt8.self), width: w, height: h, rowBytes: ctx.bytesPerRow))
        return ctx.makeImage().flatMap { RGBPlanes.from($0, width: w, height: h) }
    }

    /// Paper with fibres and a faint mottle: `tint` darkened here and there.
    private static func paper(_ w: Int, _ h: Int, tint: SIMD3<Float>, unit u: Float, seed: UInt32) -> RGBPlanes {
        let out = RGBPlanes(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let fx = Float(x) / u, fy = Float(y) / u
                let mottle = Noise.fbm(fx / 90, fy / 90, octaves: 3, seed)
                let fibre = Noise.value(fx / 1.2, fy / 9, seed &+ 7) * 0.6 + Noise.value(fx / 9, fy / 1.2, seed &+ 9) * 0.4
                let fine = Noise.hash(x, y, seed &+ 3)
                let k = 1 - 0.035 * mottle - 0.03 * fibre - 0.02 * fine
                let i = y * w + x
                out.r.p[i] = tint.x * k; out.g.p[i] = tint.y * k; out.b.p[i] = tint.z * k
            }
        }
        return out
    }

    /// Newspaper printing: one black ink as a fine screen of round dots at 45°, each dot as big as
    /// the tone under it (small in the lights, touching at about three-quarters, leaving small
    /// round-cornered holes in the shadows), on warm off-white newsprint with faint fibres. The
    /// dots' edges are a little soft and ragged where the ink spread into the paper, and the ink
    /// lies a little heavier in places. The picture keeps its own key, so a pale background prints
    /// as light dots rather than a mid-grey checkerboard.
    static func newsprint(_ src: RGBPlanes) -> RGBPlanes {
        let u = unit(src), w = src.w, h = src.h
        let spacing = max(4, 9 * u)
        let l = src.luma()
        Tone.keyed(l, maxGain: 2.2)
        let lb = Blur.gaussian(l, sigma: spacing * 0.35)
        let paper = paper(w, h, tint: [0.935, 0.918, 0.872], unit: u, seed: 0x4E57)
        let ink = SIMD3<Float>(0.17, 0.165, 0.17)
        let c = cos(Float.pi / 4), s = sin(Float.pi / 4)
        // How soft a dot's edge is, in pixels: ink spread, and never sharper than a pixel.
        let soft = max(1, 0.9 * u)
        let out = RGBPlanes(w, h)
        let table = dotRadius
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let fx = Float(x), fy = Float(y)
                // The pixel in screen cells; the dot is the cell's, sized by the tone at its centre.
                let a = (fx * c + fy * s) / spacing, b = (-fx * s + fy * c) / spacing
                let ca = a.rounded(), cb = b.rounded()
                let da = a - ca, db = b - cb
                let cx = (ca * c - cb * s) * spacing, cy = (ca * s + cb * c) * spacing
                // Newsprint's dot gain: midtones print a little darker than asked; the lightest lights stay paper.
                var tone = 1 - lb.sample(cx, cy)
                tone = Tone.clamp01((tone - 0.035) / 0.965)
                tone = pow(tone, 1.2) * (1.08 - 0.08 * tone)
                let r = table[min(Int(tone * 255 + 0.5), 255)]
                // A ragged edge: the distance wobbles by up to a pixel or so.
                let wobble = (Noise.value(fx / (1.6 * max(u, 0.6)), fy / (1.6 * max(u, 0.6)), 0x4E58) - 0.5) * 1.1
                let d = (da * da + db * db).squareRoot() * spacing + wobble
                var cover = Tone.clamp01((r * spacing - d) / soft + 0.5)
                // Uneven laydown: the press inks some patches a touch heavier.
                cover *= 0.86 + 0.1 * Noise.fbm(fx / (70 * u), fy / (70 * u), octaves: 2, 0x4E59)
                out.r.p[i] = paper.r.p[i] + (ink.x - paper.r.p[i]) * cover
                out.g.p[i] = paper.g.p[i] + (ink.y - paper.g.p[i]) * cover
                out.b.p[i] = paper.b.p[i] + (ink.z - paper.b.p[i]) * cover
            }
        }
        return Blur.gaussian(out, sigma: 0.35 * u)
    }

    /// The radius (in cells) of a round dot covering a tone 0…1 of its square cell, at 256 tones.
    /// Past half a cell the dot is clipped by the cell's edges (where it meets its neighbours), so
    /// coverage is the circle's area less the four segments outside the cell; inverted by bisection.
    static let dotRadius: [Float] = (0..<256).map { k in
        func coverage(_ r: Double) -> Double {
            guard r > 0.5 else { return .pi * r * r }
            let segment = r * r * acos(0.5 / r) - 0.5 * (r * r - 0.25).squareRoot()
            return min(1, .pi * r * r - 4 * segment)
        }
        let target = Double(k) / 255
        var lo = 0.0, hi = 0.7072
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if coverage(mid) < target { lo = mid } else { hi = mid }
        }
        return Float((lo + hi) / 2)
    }

    /// A two-ink risograph print: fluorescent pink and blue, separated as a printer would (the
    /// pink drum carries what absorbs green, the blue what absorbs red, so reds print pink, greens
    /// and blues print blue and darks both, purple), each a coarse, grainy dot screen at its own
    /// angle, the blue drum a few pixels out of register, the inks multiplying on cream paper.
    static func risograph(_ src: RGBPlanes) -> RGBPlanes {
        let u = unit(src), w = src.w, h = src.h
        let spacing = max(5, 12 * u)
        let pink = Plane(w, h), blue = Plane(w, h)
        let (lowG, scaleG) = Tone.levels(src.g), (lowR, scaleR) = Tone.levels(src.r)
        Par.each(pink.count) { i in
            pink.p[i] = pow(Tone.clamp01(1 - (src.g.p[i] - lowG) * scaleG), 1.15) * 0.92
            blue.p[i] = pow(Tone.clamp01(1 - (src.r.p[i] - lowR) * scaleR), 1.15) * 0.92
        }
        let pinkB = Blur.gaussian(pink, sigma: spacing * 0.35), blueB = Blur.gaussian(blue, sigma: spacing * 0.35)
        let paper = paper(w, h, tint: [0.965, 0.945, 0.905], unit: u, seed: 0x1250)
        let inkP = SIMD3<Float>(1.0, 0.29, 0.66), inkB = SIMD3<Float>(0.0, 0.47, 0.76)
        let misX = 6 * u, misY = -4 * u
        let cp = cos(Float.pi / 12), sp = sin(Float.pi / 12), cb = cos(Float.pi * 5 / 12), sb = sin(Float.pi * 5 / 12)
        let out = RGBPlanes(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let fx = Float(x), fy = Float(y)
                // The stencil's grain: clumps a pixel or two across, which break each dot's edge.
                let grainP = Noise.value(fx / (1.3 * u), fy / (1.3 * u), 0x9A1) * 0.7 + Noise.hash(x, y, 0x9A2) * 0.3
                let grainB = Noise.value(fx / (1.3 * u), fy / (1.3 * u), 0x9A3) * 0.7 + Noise.hash(x, y, 0x9A4) * 0.3
                let tp = 0.6 * Tone.spot(fx, fy, cos: cp, sin: sp, spacing: spacing) + 0.4 * grainP
                let bx = fx - misX, by = fy - misY
                let tb = 0.6 * Tone.spot(bx, by, cos: cb, sin: sb, spacing: spacing) + 0.4 * grainB
                // Uneven ink: the drum lays it down a little heavier here, lighter there.
                let laydown = 0.78 + 0.22 * Noise.fbm(fx / (80 * u), fy / (80 * u), octaves: 2, 0x77)
                let covP = Tone.clamp01((pinkB.p[i] - tp) * 4 + 0.5) * laydown
                let covB = Tone.clamp01((blueB.sample(bx, by) - tb) * 4 + 0.5) * laydown
                let mp = SIMD3<Float>(repeating: 1) - (SIMD3<Float>(repeating: 1) - inkP) * covP
                let mb = SIMD3<Float>(repeating: 1) - (SIMD3<Float>(repeating: 1) - inkB) * covB
                out.r.p[i] = paper.r.p[i] * mp.x * mb.x
                out.g.p[i] = paper.g.p[i] * mp.y * mb.y
                out.b.p[i] = paper.b.p[i] * mp.z * mb.z
            }
        }
        return out
    }

    // MARK: Paint

    /// Kuwahara: each pixel takes the mean colour of whichever of its four `r`-pixel quadrants
    /// varies least, which flattens texture into strokes while keeping edges hard.
    static func kuwahara(_ src: RGBPlanes, radius r: Int) -> RGBPlanes {
        let w = src.w, h = src.h, n = r + 1
        let l = src.luma()
        let l2 = Plane(w, h)
        Par.each(l.count) { i in l2.p[i] = l.p[i] * l.p[i] }
        let mr = Blur.anchored(src.r, size: n), mg = Blur.anchored(src.g, size: n), mb = Blur.anchored(src.b, size: n)
        let ml = Blur.anchored(l, size: n), ml2 = Blur.anchored(l2, size: n)
        let out = RGBPlanes(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                var best = Float.greatestFiniteMagnitude, j = 0
                for q in 0..<4 {
                    let cx = min(max(q & 1 == 0 ? x - r : x, 0), w - 1), cy = min(max(q < 2 ? y - r : y, 0), h - 1)
                    let k = cy * w + cx
                    let v = ml2.p[k] - ml.p[k] * ml.p[k]
                    if v < best { best = v; j = k }
                }
                let i = y * w + x
                out.r.p[i] = mr.p[j]; out.g.p[i] = mg.p[j]; out.b.p[i] = mb.p[j]
            }
        }
        return out
    }

    /// Oil: Kuwahara for flat strokes of colour, then brush marks: noise smeared along the
    /// picture's own flow (line integral convolution along its edges, wandering where it's flat),
    /// which tints the paint and raises it, lit from the top left (impasto), on a faint canvas weave.
    static func oil(_ src: RGBPlanes) -> RGBPlanes {
        let u = unit(src), w = src.w, h = src.h
        let painted = kuwahara(kuwahara(src, radius: max(2, Int((7 * u).rounded()))), radius: max(2, Int((4 * u).rounded())))
        let l = Blur.gaussian(painted.luma(), sigma: 2 * u)
        // The structure tensor, as a doubled angle: (Jxx − Jyy, 2Jxy), smoothed.
        let tx = Plane(w, h), ty = Plane(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let gx = l.clamped(x + 1, y) - l.clamped(x - 1, y), gy = l.clamped(x, y + 1) - l.clamped(x, y - 1)
                tx.p[y * w + x] = gx * gx - gy * gy
                ty.p[y * w + x] = 2 * gx * gy
            }
        }
        let sx = Blur.gaussian(tx, sigma: 5 * u), sy = Blur.gaussian(ty, sigma: 5 * u)
        // Where the picture is flat, strokes follow slow noise instead.
        let dirX = Plane(w, h), dirY = Plane(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let phi = Noise.fbm(Float(x) / u / 260, Float(y) / u / 260, octaves: 2, 0x0A) * 2 * .pi * 1.5
                let e: Float = 0.00012
                let vx = sx.p[i] + e * cos(2 * phi), vy = sy.p[i] + e * sin(2 * phi)
                // Along the edges: a quarter turn from the gradient.
                let a = 0.5 * atan2(vy, vx) + .pi / 2
                dirX.p[i] = cos(a); dirY.p[i] = sin(a)
            }
        }
        let bristles = Plane(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                // A brush's width of colour, with bristle lines through it.
                let fx = Float(x) / u, fy = Float(y) / u
                bristles.p[y * w + x] = 0.6 * Noise.value(fx / 4.5, fy / 4.5, 0x0B) + 0.4 * Noise.value(fx / 1.3, fy / 1.3, 0x0C)
            }
        }
        let steps = max(4, Int((11 * u).rounded())), stepLength = max(1, 1.4 * u)
        let strokes = Plane(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                var sum = bristles.p[y * w + x], n: Float = 1
                for sign in [Float(1), -1] {
                    var px = Float(x), py = Float(y)
                    for _ in 0..<steps {
                        let ix = min(max(Int(px.rounded()), 0), w - 1), iy = min(max(Int(py.rounded()), 0), h - 1)
                        px += dirX.p[iy * w + ix] * stepLength * sign
                        py += dirY.p[iy * w + ix] * stepLength * sign
                        sum += bristles.sample(px, py)
                        n += 1
                    }
                }
                strokes.p[y * w + x] = sum / n
            }
        }
        // Stretch the smeared noise back to a usable range.
        let (lo, sc) = Tone.levels(strokes)
        let out = RGBPlanes(w, h)
        let gain = 1.6 / max(u, 0.25)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let s0 = Tone.clamp01((strokes.p[i] - lo) * sc)
                let hx = Tone.clamp01((strokes.clamped(x + 1, y) - lo) * sc) - Tone.clamp01((strokes.clamped(x - 1, y) - lo) * sc)
                let hy = Tone.clamp01((strokes.clamped(x, y + 1) - lo) * sc) - Tone.clamp01((strokes.clamped(x, y - 1) - lo) * sc)
                // Light from the top left: a ridge's lit side brightens, its far side darkens.
                let lit = min(max(-(hx + hy) * 0.7071 * gain * 0.35, -0.16), 0.16)
                let weave = (sin(Float(x) / u * 2.1) * sin(Float(y) / u * 2.1)) * 0.018
                var c = SIMD3<Float>(painted.r.p[i], painted.g.p[i], painted.b.p[i])
                let m = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
                c = SIMD3(repeating: m) + (c - SIMD3(repeating: m)) * 1.12
                c *= 0.9 + 0.2 * s0
                c = c * (1 + lit + weave) + SIMD3(repeating: max(lit, 0) * 0.4)
                out.r.p[i] = Tone.clamp01(c.x); out.g.p[i] = Tone.clamp01(c.y); out.b.p[i] = Tone.clamp01(c.z)
            }
        }
        return out
    }

    /// Watercolour: flat washes that bled a little while wet, pigment pooling darker at their
    /// edges, granulating in the paper's tooth, all transparent over white cold-press paper.
    static func watercolor(_ src: RGBPlanes) -> RGBPlanes {
        let u = unit(src), w = src.w, h = src.h
        let washes = kuwahara(Blur.gaussian(src, sigma: 1.5 * u), radius: max(2, Int((5 * u).rounded())))
        // Wet-in-wet: each wash sampled from a little way off, along slow noise.
        let bled = RGBPlanes(w, h)
        Par.rows(h) { y in
            for x in 0..<w {
                let fx = Float(x) / u, fy = Float(y) / u
                let dx = (Noise.fbm(fx / 45, fy / 45, octaves: 3, 0xB1) - 0.5) * 14 * u
                let dy = (Noise.fbm(fx / 45 + 31, fy / 45 + 17, octaves: 3, 0xB2) - 0.5) * 14 * u
                let i = y * w + x
                let sx = Float(x) + dx, sy = Float(y) + dy
                bled.r.p[i] = washes.r.sample(sx, sy)
                bled.g.p[i] = washes.g.sample(sx, sy)
                bled.b.p[i] = washes.b.sample(sx, sy)
            }
        }
        let wash = Blur.gaussian(bled, sigma: 1.1 * u)
        let l = wash.luma(), around = Blur.gaussian(l, sigma: 5 * u)
        let out = RGBPlanes(w, h)
        let paper = SIMD3<Float>(0.988, 0.978, 0.958)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let fx = Float(x) / u, fy = Float(y) / u
                // Pigment: what each channel absorbs, laid on lighter than the original.
                var p = SIMD3<Float>(1 - wash.r.p[i], 1 - wash.g.p[i], 1 - wash.b.p[i]) * 0.86
                // Pooling where a wash is darker than its surroundings: its edge dries darker.
                let pool = max(around.p[i] - l.p[i], 0)
                p *= 1 + 3.2 * pool
                let grain = Noise.fbm(fx / 4.5, fy / 4.5, octaves: 3, 0x6A)
                let uneven = Noise.fbm(fx / 140, fy / 140, octaves: 3, 0x6B)
                p *= (0.86 + 0.28 * grain) * (0.86 + 0.28 * uneven)
                let tooth = 1 - 0.035 * Noise.fbm(fx / 1.5, fy / 1.5, octaves: 2, 0x6C)
                let c = paper * tooth * (SIMD3<Float>(repeating: 1) - SIMD3(Tone.clamp01(p.x), Tone.clamp01(p.y), Tone.clamp01(p.z)))
                out.r.p[i] = c.x; out.g.p[i] = c.y; out.b.p[i] = c.z
            }
        }
        return out
    }

    /// Ink wash (sumi-e): the picture as three dilutions of ink, light grey to black, their
    /// edges bled into rice paper, with dark brush lines along the strongest edges.
    static func ink(_ src: RGBPlanes) -> RGBPlanes {
        let u = unit(src), w = src.w, h = src.h
        let l = src.luma()
        Tone.keyed(l, maxGain: 2.2)
        let soft = Blur.gaussian(l, sigma: 2.2 * u)
        let fine = Blur.gaussian(l, sigma: 1 * u), broad = Blur.gaussian(l, sigma: 3 * u)
        let out = RGBPlanes(w, h)
        let paper = SIMD3<Float>(0.952, 0.932, 0.887), ink = SIMD3<Float>(0.09, 0.09, 0.105)
        Par.rows(h) { y in
            for x in 0..<w {
                let i = y * w + x
                let fx = Float(x) / u, fy = Float(y) / u
                let dx = (Noise.fbm(fx / 30, fy / 30, octaves: 3, 0x1C) - 0.5) * 8 * u
                let dy = (Noise.fbm(fx / 30 + 9, fy / 30 + 4, octaves: 3, 0x1D) - 0.5) * 8 * u
                let dark = 1 - soft.sample(Float(x) + dx, Float(y) + dy)
                // A wash's edge: soft, and ragged where it ran into the paper (broad, gentle
                // raggedness, so a smooth gradient reads as washes laid side by side, not grit).
                let rag = (Noise.fbm(fx / 22, fy / 22, octaves: 3, 0x1E) - 0.5) * 0.08
                let d = dark + rag
                // Three dilutions with wide, soft boundaries, over a faint continuous tone.
                let stepped = 0.2 * Tone.smoothstep(0.12, 0.34, d) + 0.3 * Tone.smoothstep(0.4, 0.62, d) + 0.42 * Tone.smoothstep(0.68, 0.9, d)
                var density = 0.8 * stepped + 0.2 * Tone.clamp01(dark) * 0.92
                // Pigment settling unevenly in each wash.
                density *= 0.94 + 0.12 * Noise.fbm(fx / 14, fy / 14, octaves: 2, 0x1F)
                let edge = broad.p[i] - fine.p[i]
                density = max(density, Tone.smoothstep(0.025, 0.07, -edge) * 0.85)
                let fibre = Noise.value(fx / 1.1, fy / 12, 0x20) * 0.6 + Noise.value(fx / 12, fy / 1.1, 0x21) * 0.4
                let base = paper * (1 - 0.035 * fibre)
                let c = base + (ink - base) * Tone.clamp01(density)
                out.r.p[i] = c.x; out.g.p[i] = c.y; out.b.p[i] = c.z
            }
        }
        return out
    }
}
