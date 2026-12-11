import CoreGraphics
import Foundation

/// The guides, in memory and on disk, and the one being recorded (`active`): while a guide is on,
/// each capture becomes its next step. Changes post `didChange`; the Guide window and the menu-bar
/// menu follow it.
///
/// A step's picture is encoded and written off the main thread; until it's on disk the picture
/// stays in `pending`, so the window and exports never wait for, or miss, a step just added.
@MainActor
public final class GuideCenter {
    public static let didChange = Notification.Name("InlayGuidesDidChange")

    public let store: GuideStore
    /// The guide captures are added to, if one is on.
    public private(set) var activeID: String?
    private var guides: [String: Guide] = [:]
    private var loadedAll = false
    private var pending: [UUID: CGImage] = [:]
    private var writes: [UUID: Task<Void, Never>] = [:]
    private var thumbnails: [UUID: CGImage] = [:]
    /// Deleted, though their folders may still be going (they wait for pictures being written).
    private var deleted: Set<String> = []

    public init(store: GuideStore) { self.store = store }

    /// The app's own: Application Support.
    public static let shared = GuideCenter(store: GuideStore(directory: GuideStore.standardDirectory))

    // MARK: Reading

    public var active: Guide? { activeID.flatMap { guides[$0] } }

    /// Every guide, most recently changed first.
    public var all: [Guide] {
        if !loadedAll {
            for g in store.all() where guides[g.id] == nil && !deleted.contains(g.id) { guides[g.id] = g }
            loadedAll = true
        }
        return guides.values.sorted { $0.updated != $1.updated ? $0.updated > $1.updated : $0.id < $1.id }
    }

    public func guide(_ id: String) -> Guide? {
        if let g = guides[id] { return g }
        guard !deleted.contains(id), let g = store.load(id) else { return nil }
        guides[id] = g
        return g
    }

    /// The guide `id` names, else the one on, else the most recent.
    public func resolve(_ id: String?) -> Guide? {
        if let id { return guide(id) }
        return active ?? all.first
    }

    /// A step's picture: just added (not yet on disk) or read from disk.
    public func image(_ guideID: String, step: UUID) -> CGImage? {
        pending[step] ?? store.image(guideID, step: step)
    }

    /// A small picture for lists (about 2× `width` points wide), made once per step and picture.
    public func thumbnail(_ guideID: String, step: UUID, width: CGFloat = 160) -> CGImage? {
        if let t = thumbnails[step] { return t }
        guard let image = image(guideID, step: step), let t = Self.downscale(image, toWidth: width * 2) else { return nil }
        thumbnails[step] = t
        return t
    }

    /// The thumbnail, read and drawn down off the main thread when it isn't made yet (a long
    /// guide opens without a pause); nil if the picture is gone.
    public func thumbnail(_ guideID: String, step: UUID, width: CGFloat = 160) async -> CGImage? {
        if let t = thumbnails[step] { return t }
        let fresh = pending[step], store = store
        let t = await Task.detached(priority: .userInitiated) {
            (fresh ?? store.image(guideID, step: step)).flatMap { Self.downscale($0, toWidth: width * 2) }
        }.value
        if let t, thumbnails[step] == nil { thumbnails[step] = t }
        return thumbnails[step] ?? t
    }

    /// Waits until every step's picture is on disk (before a Markdown export copies the files).
    public func flush() async {
        for task in writes.values { await task.value }
    }

    // MARK: Recording

    /// Starts recording a new guide; captures from now on become its steps.
    @discardableResult
    public func start(title: String? = nil) -> Guide {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let g = Guide(title: trimmed.isEmpty ? Guide.defaultTitle() : trimmed)
        guides[g.id] = g
        activeID = g.id
        persist(g)
        return g
    }

    /// Stops recording; returns the guide that was on. The guide is kept.
    @discardableResult
    public func end() -> Guide? {
        defer { activeID = nil; changed() }
        return active
    }

    /// Keeps recording into an existing guide.
    public func resume(_ id: String) {
        guard guide(id) != nil else { return }
        activeID = id
        changed()
    }

    /// Adds `image` as the next step of guide `id` (default: the one on).
    @discardableResult
    public func add(_ image: CGImage, scale: CGFloat, caption: String = "", to id: String? = nil) -> GuideStep? {
        guard let gid = id ?? activeID, var g = guide(gid) else { return nil }
        let step = GuideStep(caption: caption, scale: Double(max(scale, 1)), width: image.width, height: image.height)
        g.steps.append(step)
        g.updated = Date()
        guides[gid] = g
        writeImage(image, guide: gid, step: step.id)
        persist(g)
        return step
    }

    // MARK: Editing

    public func rename(_ id: String, to title: String) {
        update(id) { $0.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? $0.title : title }
    }

    public func setCaption(_ id: String, step: UUID, _ caption: String) {
        update(id) { g in
            if let i = g.steps.firstIndex(where: { $0.id == step }) { g.steps[i].caption = caption }
        }
    }

    /// Moves the step to position `to` (0-based, in the order after it's taken out).
    public func move(_ id: String, step: UUID, to: Int) {
        update(id) { g in
            guard let i = g.steps.firstIndex(where: { $0.id == step }) else { return }
            let s = g.steps.remove(at: i)
            g.steps.insert(s, at: min(max(to, 0), g.steps.count))
        }
    }

    public func removeStep(_ id: String, step: UUID) {
        update(id) { $0.steps.removeAll { $0.id == step } }
        pending[step] = nil
        thumbnails[step] = nil
        let store = store, done = writes[step]
        Task.detached(priority: .utility) {
            await done?.value
            store.removeStep(id, step: step)
        }
    }

    /// Deletes the guide and its pictures.
    public func delete(_ id: String) {
        if activeID == id { activeID = nil }
        for s in guides[id]?.steps ?? [] { thumbnails[s.id] = nil; pending[s.id] = nil }
        guides[id] = nil
        deleted.insert(id)
        let store = store, waits = Array(writes.values)
        Task.detached(priority: .utility) {
            for w in waits { await w.value }
            store.delete(id)
        }
        changed()
    }

    /// The step's picture after editing: `image` (annotations drawn in), the capture it came from
    /// (kept once, the first time), and the editor's document as JSON so it reopens editable.
    public func replace(_ id: String, step: UUID, image: CGImage, original: CGImage?, document: Data?) {
        update(id) { g in
            guard let i = g.steps.firstIndex(where: { $0.id == step }) else { return }
            g.steps[i].width = image.width
            g.steps[i].height = image.height
            g.steps[i].edited = document != nil
        }
        thumbnails[step] = nil
        let store = store
        let keepOriginal = original.flatMap { FileManager.default.fileExists(atPath: store.originalURL(id, step: step).path) ? nil : $0 }
        writeImage(image, guide: id, step: step) {
            if let keepOriginal { try? store.writeImage(keepOriginal, guide: id, step: step, original: true) }
            if let document { try? document.write(to: store.documentURL(id, step: step), options: .atomic) }
        }
    }

    // MARK: Private

    private func update(_ id: String, _ edit: (inout Guide) -> Void) {
        guard var g = guide(id) else { return }
        edit(&g)
        g.updated = Date()
        guides[id] = g
        persist(g)
    }

    private func persist(_ g: Guide) {
        try? store.save(g)
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Encodes off the main thread, one write per step at a time (a newer picture waits for the
    /// older one, so the last one wins).
    private func writeImage(_ image: CGImage, guide: String, step: UUID, then extra: (@Sendable () -> Void)? = nil) {
        pending[step] = image
        let store = store, before = writes[step]
        let task = Task.detached(priority: .utility) {
            await before?.value
            try? store.writeImage(image, guide: guide, step: step)
            extra?()
        }
        writes[step] = task
        Task { [weak self] in
            await task.value
            guard let self, writes[step] == task else { return }
            writes[step] = nil
            // Keep the picture in memory only until it can be read back.
            if pending[step] === image { pending[step] = nil }
        }
    }

    nonisolated static func downscale(_ image: CGImage, toWidth w: CGFloat) -> CGImage? {
        let k = min(1, w / CGFloat(max(image.width, 1)))
        let pw = max(Int(CGFloat(image.width) * k), 1), ph = max(Int(CGFloat(image.height) * k), 1)
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: PublishColor.space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        return ctx.makeImage()
    }

    #if DEBUG || SNAPLINE_SELFTEST
    /// Tests: the pictures still being written.
    public var pendingCountForTests: Int { pending.count }
    #endif
}
