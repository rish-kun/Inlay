import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

/// Where background photos live: a folder in the app's Caches, each photo a JPEG named by a hash
/// of the bytes it was made from (`BackgroundPhoto.id`). A document holds only that name, so a
/// capture kept in history (or a per-app style) needs no copy of its own, and the same photo
/// picked twice is stored once. Photos are scaled down to `maxSide` on the way in.
///
/// Why a copy rather than the user's own file: a capture restored next week still shows its
/// background after the original was moved, renamed or deleted, and nothing reads outside the
/// folder the user picked from. A photo is opened again whenever a document uses it, which keeps
/// it fresh; ones unused for `maxAge` go when another is added, unless something kept still names
/// them (`references`: a per-app style, a capture in history). A photo that has gone draws the
/// plain fill, as an unreadable picture always has.
public struct BackgroundStore: Sendable {
    public let directory: URL
    public static let maxSide = 3200
    /// Unused this long, a photo is removed (when another is added).
    public static let maxAge: TimeInterval = 45 * 86_400

    public init(directory: URL) { self.directory = directory }

    /// Tests point the app's store elsewhere.
    nonisolated(unsafe) public static var override: BackgroundStore?

    /// `~/Library/Caches/<bundle id>/Backgrounds`, or `$INLAY_BACKGROUNDS_DIR`.
    public static var standard: BackgroundStore {
        if let override { return override }
        if let dir = ProcessInfo.processInfo.environment["INLAY_BACKGROUNDS_DIR"], !dir.isEmpty {
            return BackgroundStore(directory: URL(fileURLWithPath: dir))
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return BackgroundStore(directory: caches.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "Backgrounds"))
    }

    public enum Failure: Error, Equatable {
        /// Not an image ImageIO can read.
        case unreadable
        /// The folder or file couldn't be written.
        case write(String)
    }

    public func url(for id: String) -> URL { directory.appending(path: "\(id).jpg") }

    /// A photo's file is in the store.
    public func contains(_ photo: BackgroundPhoto) -> Bool { FileManager.default.fileExists(atPath: url(for: photo.id).path) }

    /// Adds a picture (any format ImageIO reads; the bytes of a file or a download), scaled down
    /// to `maxSide` and kept as a JPEG. `name` and `credit` go into the returned value.
    public func add(data: Data, name: String? = nil, credit: PhotoCredit? = nil) throws(Failure) -> BackgroundPhoto {
        let id = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let file = url(for: id)
        if let size = Self.pixelSize(at: file) {
            touch(file)
            return BackgroundPhoto(id: id, width: size.width, height: size.height, name: name, credit: credit)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { throw .unreadable }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Self.maxSide,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { throw .unreadable }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .write(error.localizedDescription)
        }
        prune(now: Date(), keeping: Self.references.ids())
        // Written beside the final name, then moved over it: a reader never meets half a file.
        let tmp = directory.appending(path: ".\(id)-\(UUID().uuidString).jpg")
        guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw .write("Couldn't create \(tmp.lastPathComponent)")
        }
        // Transparent pictures go onto white: a JPEG has no alpha.
        let flat = Self.opaque(image) ?? image
        CGImageDestinationAddImage(dest, flat, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: tmp)
            throw .write("Couldn't write \(file.lastPathComponent)")
        }
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            try FileManager.default.moveItem(at: tmp, to: file)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw .write(error.localizedDescription)
        }
        return BackgroundPhoto(id: id, width: flat.width, height: flat.height, name: name, credit: credit)
    }

    /// Adds the picture in a file of the user's, named after it.
    public func add(fileAt url: URL, credit: PhotoCredit? = nil) throws(Failure) -> BackgroundPhoto {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw .unreadable }
        return try add(data: data, name: url.lastPathComponent, credit: credit)
    }

    /// The photo, at most `maxSide` on its longer side; nil if it's gone or unreadable. Reading
    /// it marks it as in use.
    public func load(_ photo: BackgroundPhoto, maxSide: Int = BackgroundStore.maxSide) -> CGImage? {
        let file = url(for: photo.id)
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        touch(file)
        return image
    }

    /// Removes photos not used for `maxAge`, except those in `kept` (ids that something kept still names).
    public func prune(now: Date, keeping kept: Set<String> = []) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for f in files where f.pathExtension == "jpg" && !kept.contains(f.deletingPathExtension().lastPathComponent) {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > Self.maxAge { try? fm.removeItem(at: f) }
        }
    }

    /// What the app keeps that names photos (per-app styles, capture history), asked each time the
    /// store prunes. Shared by every store value (the app has one folder).
    public static let references = PhotoReferences()

    private func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    private static func pixelSize(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    private static func opaque(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}

/// The photos things the app keeps still name, so pruning never takes one a pinned or learned
/// per-app style or a capture in history would draw. Each owner registers a source once; sources
/// are asked only when the store prunes (when a photo is added, off the main thread), so keeping
/// this costs nothing at launch or idle. Thread-safe.
public final class PhotoReferences: Sendable {
    private let sources = OSAllocatedUnfairLock<[String: @Sendable () -> Set<String>]>(initialState: [:])

    public init() {}

    /// Sets (or with nil removes) the source called `owner`. A source must be safe to call from any thread.
    public func register(_ owner: String, _ source: (@Sendable () -> Set<String>)?) {
        sources.withLock { $0[owner] = source }
    }

    /// Every photo id any source names now.
    public func ids() -> Set<String> {
        let all = sources.withLock { Array($0.values) }
        return all.reduce(into: Set<String>()) { $0.formUnion($1()) }
    }
}

extension Backdrop {
    /// The stored photo this backdrop's background is, if it is one.
    public var photoID: String? {
        if case .photo(let p) = fill { return p.id }
        return nil
    }
}
