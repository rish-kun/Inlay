import CoreGraphics
import Foundation
import Imaging

/// What drawing needs beyond the annotation itself: the base image (for effects that read
/// it) and the document's image assets (pasted images, added captures).
public struct RenderContext: @unchecked Sendable {
    public var base: CGImage
    public var assets: ImageAssets
    public init(base: CGImage, assets: ImageAssets) {
        self.base = base
        self.assets = assets
    }
}

/// Images referenced by annotations, by id. Kept for the editor's lifetime so undo can
/// bring a deleted image back; `purge(keeping:)` drops the unreferenced ones.
public final class ImageAssets: @unchecked Sendable {
    private var images: [UUID: CGImage] = [:]
    /// Assets added under a key (a copy's id), so repeated pastes of one copy share one image.
    private var keyed: [UUID: UUID] = [:]
    private let lock = NSLock()

    public init() {}

    public func add(_ image: CGImage) -> UUID {
        let id = UUID()
        lock.withLock { images[id] = image }
        return id
    }

    /// The asset added under `key` before, if it's still here and hasn't turned since; else
    /// `make()`'s image, added under it. Nil if `make` gives nothing.
    public func add(key: UUID, _ make: () -> CGImage?) -> UUID? {
        if let id = lock.withLock({ keyed[key].flatMap { images[$0] != nil ? $0 : nil } }) { return id }
        guard let image = make() else { return nil }
        let id = add(image)
        lock.withLock { keyed[key] = id }
        return id
    }

    /// A copy holding only the images `ids` names, for an export made elsewhere while this one changes.
    public func snapshot(_ ids: some Sequence<UUID>) -> ImageAssets {
        let copy = ImageAssets()
        lock.withLock { for id in ids { copy.images[id] = images[id] } }
        return copy
    }

    public subscript(id: UUID) -> CGImage? { lock.withLock { images[id] } }

    /// Puts back an image under the id its annotations know it by (Restore Previous Capture).
    public func insert(_ image: CGImage, id: UUID) {
        lock.withLock { images[id] = image }
    }

    public var count: Int { lock.withLock { images.count } }

    /// Turns every image a quarter turn with the document (`EditOp.rotate`), keeping their ids.
    public func rotateAll(clockwise: Bool) {
        lock.withLock {
            for (id, image) in images { images[id] = ImageCopy.rotated(image, clockwise: clockwise) ?? image }
            // A paste is of the copy's pixels as they were: turned ones are no longer the same.
            keyed = [:]
        }
    }

    public func purge(keeping ids: Set<UUID>) {
        lock.withLock {
            images = images.filter { ids.contains($0.key) }
            keyed = keyed.filter { ids.contains($0.value) }
        }
    }
}
