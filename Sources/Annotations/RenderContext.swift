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
    private let lock = NSLock()

    public init() {}

    public func add(_ image: CGImage) -> UUID {
        let id = UUID()
        lock.withLock { images[id] = image }
        return id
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
        }
    }

    public func purge(keeping ids: Set<UUID>) {
        lock.withLock { images = images.filter { ids.contains($0.key) } }
    }
}
