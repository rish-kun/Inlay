import AppKit
import Imaging
import UniformTypeIdentifiers

/// The PNG a drag-out drops, encoded once, off the main thread, as soon as the drag begins: into
/// `<name>.png` in a folder of its own under `~/Library/Caches/<bundle id>/Drag`, so a receiver
/// given the file's URL (rather than a promise) copies a file with the user's file name. Folders
/// more than a day old go when the next drag begins (a receiver may still be reading a recent one).
final class DragOutFile: @unchecked Sendable {
    let url: URL
    private let encoded = DispatchSemaphore(value: 0)
    private var written = false   // set before `encoded` is signalled, read after waiting on it

    /// How long a drop waits for the encode (only a stuck one takes this long).
    static let dropWait: TimeInterval = 5
    /// How long a drop waits when the image is redacted first (the image is read on device first).
    static let redactedDropWait: TimeInterval = 30

    static var directory: URL { SharedPNG.directory.deletingLastPathComponent().appending(path: "Drag") }

    /// How long `file()` waits by default.
    let wait: TimeInterval

    init(image: CGImage, fileName: String, in directory: URL = DragOutFile.directory) {
        let folder = directory.appending(path: "\(getpid())-\(UUID().uuidString)")
        url = folder.appending(path: Self.safeName(fileName) + ".png")
        wait = Self.dropWait
        DispatchQueue.global(qos: .userInitiated).async { [self] in encode(image, folder: folder, sweeping: directory) }
    }

    /// The file of the image `content` gives, once it does; nil from it (it couldn't be redacted)
    /// writes no file, so the drop gets nothing rather than the image unredacted.
    init(content: Task<CGImage?, Never>, fileName: String, in directory: URL = DragOutFile.directory) {
        let folder = directory.appending(path: "\(getpid())-\(UUID().uuidString)")
        url = folder.appending(path: Self.safeName(fileName) + ".png")
        wait = Self.redactedDropWait
        Task.detached(priority: .userInitiated) { [self] in
            guard let image = await content.value else { encoded.signal(); return }
            encode(image, folder: folder, sweeping: directory)
        }
    }

    private func encode(_ image: CGImage, folder: URL, sweeping directory: URL) {
        Self.sweep(directory, olderThan: 24 * 3600)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ImageEncoder.write(image, as: .png, downscaleTo1x: false, scale: 1, to: url)
            written = true
        } catch {
            written = false
        }
        encoded.signal()
    }

    /// The file once it's written (waiting at most `timeout` for it); nil if it couldn't be.
    func file(waitingAtMost timeout: TimeInterval? = nil) -> URL? {
        let timeout = timeout ?? wait
        guard encoded.wait(timeout: .now() + timeout) == .success else { return nil }
        encoded.signal()   // for the next caller
        return written ? url : nil
    }

    /// A file name the file system takes: no path separators, not hidden, not empty.
    static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? "Inlay" : cleaned
    }

    /// Removes the drag folders (only those: `<pid>-<UUID>`, real folders, not links) older than `age`.
    static func sweep(_ directory: URL, olderThan age: TimeInterval) {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey, .isDirectoryKey])) ?? []
        for folder in folders where isDragFolderName(folder.lastPathComponent) {
            guard let values = try? folder.resourceValues(forKeys: [.contentModificationDateKey, .isSymbolicLinkKey, .isDirectoryKey]),
                  values.isSymbolicLink != true, values.isDirectory == true,
                  let date = values.contentModificationDate, -date.timeIntervalSinceNow > age else { continue }
            try? fm.removeItem(at: folder)
        }
    }

    /// `<pid>-<UUID>`, as `init` names a drag's folder.
    static func isDragFolderName(_ name: String) -> Bool {
        guard let dash = name.firstIndex(of: "-") else { return false }
        let pid = name[..<dash]
        return !pid.isEmpty && pid.allSatisfy(\.isASCII) && pid.allSatisfy(\.isNumber) && UUID(uuidString: String(name[name.index(after: dash)...])) != nil
    }
}

/// Drag-out as a file promise (Finder, Mail, Notes…) that also offers the PNG's file URL, for
/// receivers that don't take promises (browsers, Electron apps such as Slack). Both come from the
/// one `DragOutFile` encode, begun with the drag.
final class DragOutSource: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    /// Encoded at the drop if the file couldn't be; nil when the file holds a redacted image (a
    /// failed redaction never drops the original).
    let image: CGImage?
    let fileName: String
    let file: DragOutFile
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    init(image: CGImage, fileName: String, directory: URL = DragOutFile.directory) {
        self.image = image
        self.fileName = DragOutFile.safeName(fileName)
        file = DragOutFile(image: image, fileName: fileName, in: directory)
    }

    init(content: Task<CGImage?, Never>, fileName: String, directory: URL = DragOutFile.directory) {
        image = nil
        self.fileName = DragOutFile.safeName(fileName)
        file = DragOutFile(content: content, fileName: fileName, in: directory)
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        fileName + ".png"
    }

    /// Copies the encoded file to where the receiver wants it (encoding there if that failed).
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            if let encoded = file.file() {
                try ImageEncoder.placeAtomically(at: url) { try FileManager.default.copyItem(at: encoded, to: $0) }
            } else if let image {
                try ImageEncoder.write(image, as: .png, downscaleTo1x: false, scale: 1, to: url)
            } else {
                throw CocoaError(.fileWriteUnknown)
            }
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { queue }
}

/// The drag's pasteboard writer: the file promise plus the file's URL. The URL is written with the
/// drag, not promised (`NSFilePromiseProvider` never serves a subclass's promised type: it reads
/// back empty). It names a file still being encoded then, which is written long before a drop:
/// moving the pointer from the toolbar into another app takes far longer than one encode.
final class DragOutProvider: NSFilePromiseProvider {
    private var source: DragOutSource? { delegate as? DragOutSource }

    convenience init(source: DragOutSource) {
        self.init(fileType: UTType.png.identifier, delegate: source)
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [.fileURL]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .fileURL ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard type == .fileURL else { return super.pasteboardPropertyList(forType: type) }
        return source.flatMap { ($0.file.url as NSURL).pasteboardPropertyList(forType: .fileURL) }
    }
}

/// Starts a drag of `image` from `view`, keeping the promise delegate alive until it ends.
@MainActor
public final class DragOutSession: NSObject, NSDraggingSource {
    private static var active: Set<DragOutSession> = []
    private let source: DragOutSource

    private init(source: DragOutSource) {
        self.source = source
    }

    /// The drag image's longest side, in points: a small thumbnail under the pointer.
    static let previewSide: CGFloat = 128

    /// Where the thumbnail sits: `image`'s shape fitted into `previewSide`, centred on `point`.
    static func previewFrame(for size: CGSize, at point: NSPoint) -> NSRect {
        let w = max(size.width, 1), h = max(size.height, 1)
        let k = previewSide / max(w, h)
        let fitted = NSSize(width: max(16, (w * k).rounded()), height: max(16, (h * k).rounded()))
        return NSRect(x: point.x - fitted.width / 2, y: point.y - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    /// `content`: when set, the image dropped is the one it gives (the capture redacted first, by
    /// Settings ▸ Privacy) and `image` is only the preview under the pointer.
    @discardableResult
    public static func begin(image: CGImage, fileName: String, from view: NSView, event: NSEvent,
                             content: Task<CGImage?, Never>? = nil) -> NSDraggingSession {
        let source = content.map { DragOutSource(content: $0, fileName: fileName) } ?? DragOutSource(image: image, fileName: fileName)
        let session = DragOutSession(source: source)
        let item = NSDraggingItem(pasteboardWriter: DragOutProvider(source: session.source))
        let p = view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(previewFrame(for: CGSize(width: image.width, height: image.height), at: p),
                              contents: NSImage(cgImage: image, size: .zero))
        active.insert(session)
        let dragging = view.beginDraggingSession(with: [item], event: event, source: session)
        dragging.animatesToStartingPositionsOnCancelOrFail = true
        return dragging
    }

    public nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    public nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { _ = Self.active.remove(self) }
    }
}
