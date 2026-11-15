import AppKit
import Imaging
import UniformTypeIdentifiers

/// Drag-out as a file promise: the PNG is encoded off the main thread only when dropped.
final class DragOutSource: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    let image: CGImage
    let fileName: String
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    init(image: CGImage, fileName: String) {
        self.image = image
        self.fileName = fileName
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        fileName + ".png"
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            try ImageEncoder.encode(image, as: .png, downscaleTo1x: false, scale: 1).write(to: url, options: .atomic)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { queue }
}

/// Starts a drag of `image` from `view`, keeping the promise delegate alive until it ends.
@MainActor
public final class DragOutSession: NSObject, NSDraggingSource {
    private static var active: Set<DragOutSession> = []
    private let source: DragOutSource

    private init(source: DragOutSource) {
        self.source = source
    }

    public static func begin(image: CGImage, fileName: String, from view: NSView, event: NSEvent) {
        let session = DragOutSession(source: DragOutSource(image: image, fileName: fileName))
        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: session.source)
        let item = NSDraggingItem(pasteboardWriter: provider)
        let preview = NSImage(cgImage: image, size: .zero)
        let w: CGFloat = 120, h = max(20, w * CGFloat(image.height) / CGFloat(max(image.width, 1)))
        let p = view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: min(h, 160)), contents: preview)
        active.insert(session)
        view.beginDraggingSession(with: [item], event: event, source: session)
    }

    public nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    public nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { _ = Self.active.remove(self) }
    }
}
