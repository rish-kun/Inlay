import Annotations
import CoreGraphics
import Foundation
import ImageIO
import Imaging
import os

/// Restore Previous Capture: the last few captures, each with the document it was last edited
/// into and the editor window's frame, on disk in the app's Caches folder (never held in memory).
///
/// Limits: at most `limit` entries, `byteCap` bytes in all and `maxAge` old; an entry over
/// `entryCap` bytes isn't kept, and nothing is written while the volume has less than
/// `minFreeSpace` free. Every write builds the whole entry in a hidden folder beside the others,
/// checks it (the PNGs and JSON decode, the sizes agree), makes room, and only then renames it into
/// place, so a failure at any step leaves the previous entry as it was. Every file operation runs
/// on one serial background queue, in the order asked, so a capture is written before it can be
/// edited or read. Unreadable entries are skipped and removed when read.
///
/// `removeAll` (Clear, or turning the setting off) skips the writes still queued, and leaves a
/// marker beside the folder at once: if the app quits before the queue gets to the deletion, the
/// next launch finishes it before anything else.
final class CaptureHistory: Sendable {
    let directory: URL
    let limit: Int
    let byteCap: Int
    let entryCap: Int
    let minFreeSpace: Int64
    let maxAge: TimeInterval
    /// Free bytes on the volume holding a folder; tests stand in for it.
    let freeSpace: @Sendable (URL) -> Int64?
    /// The time entries are named and aged by; tests stand in for it.
    let now: @Sendable () -> Date
    // Each write's autoreleased objects go when it finishes, not when the worker thread idles.
    private let queue = DispatchQueue(label: "dev.snapline.history", qos: .utility, autoreleaseFrequency: .workItem)
    /// Bumped by `removeAll`: a write asked for before it is obsolete, and skipped.
    private let generation = OSAllocatedUnfairLock(initialState: 0)
    private static let log = Logger(subsystem: "dev.snapline.Snapline", category: "history")

    init(directory: URL, limit: Int = 5, byteCap: Int = 50_000_000, entryCap: Int = 25_000_000,
         minFreeSpace: Int64 = 1_000_000_000, maxAge: TimeInterval = 7 * 86_400,
         freeSpace: @escaping @Sendable (URL) -> Int64? = CaptureHistory.availableBytes, now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = directory
        self.limit = limit
        self.byteCap = byteCap
        self.entryCap = entryCap
        self.minFreeSpace = minFreeSpace
        self.maxAge = maxAge
        self.freeSpace = freeSpace
        self.now = now
        queue.async { [self] in finishClearing() }
    }

    /// Left beside the folder by `removeAll` until its deletion is done.
    var clearMarker: URL { directory.deletingLastPathComponent().appending(path: ".\(directory.lastPathComponent)-clearing") }

    /// `~/Library/Caches/<bundle id>/LastCapture`: the one capture kept while history is off.
    static var lastCaptureDirectory: URL { standardDirectory.deletingLastPathComponent().appending(path: "LastCapture") }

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
        /// The frame the entry's editor window last had, if one was open.
        var frame: CGRect?
        /// The app it was captured from (per-app styles); nil for entries kept before that was recorded.
        var source: SourceApp? = nil
    }

    enum Target: Sendable {
        case newest
        /// The entry before (`older`) or after `id`; with no id, the newest when going back.
        case neighbour(of: String?, older: Bool)
    }

    /// The capture's pixel size (absent from entries written before it was kept) and the window frame.
    private struct Meta: Codable { var scale: CGFloat; var width: Int?; var height: Int?; var frame: CGRect?; var source: SourceApp? = nil }
    private static let captureFile = "capture.png", metaFile = "meta.json", documentFile = "document.json"

    // MARK: - Writing

    /// Keeps `image` as the newest capture and returns its id at once; the file is written later,
    /// off the main thread. `png`: the capture's PNG, shared with Copy and Save, so it's encoded once.
    func add(_ image: CGImage, scale: CGFloat, png: SharedPNG? = nil, source: SourceApp? = nil) -> String {
        // Nanoseconds first, so names sort by age.
        let ns = UInt64(max(0, now().timeIntervalSince1970) * 1e9)
        let id = String(format: "%019llu-", ns) + UUID().uuidString.prefix(8)
        let asked = generation.withLock { $0 }
        queue.async { [self] in
            guard isCurrent(asked) else { return }
            pruneNow()
            commit(id, asked) { staging in
                let capture = staging.appending(path: Self.captureFile)
                if let file = png?.file() { try Self.link(file, to: capture) } else { try Self.writePNG(image, to: capture) }
                try Self.writeJSON(Meta(scale: scale, width: image.width, height: image.height, source: source), to: staging.appending(path: Self.metaFile))
            }
        }
        return id
    }

    /// Keeps what an editor of capture `id` left: its document, the images its annotations show,
    /// `base` when Rotate or Rasterize replaced the capture's pixels, and the window's frame.
    /// Nothing if `id` is gone.
    func save(id: String, document: EditorDocument.Snapshot, images: [UUID: CGImage], base: CGImage?, frame: CGRect? = nil,
              source: SourceApp? = nil) {
        let asked = generation.withLock { $0 }
        queue.async { [self] in
            let dir = directory.appending(path: id)
            guard isCurrent(asked), !expired(id), let old = Self.readMeta(dir) else { return }
            commit(id, asked) { staging in
                let capture = staging.appending(path: Self.captureFile)
                if let base { try Self.writePNG(base, to: capture) } else { try Self.link(dir.appending(path: Self.captureFile), to: capture) }
                let meta = Meta(scale: old.scale, width: base?.width ?? old.width, height: base?.height ?? old.height, frame: frame ?? old.frame,
                                source: source ?? old.source)
                try Self.writeJSON(meta, to: staging.appending(path: Self.metaFile))
                try Self.writeJSON(document, to: staging.appending(path: Self.documentFile))
                // Pasted images by id; a turned base turned them too, so they're written afresh.
                for (asset, image) in images {
                    let name = "\(asset.uuidString).png", previous = dir.appending(path: name)
                    if base == nil, FileManager.default.fileExists(atPath: previous.path) {
                        try Self.link(previous, to: staging.appending(path: name))
                    } else {
                        try Self.writePNG(image, to: staging.appending(path: name))
                    }
                }
            }
        }
    }

    /// Forgets capture `id` (one dismissed from its card with Esc).
    func remove(_ id: String) {
        queue.async { [self] in try? FileManager.default.removeItem(at: directory.appending(path: id)) }
    }

    /// Forgets every capture: writes still queued are skipped, the marker goes down now (an empty
    /// file, cheap enough for the main thread), and the folder goes once the queue gets there.
    func removeAll() {
        generation.withLock { $0 += 1 }
        let fm = FileManager.default
        try? fm.createDirectory(at: clearMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: clearMarker.path, contents: nil)
        queue.async { [self] in finishClearing() }
    }

    /// Deletes the folder if `removeAll` left its marker (at launch, one a quit cut short), then the marker.
    private func finishClearing() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: clearMarker.path) else { return }
        try? fm.removeItem(at: directory)
        try? fm.removeItem(at: clearMarker)
    }

    /// No `removeAll` since generation `asked`.
    private func isCurrent(_ asked: Int) -> Bool { generation.withLock { $0 } == asked }

    /// Waits up to `timeout` for the writes and removals asked for so far (at quit); false if
    /// they're still running. Waiting on a work item lifts the queue to the waiter's priority, so
    /// the utility-priority writes ahead of it aren't left to efficiency cores while the app quits.
    @discardableResult
    func drain(timeout: TimeInterval) -> Bool {
        let done = DispatchWorkItem(qos: .userInitiated, flags: .enforceQoS) {}
        queue.async(execute: done)
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// Holds back the queue's work until the returned function runs (tests: a load that comes back late).
    func hold() -> @Sendable () -> Void {
        queue.suspend()
        return { [queue] in queue.resume() }
    }

    /// Builds the entry `id` in a hidden folder beside the others with `write`, checks it, makes
    /// room for it and then puts it in place of whatever `id` held. On any failure, or when a
    /// `removeAll` since generation `asked` makes it obsolete, the folder goes and the previous
    /// entry stays.
    private func commit(_ id: String, _ asked: Int, write: (URL) throws -> Void) {
        let fm = FileManager.default
        let staging = directory.appending(path: ".staging-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        do {
            if let free = freeSpace(directory), free < minFreeSpace {
                throw Failure("\(free / 1_000_000) MB free, under the \(minFreeSpace / 1_000_000) MB floor")
            }
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try write(staging)
            let size = Self.size(of: staging)
            guard size <= entryCap else { throw Failure("\(size / 1_000_000) MB is over the \(entryCap / 1_000_000) MB ceiling") }
            try Self.validate(staging)
            guard isCurrent(asked) else { throw Failure("history cleared meanwhile") }
            makeRoom(for: size, keeping: id)
            try Self.replace(directory.appending(path: id), with: staging)
        } catch {
            Self.log.notice("capture \(id, privacy: .public) not kept: \(String(describing: error), privacy: .public)")
        }
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ d: String) { description = d }
    }

    /// Puts the folder `staging` at `target`: swapped in one step where the volume can, else moved
    /// aside, replaced, and moved back if the replace fails.
    private static func replace(_ target: URL, with staging: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else { try fm.moveItem(at: staging, to: target); return }
        // The old folder lands at `staging`, which the caller removes.
        if renamex_np(staging.path, target.path, UInt32(RENAME_SWAP)) == 0 { return }
        let aside = target.deletingLastPathComponent().appending(path: ".old-\(UUID().uuidString)")
        try fm.moveItem(at: target, to: aside)
        do { try fm.moveItem(at: staging, to: target) } catch { try? fm.moveItem(at: aside, to: target); throw error }
        try? fm.removeItem(at: aside)
    }

    /// Checks a built entry: its meta, capture and document decode, and their sizes agree; each
    /// pasted image decodes.
    private static func validate(_ dir: URL) throws {
        guard let meta = readMeta(dir) else { throw Failure("meta.json doesn't decode") }
        guard let size = pngSize(dir.appending(path: captureFile)) else { throw Failure("capture.png doesn't decode") }
        guard meta.width == nil || (meta.width == size.width && meta.height == size.height) else { throw Failure("capture.png isn't the size meta.json says") }
        let docURL = dir.appending(path: documentFile)
        if FileManager.default.fileExists(atPath: docURL.path) {
            guard let doc = readDocument(dir) else { throw Failure("document.json doesn't decode") }
            guard doc.imageSize == CGSize(width: size.width, height: size.height), doc.scale == meta.scale else {
                throw Failure("document.json is for another image")
            }
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".png") && name != captureFile {
            guard pngSize(dir.appending(path: name)) != nil else { throw Failure("\(name) doesn't decode") }
        }
    }

    // MARK: - Room

    /// Before an entry of `bytes` goes in as `id`: drops expired entries, keeps at most `limit`
    /// with it, and drops the oldest others until all fit `byteCap`.
    private func makeRoom(for bytes: Int, keeping id: String) {
        let fm = FileManager.default
        var others: [String] = []
        for other in ids() where other != id {
            if expired(other) || others.count == limit - 1 { try? fm.removeItem(at: directory.appending(path: other)) } else { others.append(other) }
        }
        var sizes = others.map { Self.size(of: directory.appending(path: $0)) }
        while !others.isEmpty, sizes.reduce(bytes, +) > byteCap {
            try? fm.removeItem(at: directory.appending(path: others.removeLast()))
            sizes.removeLast()
        }
    }

    /// Drops expired entries, leftovers of interrupted writes, and entries past `limit`. Runs at
    /// launch and before every add.
    func prune() {
        queue.async { [self] in pruneNow() }
    }

    private func pruneNow() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix(".staging-") || name.hasPrefix(".old-") {
            try? fm.removeItem(at: directory.appending(path: name))
        }
        let ids = ids()
        for (i, id) in ids.enumerated() where i >= limit || expired(id) { try? fm.removeItem(at: directory.appending(path: id)) }
    }

    private func expired(_ id: String) -> Bool {
        guard let ns = UInt64(id.prefix(19)) else { return true }
        return now().timeIntervalSince1970 - Double(ns) / 1e9 > maxAge
    }

    // MARK: - Reading

    /// Reads the entry `target` names, skipping (and removing) any that can't be read, then hands
    /// it (or nil if there's none) to `done` on the main actor.
    /// The user is waiting: the read (and the writes queued ahead of it) run at user-initiated priority.
    func load(_ target: Target, done: @escaping @MainActor @Sendable (Entry?) -> Void) {
        queue.async(qos: .userInitiated, flags: .enforceQoS) { [self] in
            let ids = ids()
            let candidates: [String] = switch target {
            case .newest, .neighbour(nil, true): ids
            case .neighbour(nil, false): []
            // Newest first: older entries sort after `current`; the nearest newer one is the last before it.
            case .neighbour(let current?, true): ids.filter { $0 < current }
            case .neighbour(let current?, false): ids.filter { $0 > current }.reversed()
            }
            var entry: Entry?
            for id in candidates {
                if let e = read(id) { entry = e; break }
                Self.log.notice("capture \(id, privacy: .public) is unreadable or expired; removed")
                try? FileManager.default.removeItem(at: directory.appending(path: id))
            }
            DispatchQueue.main.async { [entry] in MainActor.assumeIsolated { done(entry) } }
        }
    }

    /// Entry ids, newest first (hidden folders are writes in progress).
    private func ids() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted(by: >)
    }

    /// The entry, or nil when its capture can't be read or it has expired. A document that no
    /// longer decodes (say, from an older version) leaves the bare capture.
    private func read(_ id: String) -> Entry? {
        let dir = directory.appending(path: id)
        guard !expired(id), let meta = Self.readMeta(dir), let image = Self.readPNG(dir.appending(path: Self.captureFile)) else { return nil }
        var document = Self.readDocument(dir)
        if document != nil, document?.imageSize != CGSize(width: image.width, height: image.height) { document = nil }
        var images: [UUID: CGImage] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name != Self.captureFile && name.hasSuffix(".png") {
            if let uuid = UUID(uuidString: String(name.dropLast(4))), let img = Self.readPNG(dir.appending(path: name)) { images[uuid] = img }
        }
        return Entry(id: id, image: image, scale: meta.scale, document: document, images: images, frame: meta.frame, source: meta.source)
    }

    /// The background photos the kept entries' documents use, for `BackgroundStore.references`.
    /// Reads only each document's backdrop, straight from disk (entries are renamed into place
    /// whole, so a read never meets half a write); safe from any thread.
    func photoIDs() -> Set<String> {
        struct OnlyBackdrop: Decodable { var backdrop: Backdrop? }
        var found = Set<String>()
        for id in ids() {
            let file = directory.appending(path: id).appending(path: Self.documentFile)
            if let data = try? Data(contentsOf: file), let doc = try? JSONDecoder().decode(OnlyBackdrop.self, from: data),
               let photo = doc.backdrop?.photoID { found.insert(photo) }
        }
        return found
    }

    // MARK: - Files

    private static func readMeta(_ dir: URL) -> Meta? {
        (try? Data(contentsOf: dir.appending(path: metaFile))).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
    }

    private static func readDocument(_ dir: URL) -> EditorDocument.Snapshot? {
        (try? Data(contentsOf: dir.appending(path: documentFile))).flatMap { try? JSONDecoder().decode(EditorDocument.Snapshot.self, from: $0) }
    }

    private static func writeJSON(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url)
    }

    /// Encodes straight into the file: the PNG is never held in memory.
    private static func writePNG(_ image: CGImage, to url: URL) throws {
        try ImageEncoder.write(image, as: .png, downscaleTo1x: false, scale: 1, to: url)
    }

    /// A second name for an unchanged file (no copy); a copy where links aren't supported.
    private static func link(_ source: URL, to url: URL) throws {
        do { try FileManager.default.linkItem(at: source, to: url) } catch { try FileManager.default.copyItem(at: source, to: url) }
    }

    /// The pixel size of the PNG at `url` once it has been decoded in full (into a small
    /// thumbnail, so the check costs little memory), or nil if it doesn't decode.
    private static func pngSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetStatus(src) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                           kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary) != nil
        else { return nil }
        return (w, h)
    }

    private static func readPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Decoded here, on the queue, not later on the main thread.
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Bytes in the files of folder `dir`.
    private static func size(of dir: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Free bytes on the volume holding `url` (or its nearest existing parent).
    static func availableBytes(_ url: URL) -> Int64? {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 { u.deleteLastPathComponent() }
        return (try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
    }
}
