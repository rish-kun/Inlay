import CoreGraphics
import Foundation
import ImageIO

public enum ImageEncoderError: Error, Equatable {
    case encodeFailed
}

public enum ImageEncoder {
    /// More distinct (5-bit quantised) colours than this in a 64×64 sample
    /// means photographic content. Tunable (spec §9).
    static let photoColorThreshold = 1_500

    /// The concrete format to write; never returns `.auto`.
    public static func resolvedFormat(_ format: SaveFormat, for image: CGImage) -> SaveFormat {
        guard format == .auto else { return format }
        var seen = Set<UInt16>()
        for p in PixelReader.downsample(image, to: 64) {
            seen.insert(UInt16(p.r >> 3) << 10 | UInt16(p.g >> 3) << 5 | UInt16(p.b >> 3))
        }
        return seen.count > photoColorThreshold ? .heic : .png
    }

    public static func encode(_ image: CGImage, as format: SaveFormat, downscaleTo1x: Bool, scale: CGFloat) throws -> Data {
        let concrete = resolvedFormat(format, for: image)
        var source = image
        if downscaleTo1x, scale > 1 {
            source = try downscale(image, by: scale)
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, concrete.utType.identifier as CFString, 1, nil) else {
            throw ImageEncoderError.encodeFailed
        }
        var props: [CFString: Any] = [:]
        switch concrete {
        case .jpeg: props[kCGImageDestinationLossyCompressionQuality] = 0.9
        case .heic: props[kCGImageDestinationLossyCompressionQuality] = 0.85
        case .png, .auto: break
        }
        CGImageDestinationAddImage(dest, source, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageEncoderError.encodeFailed }
        return data as Data
    }

    private static func downscale(_ image: CGImage, by scale: CGFloat) throws -> CGImage {
        let w = max(1, Int((CGFloat(image.width) / scale).rounded()))
        let h = max(1, Int((CGFloat(image.height) / scale).rounded()))
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ImageEncoderError.encodeFailed
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw ImageEncoderError.encodeFailed }
        return out
    }
}
