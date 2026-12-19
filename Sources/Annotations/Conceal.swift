import Accelerate
import CoreGraphics
import Foundation

/// Blur, pixelate and erase. Each works only on its own rect (plus a small margin), read
/// from a render of the base and every annotation below it, so nothing full-size is copied.
///
/// Memory: every pixel buffer here is a Core Graphics bitmap context (`data: nil`), which is
/// VM-allocated and handed back to the system when freed. Equivalent Swift arrays went
/// through malloc, which kept tens of MB of freed pages dirty after the editor closed.
public enum Conceal {
    /// The concealed pixels for a `.conceal` annotation and the image-pixel rect they cover
    /// (clamped to the base and any pasted pixels beneath it).
    /// `cache` shares results within one render pass, so a stack of overlapping blurs costs
    /// one render each instead of doubling with every layer.
    public static func render(_ a: Annotation, below: [Annotation], context: RenderContext, scale: CGFloat,
                              cache: ConcealCache? = nil) -> (image: CGImage, rect: CGRect)? {
        if let hit = cache?.patches[a.id] { return hit }
        let result = compute(a, below: below, context: context, scale: scale, cache: cache ?? ConcealCache())
        cache?.patches[a.id] = .some(result)
        return result
    }

    static func sourceBounds(for rect: CGRect, base: CGImage, below: [Annotation]) -> CGRect {
        var imageRect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        // A paste can extend the canvas. Its redaction must reach the same pixels.
        if !imageRect.contains(rect) {
            for layer in below {
                if case .image(_, let box) = layer.shape, box.intersects(rect) { imageRect = imageRect.union(box.integral) }
            }
        }
        return imageRect
    }

    private static func compute(_ a: Annotation, below: [Annotation], context: RenderContext, scale: CGFloat,
                                cache: ConcealCache) -> (image: CGImage, rect: CGRect)? {
        guard case .conceal(let rect, let mode, let regions) = a.shape else { return nil }
        let base = context.base
        let imageRect = sourceBounds(for: rect, base: base, below: below)
        let r = rect.integral.intersection(imageRect)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let strength = min(max(a.style.sizeStep, 0), 7)
        let margin = CGFloat(mode.blurs ? kernel(strength: strength, scale: scale) : 1)
        let src = r.insetBy(dx: -margin, dy: -margin).intersection(imageRect)
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // Only what actually reaches into the source area matters.
        let under = below.filter { AnnotationGeometry.bounds($0, scale: scale).intersects(src) }
        guard let source = PixelBuffer(rendering: src, below: under, context: context, scale: scale, space: space, cache: cache),
              let out = PixelBuffer(width: Int(r.width), height: Int(r.height), space: space) else { return nil }
        let local = CGRect(x: r.minX - src.minX, y: r.minY - src.minY, width: r.width, height: r.height)
        let localRegions = regions.map { $0.intersection(r).offsetBy(dx: -src.minX, dy: -src.minY) }.filter { !$0.isNull && $0.width >= 1 && $0.height >= 1 }
        switch mode {
        case .blur: blur(source, rect: local, regions: [local], kernel: kernel(strength: strength, scale: scale), into: out)
        case .blurText: blur(source, rect: local, regions: localRegions, kernel: kernel(strength: strength, scale: scale), into: out)
        case .pixelate: pixelate(source, rect: local, regions: [local], block: block(strength: strength, scale: scale), into: out)
        case .erase: erase(source, rect: local, regions: [local], into: out)
        case .pixelateText: pixelate(source, rect: local, regions: localRegions, block: block(strength: strength, scale: scale), into: out)
        case .eraseText: erase(source, rect: local, regions: localRegions, into: out)
        }
        return out.ctx.makeImage().map { ($0, r) }
    }

    /// Tent kernel side in pixels: strong enough that body text can't be read back.
    static func kernel(strength: Int, scale: CGFloat) -> Int { Int((10 + CGFloat(strength) * 6) * scale) | 1 }
    static func block(strength: Int, scale: CGFloat) -> Int { max(2, Int((6 + CGFloat(strength) * 3) * scale)) }

    // MARK: Modes

    /// Two tent-convolution passes over the source (rect plus margin), then each region copied
    /// out. Pixels outside the regions stay transparent.
    static func blur(_ source: PixelBuffer, rect: CGRect, regions: [CGRect], kernel k: Int, into out: PixelBuffer) {
        guard let tmp = PixelBuffer(width: source.width, height: source.height, space: source.ctx.colorSpace!) else { return }
        var va = source.vImage, vb = tmp.vImage
        let k32 = UInt32(k)
        let flags = vImage_Flags(kvImageEdgeExtend)
        // vImage's own scratch buffer, VM-backed like everything else here.
        let tempSize = vImageTentConvolve_ARGB8888(&va, &vb, nil, 0, 0, k32, k32, nil, flags | vImage_Flags(kvImageGetTempBufferSize))
        let scratch = tempSize > 0 ? VMBuffer(size: tempSize) : nil
        vImageTentConvolve_ARGB8888(&va, &vb, scratch?.pointer, 0, 0, k32, k32, nil, flags)
        vImageTentConvolve_ARGB8888(&vb, &va, scratch?.pointer, 0, 0, k32, k32, nil, flags)
        for region in regions {
            out.copy(from: source, rect: region.integral, to: CGPoint(x: region.integral.minX - rect.minX, y: region.integral.minY - rect.minY))
        }
    }

    /// Blocks of `block` px aligned to each region's top-left, each the exact mean of its
    /// pixels. Pixels outside the regions stay transparent.
    static func pixelate(_ source: PixelBuffer, rect: CGRect, regions: [CGRect], block: Int, into out: PixelBuffer) {
        let ox = Int(rect.minX), oy = Int(rect.minY)
        for region in regions {
            let rg = region.integral
            var by = Int(rg.minY)
            while by < Int(rg.maxY) {
                let y1 = min(by + block, Int(rg.maxY))
                var bx = Int(rg.minX)
                while bx < Int(rg.maxX) {
                    let x1 = min(bx + block, Int(rg.maxX))
                    var sum = SIMD4<Int>.zero, n = 0
                    for y in by..<y1 { for x in bx..<x1 { sum &+= SIMD4<Int>(truncatingIfNeeded: source.pixel(x, y)); n += 1 } }
                    let avg = SIMD4<UInt8>(truncatingIfNeeded: sum / n)
                    for y in by..<y1 { for x in bx..<x1 { out.set(x - ox, y - oy, avg) } }
                    bx = x1
                }
                by = y1
            }
        }
    }

    /// Fills each region with a Coons patch built from the pixels just outside it, which
    /// recreates flat or gradient UI backgrounds without seams.
    static func erase(_ source: PixelBuffer, rect: CGRect, regions: [CGRect], into out: PixelBuffer) {
        let ox = Int(rect.minX), oy = Int(rect.minY)
        for region in regions {
            let rg = region.integral
            let x0 = Int(rg.minX), y0 = Int(rg.minY), w = Int(rg.width), h = Int(rg.height)
            guard w > 0, h > 0 else { continue }
            // The 1-px ring just outside the region, or its own edge where the source ends.
            let top = y0 - 1 >= 0 ? y0 - 1 : y0, bottom = y0 + h < source.height ? y0 + h : y0 + h - 1
            let left = x0 - 1 >= 0 ? x0 - 1 : x0, right = x0 + w < source.width ? x0 + w : x0 + w - 1
            let T = smooth((0..<w).map { source.pixel(x0 + $0, top) }), B = smooth((0..<w).map { source.pixel(x0 + $0, bottom) })
            let L = smooth((0..<h).map { source.pixel(left, y0 + $0) }), R = smooth((0..<h).map { source.pixel(right, y0 + $0) })
            let p00 = (T[0] + L[0]) / 2, p10 = (T[w - 1] + R[0]) / 2
            let p01 = (B[0] + L[h - 1]) / 2, p11 = (B[w - 1] + R[h - 1]) / 2
            for j in 0..<h {
                let v = h > 1 ? Double(j) / Double(h - 1) : 0.5
                for i in 0..<w {
                    let u = w > 1 ? Double(i) / Double(w - 1) : 0.5
                    let ruled = (1 - v) * T[i] + v * B[i] + (1 - u) * L[j] + u * R[j]
                    let corners = (1 - u) * (1 - v) * p00 + u * (1 - v) * p10 + (1 - u) * v * p01 + u * v * p11
                    let c = (ruled - corners).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                    out.set(x0 + i - ox, y0 + j - oy, SIMD4<UInt8>(c, rounding: .toNearestOrAwayFromZero))
                }
            }
        }
    }

    /// A 5-tap running mean along a border, so one odd pixel doesn't streak across the fill.
    private static func smooth(_ px: [SIMD4<UInt8>]) -> [SIMD4<Double>] {
        let v = px.map { SIMD4<Double>(Double($0[0]), Double($0[1]), Double($0[2]), Double($0[3])) }
        return v.indices.map { i in
            let lo = max(0, i - 2), hi = min(v.count - 1, i + 2)
            var s = SIMD4<Double>.zero
            for j in lo...hi { s += v[j] }
            return s / Double(hi - lo + 1)
        }
    }
}

/// Conceal results for one render pass (one export, or one canvas refresh), by annotation id.
public final class ConcealCache: @unchecked Sendable {
    let clips: [UUID: CGRect]
    var patches: [UUID: (image: CGImage, rect: CGRect)?] = [:]
    public init(clips: [UUID: CGRect] = [:]) { self.clips = clips }
}

/// An 8-bit premultiplied BGRA bitmap context with row 0 at the top of `pointer`'s memory.
/// BGRA matches ScreenCaptureKit captures, so drawing them needs no conversion. The conceal
/// maths treats the four channels alike, so the order doesn't matter to it.
final class PixelBuffer {
    let width: Int
    let height: Int
    let ctx: CGContext
    private let pointer: UnsafeMutablePointer<UInt8>
    private let rowBytes: Int

    init?(width: Int, height: Int, space: CGColorSpace) {
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = ctx.data else { return nil }
        self.width = width
        self.height = height
        self.ctx = ctx
        pointer = data.assumingMemoryBound(to: UInt8.self)
        rowBytes = ctx.bytesPerRow
    }

    /// `rect` (image pixels) of the base with `below` drawn over it, as the canvas shows it.
    convenience init?(rendering rect: CGRect, below: [Annotation], context: RenderContext, scale: CGFloat, space: CGColorSpace,
                      cache: ConcealCache) {
        self.init(width: Int(rect.width), height: Int(rect.height), space: space)
        let base = context.base
        ctx.draw(base, in: CGRect(x: -rect.minX, y: rect.maxY - CGFloat(base.height), width: CGFloat(base.width), height: CGFloat(base.height)))
        if !below.isEmpty {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -rect.minX, y: -rect.minY)
            AnnotationRenderer.drawAll(below, in: ctx, scale: scale, context: context, cache: cache, clips: cache.clips)
            ctx.restoreGState()
        }
    }

    var vImage: vImage_Buffer {
        vImage_Buffer(data: pointer, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
    }

    @inline(__always) func pixel(_ x: Int, _ y: Int) -> SIMD4<UInt8> {
        let i = min(max(y, 0), height - 1) * rowBytes + min(max(x, 0), width - 1) * 4
        return SIMD4(pointer[i], pointer[i + 1], pointer[i + 2], pointer[i + 3])
    }

    @inline(__always) func set(_ x: Int, _ y: Int, _ p: SIMD4<UInt8>) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let i = y * rowBytes + x * 4
        pointer[i] = p[0]; pointer[i + 1] = p[1]; pointer[i + 2] = p[2]; pointer[i + 3] = p[3]
    }

    /// Copies `rect` of `source` into this buffer at `origin` (default: the top-left).
    func copy(from source: PixelBuffer, rect: CGRect, to origin: CGPoint = .zero) {
        let dx = Int(origin.x), dy = Int(origin.y), sx = Int(rect.minX), sy = Int(rect.minY)
        let w = min(Int(rect.width), width - dx, source.width - sx), h = min(Int(rect.height), height - dy, source.height - sy)
        guard dx >= 0, dy >= 0, sx >= 0, sy >= 0, w > 0, h > 0 else { return }
        for y in 0..<h {
            let src = source.pointer + (sy + y) * source.rowBytes + sx * 4
            (pointer + (dy + y) * rowBytes + dx * 4).update(from: src, count: w * 4)
        }
    }
}

/// Anonymous VM memory, returned to the system on deinit.
final class VMBuffer {
    let pointer: UnsafeMutableRawPointer
    private let size: Int

    init?(size: Int) {
        let p = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let p, p != MAP_FAILED else { return nil }
        pointer = p
        self.size = size
    }

    deinit { munmap(pointer, size) }
}
