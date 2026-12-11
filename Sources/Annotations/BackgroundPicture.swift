import CoreGraphics
import Foundation

/// The picture a backdrop's background is drawn from when it isn't plain colour: a photo, the
/// desktop picture, a built-in scene, or any fill with a finish. Prepared off the main thread
/// (finishes take tens to hundreds of milliseconds) and drawn scaled to cover the canvas, by the
/// canvas and every export alike (`BackdropRenderer.drawFill`), so both show the same pixels.
///
/// Photos and scenes keep their own shape and are cropped to the canvas like a photo, so resizing
/// the padding never prepares them again. A finished gradient, mesh or colour is prepared in the
/// canvas's shape instead (a gradient cropped like a photo would lose its ends).
public enum BackgroundPicture {
    public enum Quality: String, Sendable {
        /// While a slider moves: small, so each step is quick.
        case preview
        /// What stays on the canvas and goes into exports.
        case full

        /// The longer side a picture is prepared at for a canvas: about the canvas's own (no more
        /// pixels than it will show), in steps of 400 so small changes to the padding reuse it, within
        /// 800 and the finishes' working side; a preview at most 720.
        func side(for canvas: CGSize) -> Int {
            let long = max(canvas.width, canvas.height)
            let full = min(BackgroundFinisher.workingSide, max(800, Int((long / 400).rounded(.up)) * 400))
            return self == .preview ? min(720, full) : full
        }
    }

    /// What the picture for `b` is made of, as a cache key: its fill, its finish and, for a
    /// finished plain fill, the canvas's shape. Nil when `b` is drawn straight from its colours.
    /// `source` names a picture fill's source (the desktop's, a file's, a photo's).
    public static func key(for b: Backdrop, canvas: CGSize, quality: Quality) -> String? {
        guard b.needsPicture else { return nil }
        let finish = b.backgroundFinish.flatMap { $0.isVisible ? "\($0.kind.rawValue):\(Int($0.amount.rounded()))" : nil } ?? "-"
        // An unfinished photo is the photo itself at whatever size it was read: one key for both.
        let size = finish == "-" && b.fill.isPicture ? "" : "|\(quality.side(for: canvas))"
        return "\(fillKey(b.fill))|\(finish)\(shapeKey(b, canvas: canvas))\(size)"
    }

    /// A picture fill's source, without finish: what has to be read from disk.
    public static func sourceKey(_ fill: Backdrop.Fill) -> String? {
        switch fill {
        case .wallpaper(let blur): "desktop:\(blur)"
        case .image(let path): "file:\(path)"
        case .photo(let p): "photo:\(p.id)"
        default: nil
        }
    }

    private static func fillKey(_ fill: Backdrop.Fill) -> String {
        switch fill {
        case .wallpaper, .image, .photo: sourceKey(fill) ?? ""
        case .builtin(let name): "builtin:\(scene(name).rawValue)"
        default: "fill:\(fill)"
        }
    }

    private static func shapeKey(_ b: Backdrop, canvas: CGSize) -> String {
        guard drawsInCanvasShape(b.fill), canvas.width > 0, canvas.height > 0 else { return "" }
        return String(format: "|%.3f", canvas.width / canvas.height)
    }

    /// A finished plain fill is prepared in the canvas's shape (see the type's comment).
    static func drawsInCanvasShape(_ fill: Backdrop.Fill) -> Bool {
        switch fill {
        case .solid, .gradient, .mesh: true
        default: false
        }
    }

    /// The scene a built-in fill names (the first for a name this version doesn't know).
    public static func scene(_ name: String) -> BuiltinBackground { BuiltinBackground(rawValue: name) ?? .dunes }

    /// Prepares the picture for `b` on a canvas of `canvas` pixels. `source` reads a picture fill's
    /// picture (nil: unreadable, and so is the result). Blocking: call it off the main thread.
    /// Cached by `key`, so asking again (an export after the canvas, a finish picked again) is free.
    public static func render(_ b: Backdrop, canvas: CGSize, quality: Quality, source: () -> CGImage?) -> CGImage? {
        guard let key = key(for: b, canvas: canvas, quality: quality) else { return nil }
        if let hit = cache.get(key) { return hit }
        let side = quality.side(for: canvas)
        let raw: CGImage?
        switch b.fill {
        case .wallpaper, .image, .photo:
            raw = source()
        case .builtin(let name):
            // 3:2, `side` wide, scaled to cover like a photo.
            raw = scenery(scene(name), width: side, height: side * 2 / 3)
        case .solid, .gradient, .mesh:
            raw = plainFill(b.fill, canvas: canvas, side: side)
        }
        guard let raw else { return nil }
        var out = raw
        if let f = b.backgroundFinish, f.isVisible {
            guard let finished = BackgroundFinisher.apply(f, to: raw, maxSide: side) else { return nil }
            out = finished
        }
        cache.put(key, out)
        return out
    }

    /// A built-in scene, kept once drawn (they're the same every time).
    public static func scenery(_ scene: BuiltinBackground, width: Int, height: Int) -> CGImage? {
        let key = "scene:\(scene.rawValue):\(width)x\(height)"
        // Chip-sized ones are kept apart, so the grid's thumbnails never push out a full picture.
        let store = width * height <= 40_000 ? thumbnails : cache
        if let hit = store.get(key) { return hit }
        guard let image = BuiltinBackgrounds.render(scene, width: width, height: height) else { return nil }
        store.put(key, image)
        return image
    }

    /// A colour, gradient or mesh drawn in the canvas's shape, `side` pixels on its longer side.
    private static func plainFill(_ fill: Backdrop.Fill, canvas: CGSize, side: Int) -> CGImage? {
        let aspect = canvas.width > 0 && canvas.height > 0 ? canvas.width / canvas.height : 1.5
        let w = aspect >= 1 ? side : max(1, Int((CGFloat(side) * aspect).rounded()))
        let h = aspect >= 1 ? max(1, Int((CGFloat(side) / aspect).rounded())) : side
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let size = CGSize(width: w, height: h)
        BackdropRenderer.drawFill(Backdrop(fill: fill), layout: BackdropLayout(canvas: size, content: CGRect(origin: .zero, size: size)),
                                  scale: 1, wallpaper: nil, in: ctx)
        return ctx.makeImage()
    }

    /// The picture prepared under `key`, if it's still kept.
    public static func cached(_ key: String) -> CGImage? { cache.get(key) }

    /// Drops every prepared picture (tests; memory pressure).
    public static func purge() { cache.removeAll(); thumbnails.removeAll() }

    /// The last few prepared pictures, by key. Small: each full-size one is ~13 MB.
    static let cache = PictureCache(limit: 6)
    static let thumbnails = PictureCache(limit: 24)
}

/// A small least-recently-used cache of images, safe from any thread.
final class PictureCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(key: String, image: CGImage)] = []
    let limit: Int

    init(limit: Int) { self.limit = limit }

    func get(_ key: String) -> CGImage? {
        lock.withLock {
            guard let i = entries.firstIndex(where: { $0.key == key }) else { return nil }
            let e = entries.remove(at: i)
            entries.append(e)
            return e.image
        }
    }

    func put(_ key: String, _ image: CGImage) {
        lock.withLock {
            entries.removeAll { $0.key == key }
            entries.append((key, image))
            if entries.count > limit { entries.removeFirst(entries.count - limit) }
        }
    }

    func removeAll() { lock.withLock { entries.removeAll() } }
}
