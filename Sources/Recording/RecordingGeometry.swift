import CoreGraphics

/// Where a recording sits on screen and the size of its video: the recorded region in global
/// CoreGraphics points (top-left origin, y down) and the frame size in pixels. Retina displays
/// record at their pixel density, so text stays as sharp as on screen; very large regions are
/// scaled to what the encoder takes. Click highlights are drawn at `pixel(forGlobal:)`.
public struct RecordingGeometry: Sendable, Equatable {
    public var region: CGRect
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(region: CGRect, pixelWidth: Int, pixelHeight: Int) {
        self.region = region
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// `region` at `scale` pixels per point, its long side kept within `maxLongSide`, both sides even
    /// (H.264 and HEVC encode whole 2×2 chroma blocks) and at least 2.
    public init(region: CGRect, scale: CGFloat, maxLongSide: Int) {
        let size = Self.pixelSize(points: region.size, scale: scale, maxLongSide: maxLongSide)
        self.init(region: region, pixelWidth: size.width, pixelHeight: size.height)
    }

    public static func pixelSize(points: CGSize, scale: CGFloat, maxLongSide: Int) -> (width: Int, height: Int) {
        var w = max(1, points.width * max(scale, 1)), h = max(1, points.height * max(scale, 1))
        let long = max(w, h)
        if long > CGFloat(maxLongSide) {
            let k = CGFloat(maxLongSide) / long
            w *= k
            h *= k
        }
        func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded(.down)) & ~1) }
        return (even(w), even(h))
    }

    /// The longest side each codec is given: H.264 encoders stop at 4096 pixels; HEVC goes to 8K.
    public static func maxLongSide(for codec: RecordingCodec) -> Int { codec == .hevc ? 8192 : 4096 }

    /// Video pixels per screen point (2 on a Retina display, unless the region was scaled down).
    public var pixelsPerPoint: CGFloat { region.width > 0 ? CGFloat(pixelWidth) / region.width : 1 }

    /// A point on screen (global CG points) in the video, in pixels from its top left; nil outside it.
    public func pixel(forGlobal p: CGPoint) -> CGPoint? {
        guard region.width > 0, region.height > 0, region.contains(p) else { return nil }
        return CGPoint(x: (p.x - region.minX) / region.width * CGFloat(pixelWidth),
                       y: (p.y - region.minY) / region.height * CGFloat(pixelHeight))
    }
}
