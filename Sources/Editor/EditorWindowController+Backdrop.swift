import AppKit
import Annotations
import ImageIO
import Imaging
import UniformTypeIdentifiers

/// The Backdrop tool: live preview while a slider moves, one undoable change on release.
extension EditorWindowController {
    func backdropEdited(_ b: Backdrop, final: Bool) {
        loadPictureIfNeeded(for: b)
        guard final else { canvas.previewBackdrop(b); return }
        if b != editorDocument.backdrop {
            apply(.backdrop(old: editorDocument.backdrop, new: b))
        } else {
            canvas.previewBackdrop(editorDocument.backdrop)
        }
        actions.backdropChanged(b)
    }

    func removeBackdrop() {
        guard let b = editorDocument.backdrop else { return }
        apply(.backdrop(old: b, new: nil))
        currentTool = .crop
        showWholeImage()
    }

    /// Image File… in the presets grid: a picture of the user's, scaled to fill the backdrop.
    func chooseBackdropImage() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a picture for the backdrop"
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK, let url = panel.url, var b = self.editorDocument.backdrop else { return }
                b.fill = .image(path: url.path)
                self.backdropBar.configure(b)
                self.backdropEdited(b, final: true)
            }
        }
    }

    /// What a picture fill shows: the desktop's, or a file's path.
    static func pictureSource(_ fill: Backdrop.Fill) -> String? {
        switch fill {
        case .wallpaper: "\u{0}desktop"
        case .image(let path): path
        default: nil
        }
    }

    /// Loads the picture a wallpaper or image fill shows (downscaled, the desktop's blurred, off
    /// the main thread) the first time it's used. Falls back to a plain fill if it can't be read
    /// (dynamic and aerial wallpapers aren't plain images; a file may have moved), and says so for a file.
    func loadPictureIfNeeded(for b: Backdrop) {
        guard let source = Self.pictureSource(b.fill), source != pictureShown, source != pictureLoad?.source,
              !picturesUnavailable.contains(source) else { return }
        let url: URL
        var blur = 0.0
        var isFile = false
        switch b.fill {
        case .wallpaper(let amount):
            guard let screen = window?.screen ?? NSScreen.main, let desktop = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
            url = desktop
            blur = amount
        case .image(let path):
            url = URL(fileURLWithPath: path)
            isFile = true
        default:
            return
        }
        // The old picture goes at once: a fill never shows (or exports) another's picture.
        pictureShown = nil
        canvas.wallpaper = nil
        // As large as the backdrop is likely to be exported, within reason.
        let canvasSide = max(editorDocument.canvasSize.width, editorDocument.canvasSize.height)
        let maxSide = Int(min(4096, max(1600, canvasSide + 2 * b.padding * scale)))
        let load = PictureLoad(source: source, isFile: isFile) { [blur] in
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
                .flatMap { blur > 0 ? BackdropRenderer.preparedWallpaper($0, maxSide: maxSide, blur: blur) : $0 }
        }
        pictureLoad = load
        load.whenRead { [weak self] image in self?.pictureRead(image, by: load) }
    }

    /// A load finished (or an export waited it out): the canvas shows the picture, or the plain
    /// fill if it couldn't be read. A load a newer one replaced does nothing. Only an editor on
    /// screen says so with a toast: a hidden one (a command-line document) is silent, and the
    /// command's reply says it (`scriptBackdropPictureUnreadable`).
    func pictureRead(_ image: CGImage?, by load: PictureLoad) {
        guard pictureLoad === load else { return }
        pictureLoad = nil
        guard let image else {
            picturesUnavailable.insert(load.source)   // don't re-read it on every slider tick
            if load.isFile, window?.isVisible == true { Toast.show("Couldn't open that picture", kind: .info) }
            return
        }
        pictureShown = load.source
        canvas.wallpaper = image
    }

    /// The picture an export draws the backdrop with: the one the canvas shows (nil: none, or
    /// unreadable, and the renderer's plain fill, as on the canvas), or the load still under way.
    func exportPicture() -> ExportPicture {
        guard let b = editorDocument.backdrop, let source = Self.pictureSource(b.fill) else { return .ready(canvas.wallpaper) }
        loadPictureIfNeeded(for: b)   // a restored document's picture may not have been asked for yet
        if let load = pictureLoad, load.source == source { return .loading(load) }
        return .ready(source == pictureShown ? canvas.wallpaper : nil)
    }

    /// Before an export made on the main thread (Save, Pin, drag-out, Copy Text): a backdrop
    /// picture still loading (just picked, or a restored document's) is waited for, at most
    /// `PictureLoad.exportWait`. False, with a toast, if it still isn't ready, or if a picked
    /// file turned out unreadable (its toast stays up; the canvas now shows the plain fill).
    func pictureReadyForExport() -> Bool {
        guard case .loading(let load) = exportPicture() else { return true }
        switch load.wait(PictureLoad.exportWait) {
        case .picture(let image):
            pictureRead(image, by: load)
            return true
        case .unreadable:
            pictureRead(nil, by: load)
            return !load.isFile
        case .pending:
            Toast.show("The backdrop picture is still loading — try again in a moment", kind: .info)
            return false
        }
    }

    /// Measures the screenshot's plain margins for Auto-balance (once per crop and image), while
    /// there is a backdrop. Sides where the canvas reaches past the image (annotations there) count none.
    func refreshBackdropBalance() {
        guard editorDocument.backdrop != nil else { return }
        let shown = editorDocument.shownRect, canvasRect = editorDocument.canvasRect
        let key = BalanceKey(shown: shown, canvas: canvasRect, image: ObjectIdentifier(baseImage))
        guard key != balanceKey else { return }
        balanceKey = key
        guard !shown.isNull else { editorDocument.setBackdropBalance(.zero); return }
        let m = ContentMargins.measure(baseImage, in: shown)
        editorDocument.setBackdropBalance(Backdrop.Balance(top: canvasRect.minY < shown.minY ? 0 : m.top,
                                                           left: canvasRect.minX < shown.minX ? 0 : m.left,
                                                           bottom: canvasRect.maxY > shown.maxY ? 0 : m.bottom,
                                                           right: canvasRect.maxX > shown.maxX ? 0 : m.right))
    }
}

/// What a measured Auto-balance was measured from.
struct BalanceKey: Equatable {
    var shown: CGRect
    var canvas: CGRect
    var image: ObjectIdentifier
}

/// What an export draws a picture backdrop with.
enum ExportPicture: Sendable {
    /// The picture (nil: no picture fill, or an unreadable one: the plain fill).
    case ready(CGImage?)
    /// Still being read.
    case loading(PictureLoad)
}

/// A picture fill's picture being read off the main thread. The canvas takes it up when it's
/// read; an export can wait for it.
final class PictureLoad: @unchecked Sendable {
    enum Result { case picture(CGImage), unreadable, pending }

    /// How long an export on the main thread waits for it, and a copy (off the main thread).
    static let exportWait: TimeInterval = 1.5
    static let copyWait: TimeInterval = 10

    /// What it reads (`pictureSource`).
    let source: String
    /// A file of the user's (not the desktop picture): if it can't be read, a toast says so.
    let isFile: Bool
    private let done = DispatchGroup()
    /// Written once, before `done` is left; read only after.
    private var image: CGImage?

    init(source: String, isFile: Bool, read: @escaping @Sendable () -> CGImage?) {
        self.source = source
        self.isFile = isFile
        done.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            image = read()
            done.leave()
        }
    }

    /// The picture, waiting at most `timeout` for it.
    func wait(_ timeout: TimeInterval) -> Result {
        guard done.wait(timeout: .now() + timeout) == .success else { return .pending }
        return image.map { .picture($0) } ?? .unreadable
    }

    /// Runs `body` on the main thread once it's read.
    func whenRead(_ body: @escaping @MainActor (CGImage?) -> Void) {
        done.notify(queue: .main) { [self] in MainActor.assumeIsolated { body(image) } }
    }
}
