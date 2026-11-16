import Annotations
import CoreGraphics
import Foundation
import ImageIO
import Imaging

/// Restore Previous Capture: the last few captures, each with the document it was last edited
/// into, on disk in the app's Caches folder (never held in memory). At most `limit` entries and
/// about `byteCap` bytes in all; the oldest go first. Every file operation runs on one serial
/// background queue, in the order asked, so a capture is written before it can be edited or read.
final class CaptureHistory: Sendable {
    let directory: URL
    let limit: Int
    let byteCap: Int
    private let queue = DispatchQueue(label: "dev.snapline.history", qos: .utility)

    init(directory: URL, limit: Int = 5, byteCap: Int = 50_000_000) {
        self.directory = directory
        self.limit = limit
        self.byteCap = byteCap
    }

    /// `~/Library/Caches/<bundle id>/History`.
    static var standardDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "History")
    }

    struct Entry: Sendable {
        var id: String
        var image: CGImage
        var scale: CGFloat
        var document: EditorDocument.Snapshot?
        var images: [UUID: CGImage]
    }

    enum Target: Sendable {
        case newest
        /// The entry before (`older`) or after `id`; with no id, the newest when going back.
        case neighbour(of: String?, older: Bool)
    }

    private struct Meta: Codable { var scale: CGFloat }
    private static let captureFile = "capture.png", metaFile = "meta.json", documentFile = "document.json"

    /// Keeps `image` as the newest capture and returns its id at once; the file is written later.
    func add(_ image: CGImage, scale: CGFloat) -> String {
        // Nanoseconds first, so names sort by age.
        let id = String(format: "%019llu-", clock_gettime_nsec_np(CLOCK_REALTIME)) + UUID().uuidString.prefix(8)
        queue.async { [self] in
            let dir = directory.appending(path: id)
            guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
                  Self.writePNG(image, to: dir.appending(path: Self.captureFile)),
                  let meta = try? JSONEncoder().encode(Meta(scale: scale)),
                  (try? meta.write(to: dir.appending(path: Self.metaFile), options: .atomic)) != nil
            else { try? FileManager.default.removeItem(at: dir); return }
            prune()
        }
        return id
    }

    /// Keeps what an editor of capture `id` left: its document, the images its annotations show,
    /// and `base` when Rotate or Rasterize replaced the capture's pixels. Nothing if `id` is gone.
    func save(id: String, document: EditorDocument.Snapshot, images: [UUID: CGImage], base: CGImage?) {
        queue.async { [self] in
            let dir = directory.appending(path: id), fm = FileManager.default
            guard fm.fileExists(atPath: dir.appending(path: Self.captureFile).path) else { return }
            if let base { _ = Self.writePNG(base, to: dir.appending(path: Self.captureFile)) }
            if let data = try? JSONEncoder().encode(document) { try? data.write(to: dir.appending(path: Self.documentFile), options: .atomic) }
            // Pasted images by id: stale ones go; a turned base turned them too, so they're rewritten.
            let wanted = Set(images.keys.map { "\($0.uuidString).png" })
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".png") && name != Self.captureFile {
                if !wanted.contains(name) || base != nil { try? fm.removeItem(at: dir.appending(path: name)) }
            }
            for (id, image) in images {
                let url = dir.appending(path: "\(id.uuidString).png")
                if !fm.fileExists(atPath: url.path) { _ = Self.writePNG(image, to: url) }
            }
            prune()
        }
    }

    /// Reads the entry `target` names, then hands it (or nil if there's none) to `done` on the main actor.
    func load(_ target: Target, done: @escaping @MainActor @Sendable (Entry?) -> Void) {
        queue.async { [self] in
            let ids = ids()
            let id: String?
            switch target {
            case .newest: id = ids.first
            case .neighbour(nil, let older): id = older ? ids.first : nil
            case .neighbour(let current?, let older):
                // Newest first: older entries sort after `current`.
                id = older ? ids.first { $0 < current } : ids.last { $0 > current }
            }
            let entry = id.flatMap(read)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(entry) } }
        }
    }

    /// Entry ids, newest first.
    private func ids() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted(by: >)
    }

    private func read(_ id: String) -> Entry? {
        let dir = directory.appending(path: id)
        guard let meta = (try? Data(contentsOf: dir.appending(path: Self.metaFile))).flatMap({ try? JSONDecoder().decode(Meta.self, from: $0) }),
              let image = Self.readPNG(dir.appending(path: Self.captureFile)) else { return nil }
        let document = (try? Data(contentsOf: dir.appending(path: Self.documentFile)))
            .flatMap { try? JSONDecoder().decode(EditorDocument.Snapshot.self, from: $0) }
        var images: [UUID: CGImage] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name != Self.captureFile {
            if name.hasSuffix(".png"), let uuid = UUID(uuidString: String(name.dropLast(4))), let img = Self.readPNG(dir.appending(path: name)) {
                images[uuid] = img
            }
        }
        return Entry(id: id, image: image, scale: meta.scale, document: document, images: images)
    }

    /// Keeps the newest `limit` entries, then drops the oldest until they fit `byteCap` (the
    /// newest always stays).
    private func prune() {
        let fm = FileManager.default
        var ids = ids()
        for id in ids.dropFirst(limit) { try? fm.removeItem(at: directory.appending(path: id)) }
        ids = Array(ids.prefix(limit))
        var sizes = ids.map { id in
            ((try? fm.contentsOfDirectory(at: directory.appending(path: id), includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
        while ids.count > 1, sizes.reduce(0, +) > byteCap {
            try? fm.removeItem(at: directory.appending(path: ids.removeLast()))
            sizes.removeLast()
        }
    }

    private static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let data = try? ImageEncoder.encode(image, as: .png, downscaleTo1x: false, scale: 1) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    private static func readPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Decoded here, on the queue, not later on the main thread.
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
