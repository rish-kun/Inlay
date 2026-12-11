import CoreGraphics
import CoreImage
import Foundation

/// Draws a document's effects stack over its base image. The canvas and every export call the
/// same function with the same inputs, so they get the same pixels: Core Image does the filters
/// it has (motion blur, vignette, the colour fringe's channel shifts) and passes of our own do
/// grain (seeded from the effect's id), dither and halftone, exactly repeatable pixel for pixel.
/// None reads a clock or a random source.
public enum EffectRenderer {
    /// One context for every render: building one compiles Metal state, which is slow to repeat.
    /// Intermediates aren't cached (a slider drag renders new ones every frame; keeping them only costs memory).
    nonisolated(unsafe) private static let context = CIContext(options: [.cacheIntermediates: false, .name: "Inlay effects"])

    /// `base` with every visible effect in `effects` applied in order, at `base`'s own size, or
    /// `base` itself when none draws anything (nil only if rendering failed). `scale` is the
    /// image's pixels per point (lengths are in points); `frame` is what the crop shows, in image
    /// pixels with a top-left origin (a vignette darkens its edges), the whole image by default.
    public static func apply(_ effects: [ImageEffect], to base: CGImage, scale: CGFloat, frame: CGRect? = nil) -> CGImage? {
        let visible = effects.filter(\.isVisible)
        guard !visible.isEmpty else { return base }
        let size = CGSize(width: base.width, height: base.height)
        let frame = frame.map { $0.intersection(CGRect(origin: .zero, size: size)) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 }
            ?? CGRect(origin: .zero, size: size)
        let space = rgbSpace(base)
        var image = base
        // Core Image steps chain without leaving the GPU; a pass of our own needs the pixels first.
        var pending: CIImage?
        for e in visible {
            if let step = filter(e, size: size, scale: scale, frame: frame) {
                pending = step(pending ?? CIImage(cgImage: image))
            } else {
                if let p = pending {
                    guard let rendered = render(p, size: size, space: space) else { return nil }
                    image = rendered
                    pending = nil
                }
                guard let out = pixelPass(e, image, scale: scale, space: space) else { return nil }
                image = out
            }
        }
        if let p = pending { return render(p, size: size, space: space) }
        return image
    }

    /// `image` scaled by `k` (high quality), in its own colour space.
    public static func downscaled(_ image: CGImage, by k: CGFloat) -> CGImage? {
        let w = max(1, Int((CGFloat(image.width) * k).rounded())), h = max(1, Int((CGFloat(image.height) * k).rounded()))
        guard let ctx = bitmap(width: w, height: h, space: rgbSpace(image)) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: - Core Image steps

    /// The Core Image step for `e`, or nil for the kinds drawn by a pass of our own.
    private static func filter(_ e: ImageEffect, size: CGSize, scale: CGFloat, frame: CGRect) -> ((CIImage) -> CIImage)? {
        let extent = CGRect(origin: .zero, size: size)
        // Core Image's y runs up from the bottom; angles are counterclockwise either way.
        let radians = e.angle * .pi / 180
        switch e.kind {
        case .motionBlur:
            let radius = e.amount * scale
            return { img in
                // Edge pixels carry on past the image, so the blur doesn't fade the borders to clear.
                img.clampedToExtent()
                    .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: radius, kCIInputAngleKey: radians])
                    .cropped(to: extent)
            }
        case .chromaticAberration:
            let d = e.amount * scale
            let dx = cos(radians) * d, dy = sin(radians) * d
            return { img in
                let clamped = img.clampedToExtent()
                /// The image with one colour channel kept, the other two at zero, opaque where it was.
                func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, by t: CGAffineTransform) -> CIImage {
                    clamped.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                    ]).transformed(by: t)
                }
                // Red one way, blue the other, green in place. Each layer holds one channel (the others
                // zero), so taking the larger of each component puts the picture back together wherever
                // nothing moved, with fringes along edges across the shift. (Summing layers whose alpha
                // is zero doesn't work: a premultiplied pixel with no alpha has no colour either.)
                let red = channel(1, 0, 0, by: CGAffineTransform(translationX: dx, y: dy))
                let green = channel(0, 1, 0, by: .identity)
                let blue = channel(0, 0, 1, by: CGAffineTransform(translationX: -dx, y: -dy))
                return red.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: green])
                    .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: blue])
                    .cropped(to: extent)
            }
        case .vignette:
            let centre = CIVector(x: frame.midX, y: size.height - frame.midY)
            let halfDiagonal = hypot(frame.width, frame.height) / 2
            // Size 0 darkens from the middle; 100 keeps all but the corners clear.
            let radius = halfDiagonal * (0.25 + 0.85 * e.size / 100)
            let intensity = e.amount / 100 * 1.2
            return { img in
                img.applyingFilter("CIVignetteEffect", parameters: [
                    kCIInputCenterKey: centre, kCIInputRadiusKey: radius, kCIInputIntensityKey: intensity, "inputFalloff": 0.6,
                ]).cropped(to: extent)
            }
        case .focus:
            return focus(e, size: size, scale: scale, frame: frame)
        case .fade:
            return fade(e, size: size, frame: frame)
        case .grain, .dither, .halftone:
            return nil
        }
    }

    /// Focus: the picture blurred (and dimmed by `size` percent) everywhere but a rounded area,
    /// which stays sharp with a soft edge the blur's width.
    private static func focus(_ e: ImageEffect, size: CGSize, scale: CGFloat, frame: CGRect) -> (CIImage) -> CIImage {
        let extent = CGRect(origin: .zero, size: size)
        let radius = e.amount * scale, dim = e.size / 100
        let r = e.focusRect(in: frame).standardized
        // Core Image's y runs up.
        let area = CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
        let feather = max(1.5 * scale, radius * 0.6)
        return { img in
            var outside = radius > 0
                ? img.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius]).cropped(to: extent)
                : img
            if dim > 0 {
                // Premultiplied: scaling the colour (not the alpha) darkens without thinning.
                let k = CGFloat(1 - dim)
                outside = outside.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
                ])
            }
            let mask = CIImage(color: .white).cropped(to: area)
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: feather / 2])
                .composited(over: CIImage(color: .black)).cropped(to: extent)
            return img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: outside, kCIInputMaskImageKey: mask])
                .cropped(to: extent)
        }
    }

    /// Fade: toward the crop's edge in the direction `angle` (degrees, counterclockwise from
    /// pointing right; 270 is the bottom), over `size` percent of the crop, eased, into `color` or
    /// to transparent. `amount` is how far it goes at the edge.
    private static func fade(_ e: ImageEffect, size: CGSize, frame: CGRect) -> (CIImage) -> CIImage {
        let extent = CGRect(origin: .zero, size: size)
        let radians = e.angle * .pi / 180
        let d = CGPoint(x: cos(radians), y: sin(radians))
        let f = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
        let along = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)]
            .map { $0.x * d.x + $0.y * d.y }
        let end = along.max() ?? 0, start = end - ((end - (along.min() ?? 0)) * e.size / 100)
        let keep = CGFloat(1 - e.amount / 100)
        let color = e.color
        return { img in
            let mask = CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: d.x * start, y: d.y * start), "inputPoint1": CIVector(x: d.x * end, y: d.y * end),
                "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: keep, green: keep, blue: keep),
            ])?.outputImage?.cropped(to: extent) ?? CIImage(color: .white).cropped(to: extent)
            let behind = color.map { CIImage(color: CIColor(red: $0.r, green: $0.g, blue: $0.b, alpha: $0.a)).cropped(to: extent) }
                ?? CIImage(color: .clear).cropped(to: extent)
            return img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: behind, kCIInputMaskImageKey: mask])
                .cropped(to: extent)
        }
    }

    private static func render(_ image: CIImage, size: CGSize, space: CGColorSpace) -> CGImage? {
        context.createCGImage(image, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: space)
    }

    // MARK: - Pixel passes

    /// The image in 8-bit premultiplied BGRA (the exporter's format), changed in place by `body`.
    private static func pixelPass(_ e: ImageEffect, _ image: CGImage, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = bitmap(width: w, height: h, space: space), let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = Pixels(base: data.assumingMemoryBound(to: UInt8.self), width: w, height: h, rowBytes: ctx.bytesPerRow)
        switch e.kind {
        case .grain: Grain.apply(px, amount: e.amount / 100, cell: e.size * scale, seed: seed(e.id))
        case .dither: Dither.apply(px, palette: e.palette, method: e.method, cell: max(1, Int((e.size * scale).rounded())))
        case .halftone: Halftone.apply(px, spacing: max(2, e.size * scale), angle: e.angle * .pi / 180)
        default: break
        }
        return ctx.makeImage()
    }

    /// A stable 32-bit seed from an id (Swift's `hashValue` changes from run to run).
    static func seed(_ id: UUID) -> UInt32 {
        let u = id.uuid
        let bytes = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        var h: UInt32 = 2_166_136_261
        for b in bytes { h = (h ^ UInt32(b)) &* 16_777_619 }
        return h
    }

    static func rgbSpace(_ image: CGImage) -> CGColorSpace {
        image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    private static func bitmap(width: Int, height: Int, space: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
}

/// A BGRA8 premultiplied buffer, rows top first (a CGContext's memory). Shared across the threads
/// of one pass, each writing only its own rows.
struct Pixels: @unchecked Sendable {
    let base: UnsafeMutablePointer<UInt8>
    let width: Int
    let height: Int
    let rowBytes: Int

    /// Runs `body` over bands of rows on every core.
    func forEachBand(_ body: (Range<Int>) -> Void) {
        let bands = min(height, max(1, ProcessInfo.processInfo.activeProcessorCount * 4))
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            body((height * i / bands)..<(height * (i + 1) / bands))
        }
    }
}

/// Monochrome film grain: the same noise on all three channels, strongest in the midtones (as on
/// film, where shadows and highlights hold less of it), from a hash of each pixel's place and the
/// effect's seed. Grain larger than a pixel is smooth noise on a lattice `cell` pixels apart,
/// interpolated between its points, so it reads as clumps rather than squares.
enum Grain {
    static func apply(_ px: Pixels, amount: Double, cell: Double, seed: UInt32) {
        let cell = max(1, cell)
        let inv = 1 / cell
        let smooth = cell > 1.01
        // Interpolating between lattice points averages the noise down; this restores its spread.
        let strength = Float(amount * 70 * (smooth ? 1.6 : 1))
        px.forEachBand { rows in
            for y in rows {
                let row = px.base + y * px.rowBytes
                let gy = Double(y) * inv
                let y0 = Int(gy.rounded(.down)), ty = Float(gy - Double(y0))
                for x in 0..<px.width {
                    let p = row + x * 4
                    let a = p[3]
                    guard a > 0 else { continue }
                    let n: Float
                    if smooth {
                        let gx = Double(x) * inv
                        let x0 = Int(gx.rounded(.down)), tx = Float(gx - Double(x0))
                        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
                        let top = noise(x0, y0, seed) * (1 - sx) + noise(x0 + 1, y0, seed) * sx
                        let bottom = noise(x0, y0 + 1, seed) * (1 - sx) + noise(x0 + 1, y0 + 1, seed) * sx
                        n = top * (1 - sy) + bottom * sy
                    } else {
                        n = noise(x, y, seed)
                    }
                    let af = Float(a)
                    let b = Float(p[0]), g = Float(p[1]), r = Float(p[2])
                    let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / af
                    let weight = 0.35 + 2.6 * luma * (1 - luma)
                    // Premultiplied: the change is scaled by the pixel's coverage too.
                    let d = n * strength * weight * af / 255
                    p[0] = UInt8(min(max(b + d, 0), af).rounded())
                    p[1] = UInt8(min(max(g + d, 0), af).rounded())
                    p[2] = UInt8(min(max(r + d, 0), af).rounded())
                }
            }
        }
    }

    /// Roughly normal noise in about −1…1 at lattice point (x, y): the sum of two uniform values from an integer hash.
    @inline(__always) static func noise(_ x: Int, _ y: Int, _ seed: UInt32) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 ^ UInt32(truncatingIfNeeded: y) &* 0xD816_3841 ^ seed &* 0xCB1A_B31F
        h ^= h >> 16; h = h &* 0x7FEB_352D; h ^= h >> 15; h = h &* 0x846C_A68B; h ^= h >> 16
        let u1 = Float(h & 0xFFFF) / 65535, u2 = Float(h >> 16) / 65535
        return u1 + u2 - 1
    }
}

/// Reduces the picture to a few colours in blocks of `cell` pixels: each block takes its average
/// colour, quantized to the palette with an 8×8 Bayer threshold (ordered) or with Floyd–Steinberg
/// error diffusion. Each pixel keeps its own transparency.
enum Dither {
    static let bayer: [Float] = {
        let m: [Int] = [0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
                        3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21]
        return m.map { (Float($0) + 0.5) / 64 }
    }()

    /// A neutral near-black ink and near-white paper, sRGB 0…1, for mono and grays.
    static let ink: SIMD3<Float> = [0.11, 0.11, 0.118]
    static let paper: SIMD3<Float> = [0.96, 0.96, 0.97]

    struct Quantizer {
        let gray: Bool
        let levels: Float
        /// Levels per channel (colour) or along ink→paper (mono, grays).
        init(_ palette: ImageEffect.Palette) {
            switch palette {
            case .mono: gray = true; levels = 2
            case .gray: gray = true; levels = 4
            case .color: gray = false; levels = 4
            case .retro: gray = false; levels = 2
            }
        }

        /// `v` (0…1) snapped to a level; `t` is the threshold (0.5 rounds to the nearest).
        @inline(__always) func level(_ v: Float, _ t: Float) -> Float {
            let s = min(max(v, 0), 1) * (levels - 1)
            let f = s.rounded(.down)
            return (s - f > t ? f + 1 : f) / (levels - 1)
        }

        /// The colour (sRGB 0…1) for value(s) `c` already snapped.
        @inline(__always) func colour(_ c: SIMD3<Float>) -> SIMD3<Float> {
            gray ? Dither.ink + (Dither.paper - Dither.ink) * c.x : c
        }
    }

    static func apply(_ px: Pixels, palette: ImageEffect.Palette, method: ImageEffect.DitherMethod, cell: Int) {
        let q = Quantizer(palette)
        let cols = (px.width + cell - 1) / cell, rows = (px.height + cell - 1) / cell
        // Each block's average colour (unpremultiplied, 0…1), or the luma for mono and grays.
        var avg = [SIMD3<Float>](repeating: .zero, count: cols * rows)
        avg.withUnsafeMutableBufferPointer { out in
            let out = SendableBuffer(out)
            DispatchQueue.concurrentPerform(iterations: rows) { cy in
                for cx in 0..<cols {
                    var sum = SIMD3<Float>.zero, alpha: Float = 0
                    for y in (cy * cell)..<min(px.height, (cy + 1) * cell) {
                        let row = px.base + y * px.rowBytes
                        for x in (cx * cell)..<min(px.width, (cx + 1) * cell) {
                            let p = row + x * 4
                            sum += SIMD3(Float(p[2]), Float(p[1]), Float(p[0]))
                            alpha += Float(p[3])
                        }
                    }
                    var c = alpha > 0 ? sum / alpha : .zero
                    if q.gray { let l = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z; c = SIMD3(repeating: l) }
                    out[cy * cols + cx] = c
                }
            }
        }
        // Each block's palette value(s).
        switch method {
        case .bayer:
            for cy in 0..<rows {
                for cx in 0..<cols {
                    let t = bayer[(cy & 7) * 8 + (cx & 7)]
                    let c = avg[cy * cols + cx]
                    avg[cy * cols + cx] = SIMD3(q.level(c.x, t), q.level(c.y, t), q.level(c.z, t))
                }
            }
        case .floydSteinberg:
            // Serpentine, so the error doesn't drift in one direction.
            var work = avg
            for cy in 0..<rows {
                let leftToRight = cy % 2 == 0
                for i in 0..<cols {
                    let cx = leftToRight ? i : cols - 1 - i
                    let k = cy * cols + cx
                    let old = work[k]
                    let new = SIMD3(q.level(old.x, 0.5), q.level(old.y, 0.5), q.level(old.z, 0.5))
                    avg[k] = new
                    let err = old - new
                    let ahead = leftToRight ? 1 : -1
                    if cx + ahead >= 0, cx + ahead < cols { work[k + ahead] += err * (7.0 / 16) }
                    if cy + 1 < rows {
                        let below = k + cols
                        if cx - ahead >= 0, cx - ahead < cols { work[below - ahead] += err * (3.0 / 16) }
                        work[below] += err * (5.0 / 16)
                        if cx + ahead >= 0, cx + ahead < cols { work[below + ahead] += err * (1.0 / 16) }
                    }
                }
            }
        }
        // Paint each block in its colour, at each pixel's own coverage.
        avg.withUnsafeBufferPointer { values in
            let values = SendableBuffer(UnsafeMutableBufferPointer(mutating: values))
            px.forEachBand { band in
                for y in band {
                    let row = px.base + y * px.rowBytes
                    let cy = y / cell
                    for x in 0..<px.width {
                        let p = row + x * 4
                        let a = Float(p[3])
                        guard a > 0 else { continue }
                        let c = q.colour(values[cy * cols + x / cell]) * a
                        p[0] = UInt8(c.z.rounded())
                        p[1] = UInt8(c.y.rounded())
                        p[2] = UInt8(c.x.rounded())
                    }
                }
            }
        }
    }
}

/// Print-style halftone: a screen of dots `spacing` pixels apart, turned by `angle`, each dot in
/// its cell's average colour on paper and as large as the cell is dark (a dark cell's dot fills
/// it). Our own rather than Core Image's CMYK halftone, which pushes colours to the inks' and
/// breaks text into noise; this keeps a screenshot's colours and reads at a glance. Anchored at the
/// image's top-left corner, so the screen holds still under a new crop.
enum Halftone {
    static func apply(_ px: Pixels, spacing d: Double, angle: Double) {
        let c = cos(angle), s = sin(angle)
        // The lattice cells covering the image: (i, j) is centred at i·d along u and j·d along v,
        // where u = x·cos + y·sin and v = −x·sin + y·cos.
        let corners = [(0.0, 0.0), (Double(px.width), 0.0), (0.0, Double(px.height)), (Double(px.width), Double(px.height))]
        let us = corners.map { ($0.0 * c + $0.1 * s) / d }, vs = corners.map { (-$0.0 * s + $0.1 * c) / d }
        let i0 = Int(us.min()!.rounded(.down)) - 1, i1 = Int(us.max()!.rounded(.up)) + 1
        let j0 = Int(vs.min()!.rounded(.down)) - 1, j1 = Int(vs.max()!.rounded(.up)) + 1
        let ni = i1 - i0 + 1, nj = j1 - j0 + 1
        // Each cell's average colour (unpremultiplied, 0…1) over the square of side d around its centre, and its dot radius.
        var cells = [SIMD4<Float>](repeating: .zero, count: ni * nj)
        cells.withUnsafeMutableBufferPointer { out in
            let out = SendableBuffer(out)
            DispatchQueue.concurrentPerform(iterations: nj) { jj in
                let j = Double(jj + j0)
                for ii in 0..<ni {
                    let i = Double(ii + i0)
                    let cx = (i * c - j * s) * d, cy = (i * s + j * c) * d
                    let x0 = max(0, Int((cx - d / 2).rounded(.down))), x1 = min(px.width, Int((cx + d / 2).rounded(.up)))
                    let y0 = max(0, Int((cy - d / 2).rounded(.down))), y1 = min(px.height, Int((cy + d / 2).rounded(.up)))
                    guard x0 < x1, y0 < y1 else { continue }
                    var sum = SIMD3<Float>.zero, alpha: Float = 0
                    for y in y0..<y1 {
                        let row = px.base + y * px.rowBytes
                        for x in x0..<x1 {
                            let p = row + x * 4
                            sum += SIMD3(Float(p[2]), Float(p[1]), Float(p[0]))
                            alpha += Float(p[3])
                        }
                    }
                    guard alpha > 0 else { continue }
                    let colour = sum / alpha
                    let luma = 0.2126 * colour.x + 0.7152 * colour.y + 0.0722 * colour.z
                    // Area follows darkness, eased so mid-tones keep their weight on the paper (a plain
                    // 1 − luma washes them out); at full darkness the dot reaches the cell's corners.
                    let radius = Float(d) * 0.5 * (1 - pow(max(luma, 0), 1.6)).squareRoot() * 1.42
                    out[jj * ni + ii] = SIMD4(colour, radius)
                }
            }
        }
        let paper = Dither.paper
        cells.withUnsafeBufferPointer { cellsPtr in
            let cells = SendableBuffer(UnsafeMutableBufferPointer(mutating: cellsPtr))
            px.forEachBand { band in
                for y in band {
                    let row = px.base + y * px.rowBytes
                    let fy = Double(y) + 0.5
                    for x in 0..<px.width {
                        let p = row + x * 4
                        let a = Float(p[3])
                        guard a > 0 else { continue }
                        let fx = Double(x) + 0.5
                        let u = (fx * c + fy * s) / d, v = (-fx * s + fy * c) / d
                        let iu = Int(u.rounded(.down)), jv = Int(v.rounded(.down))
                        var out = paper
                        // The four nearest centres: a large dot spills into its neighbours' cells.
                        for (di, dj) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                            let ii = iu + di - i0, jj = jv + dj - j0
                            guard ii >= 0, ii < ni, jj >= 0, jj < nj else { continue }
                            let cell = cells[jj * ni + ii]
                            guard cell.w > 0 else { continue }
                            let du = (u - Double(iu + di)) * d, dv = (v - Double(jv + dj)) * d
                            let dist = Float((du * du + dv * dv).squareRoot())
                            // A pixel of soft edge, so the dots are round at any size.
                            let cover = min(max(cell.w - dist + 0.5, 0), 1)
                            if cover > 0 { out += (SIMD3(cell.x, cell.y, cell.z) - out) * cover }
                        }
                        let o = out * a
                        p[0] = UInt8(min(o.z, a).rounded())
                        p[1] = UInt8(min(o.y, a).rounded())
                        p[2] = UInt8(min(o.x, a).rounded())
                    }
                }
            }
        }
    }
}

/// A buffer handed to `concurrentPerform`'s threads, each touching only its own elements.
struct SendableBuffer<T>: @unchecked Sendable {
    let buffer: UnsafeMutableBufferPointer<T>
    init(_ b: UnsafeMutableBufferPointer<T>) { buffer = b }
    subscript(i: Int) -> T {
        get { buffer[i] }
        nonmutating set { buffer[i] = newValue }
    }
}
