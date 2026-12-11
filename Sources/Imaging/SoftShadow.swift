import Accelerate
import CoreGraphics
import CoreImage

/// Soft shadows for shapes that aren't rectangles (devices, tilted or in perspective), and the
/// perspective warp that tilts a device back.
public enum SoftShadow {
    /// `path` (pixels, y down) filled black at `opacity`, blurred by about `blur` pixels and moved by
    /// `offset`; returned with the rect, in the path's space, to draw it into upright.
    ///
    /// A shadow is all low frequencies, so it's drawn and blurred at ~1/6 of its blur and scaled
    /// up: a full-size Core Graphics shadow costs a full-size blurred buffer.
    public static func image(_ path: CGPath, blur: CGFloat, opacity: CGFloat, offset: CGSize = .zero) -> (image: CGImage, rect: CGRect)? {
        let box = path.boundingBoxOfPath
        guard !box.isNull, box.width > 0, box.height > 0 else { return nil }
        return render(box: box, blur: blur, offset: offset) { ctx in
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: opacity))
            ctx.fillPath()
        }
    }

    /// The shadow of a picture's opaque parts: `image` drawn upright into `rect` (pixels, y down).
    public static func image(mask image: CGImage, in rect: CGRect, blur: CGFloat, opacity: CGFloat, offset: CGSize = .zero) -> (image: CGImage, rect: CGRect)? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        return render(box: rect, blur: blur, offset: offset) { ctx in
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: CGRect(origin: .zero, size: rect.size), mask: image)
            ctx.setFillColor(CGColor(gray: 0, alpha: opacity))
            ctx.fill(CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        }
    }

    /// Draws the shape (`draw`, in the caller's pixels, y down) small, blurs it, and says where it goes.
    private static func render(box: CGRect, blur: CGFloat, offset: CGSize, draw: (CGContext) -> Void) -> (image: CGImage, rect: CGRect)? {
        let blur = max(blur, 1)
        let rect = box.insetBy(dx: -blur * 1.5, dy: -blur * 1.5)
        let f = max(1, blur / 6)
        let w = max(1, Int((rect.width / f).rounded(.up))), h = max(1, Int((rect.height / f).rounded(.up)))
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let tmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let data = ctx.data, let tmpData = tmp.data else { return nil }
        // Y down, in the caller's pixels.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1 / f, y: -1 / f)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        draw(ctx)
        // Two tent passes ≈ a Gaussian about as wide as Core Graphics' `blur`.
        let k = UInt32(max(3, Int(blur / f)) | 1)
        var a = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        var t = vImage_Buffer(data: tmpData, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        vImageTentConvolve_ARGB8888(&a, &t, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        vImageTentConvolve_ARGB8888(&t, &a, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
        guard let image = ctx.makeImage() else { return nil }
        return (image, CGRect(x: rect.minX + offset.width, y: rect.minY + offset.height, width: CGFloat(w) * f, height: CGFloat(h) * f))
    }

    /// Draws `image` upright into `rect` of a y-down context.
    public static func drawUpright(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// `image` warped so its corners land on `corners` (top-left, top-right, bottom-right,
    /// bottom-left; pixels, y down, relative to the image's own top-left), with the rect they span.
    /// Nil if Core Image can't render it.
    public static func perspective(_ image: CGImage, corners: [CGPoint]) -> (image: CGImage, rect: CGRect)? {
        guard corners.count == 4 else { return nil }
        let h = CGFloat(image.height)
        // Core Image is y up.
        func ci(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: h - p.y) }
        guard let filter = CIFilter(name: "CIPerspectiveTransform") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(ci(corners[0]), forKey: "inputTopLeft")
        filter.setValue(ci(corners[1]), forKey: "inputTopRight")
        filter.setValue(ci(corners[2]), forKey: "inputBottomRight")
        filter.setValue(ci(corners[3]), forKey: "inputBottomLeft")
        guard let out = filter.outputImage else { return nil }
        let extent = out.extent.integral
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false])
        guard let cg = context.createCGImage(out, from: extent, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        return (cg, CGRect(x: extent.minX, y: h - extent.maxY, width: extent.width, height: extent.height))
    }
}
