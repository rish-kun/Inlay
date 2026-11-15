import CoreGraphics

/// Reads single pixels in sRGB, like `PixelReader.color`, for a caller that reads one on every
/// pointer move (the overlay's loupe). While the overlay is on screen, each read from the
/// screen capture costs ~0.15 ms plus ~20 ns per pixel converted, so the probe copies a block
/// around the pointer unconverted (in the capture's own colour space and pixel layout, a
/// plain copy) and converts just the pixel asked for, from that copy. Call `reset()` when
/// the image is done with: images are told apart by identity, and none is retained.
/// Not thread-safe: use one per thread.
public final class PixelProbe {
    static let side = 96
    private let blockPixels = UnsafeMutablePointer<UInt8>.allocate(capacity: side * side * 4)
    private var blockContext: CGContext?
    private var blockImage: CGImage?
    private var source: ObjectIdentifier?
    /// The copied block, in top-left image pixels.
    private var block = CGRect.null
    /// sRGB colours already worked out, by the capture's own pixel value (screens repeat a few colours a lot).
    private var converted: [UInt32: RGBA8] = [:]
    private let pixel = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
    private let pixelContext: CGContext?

    public init() {
        blockPixels.initialize(repeating: 0, count: Self.side * Self.side * 4)
        pixel.initialize(repeating: 0, count: 4)
        pixelContext = Self.context(pixel, side: 1, space: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    deinit {
        blockPixels.deallocate()
        pixel.deallocate()
    }

    private static func context(_ data: UnsafeMutablePointer<UInt8>, side: Int, space: CGColorSpace) -> CGContext? {
        let ctx = CGContext(data: data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.interpolationQuality = .none
        ctx?.setBlendMode(.copy)
        return ctx
    }

    /// Forgets the copied block and colours (call when done with the image).
    public func reset() {
        source = nil
        block = .null
        blockImage = nil
        converted = [:]
    }

    /// The pixel at `point` (top-left origin, rounded down) in sRGB; nil outside the image.
    public func color(_ image: CGImage, at point: CGPoint) -> RGBA8? {
        let x = Int(point.x.rounded(.down)), y = Int(point.y.rounded(.down))
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        if source != ObjectIdentifier(image) || !block.contains(CGPoint(x: x, y: y)) {
            guard fill(from: image, around: x, y) else { return nil }
        }
        let bx = x - Int(block.minX), by = y - Int(block.minY)
        let i = (by * Self.side + bx) * 4
        let key = UInt32(blockPixels[i]) | UInt32(blockPixels[i + 1]) << 8 | UInt32(blockPixels[i + 2]) << 16 | UInt32(blockPixels[i + 3]) << 24
        if let c = converted[key] { return c }
        if blockImage == nil { blockImage = blockContext?.makeImage() }
        guard let pixelContext,
              let one = blockImage?.cropping(to: CGRect(x: x - Int(block.minX), y: y - Int(block.minY), width: 1, height: 1))
        else { return nil }
        pixelContext.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = PixelReader.unpremultiplied(pixel[2], pixel[1], pixel[0], pixel[3])
        if converted.count >= 4096 { converted.removeAll(keepingCapacity: true) }
        converted[key] = c
        return c
    }

    private func fill(from image: CGImage, around x: Int, _ y: Int) -> Bool {
        source = nil
        block = .null
        blockImage = nil
        let n = Self.side
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if blockContext?.colorSpace.map({ $0 == space }) != true {
            blockContext = Self.context(blockPixels, side: n, space: space)
            converted = [:]
        }
        let w = min(n, image.width), h = min(n, image.height)
        let r = CGRect(x: min(max(0, x - n / 2), image.width - w), y: min(max(0, y - n / 2), image.height - h), width: w, height: h)
        guard let blockContext, let part = image.cropping(to: r) else { return false }
        // Bitmap memory is top row first: the block's top-left pixel lands at the buffer's start,
        // and the block image's (0, 0) is that pixel.
        blockContext.draw(part, in: CGRect(x: 0, y: n - h, width: w, height: h))
        source = ObjectIdentifier(image)
        block = r
        return true
    }
}
