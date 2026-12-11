import Annotations
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A batch of store images: one look, each screenshot with its own words, numbered files.
public enum StoreFiles {
    /// `store-01-appstore-6.9.png`: numbered in input order so a folder sorts as the listing will.
    public static func fileName(_ index: Int, preset: String) -> String {
        String(format: "store-%02d-%@.png", index + 1, preset)
    }

    /// Where image `index` of `count` goes for `out`: a folder (ends in / or exists as one) gets
    /// numbered names; a file is used as is for one image, and gains -1, -2 … for several.
    public static func destination(_ out: URL, isFolder: Bool, index: Int, count: Int, preset: String) -> URL {
        if isFolder { return out.appending(path: fileName(index, preset: preset)) }
        guard count > 1 else { return out }
        let ext = out.pathExtension.isEmpty ? "png" : out.pathExtension
        let stem = out.deletingPathExtension().lastPathComponent
        return out.deletingLastPathComponent().appending(path: "\(stem)-\(index + 1).\(ext)")
    }

    /// Draws one image (off the main thread is fine): the template's background (a photo, scene
    /// or finish prepared here), the device or card, the words, and the brand's marks.
    public static func render(_ inputs: StoreRenderer.Inputs, scale: CGFloat = 1) -> (image: CGImage, layout: StoreRenderer.Layout)? {
        let b = StoreRenderer.backdrop(inputs.template, brand: inputs.brand)
        return StoreRenderer.render(inputs, scale: scale) { ctx, size in PublishBackground.draw(b, in: ctx, size: size) }
    }

    /// The brand's logo, read from its file.
    public static func logo(_ kit: BrandKit?) -> CGImage? {
        guard let path = kit?.logoPath, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// PNG without an alpha channel (the image is drawn opaque), atomically.
    public static func write(_ image: CGImage, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).\(UUID().uuidString.prefix(6))")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }
}
