import AppKit
import Annotations
import ImageIO
import Imaging
import UniformTypeIdentifiers

/// The Backdrop tool: live preview while a slider moves, one undoable change on release.
extension EditorWindowController {
    func backdropEdited(_ b: Backdrop, final: Bool) {
        // While a slider moves, a finish is previewed small; the release prepares it in full.
        loadPictureIfNeeded(for: b, preview: !final)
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

    /// Image File… in the presets grid: a picture of the user's, copied into the background store
    /// and scaled to fill the backdrop.
    func chooseBackdropImage() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a picture for the backdrop"
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK, let url = panel.url else { return }
                self.useBackdropPhoto(at: url)
            }
        }
    }

    /// A picture file (picked, or dropped on the fill well) becomes the background: copied into
    /// the store off the main thread (it may be a large photo), then applied as one undo step.
    func useBackdropPhoto(at url: URL) {
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> BackgroundPhoto? in
                try? BackgroundStore.standard.add(fileAt: url)
            }.value
            guard let self else { return }
            guard let photo = result else {
                if self.window?.isVisible == true { Toast.show("Couldn't open that picture", kind: .info) }
                return
            }
            self.useBackdropFill(.photo(photo))
        }
    }

    /// Unsplash… in the backgrounds grid: the browser as a sheet. The first connection is made
    /// here, when it opens; a photo picked in it becomes the background, credited.
    func openUnsplash() {
        guard let window, unsplashBrowser == nil else { return }
        let browser = UnsplashBrowser(client: Unsplash.makeClient())
        browser.onPick = { [weak self] photo in
            guard let self, let client = Unsplash.makeClient() else { return false }
            do throws(UnsplashError) {
                let stored = try await client.backgroundPhoto(photo)
                self.useBackdropFill(.photo(stored))
                return true
            } catch {
                return false
            }
        }
        browser.onClose = { [weak self] in self?.unsplashBrowser = nil }
        unsplashBrowser = browser
        browser.begin(on: window)
    }

    /// Sets the background (keeping the rest of the backdrop and its finish), one undo step.
    func useBackdropFill(_ fill: Backdrop.Fill) {
        var b = editorDocument.backdrop ?? preferences.lastBackdrop ?? .default
        b.fill = fill
        backdropBar.configure(b)
        backdropEdited(b, final: true)
    }

    /// The canvas a backdrop `b` would have on this document as it is now, in pixels.
    func backdropCanvas(for b: Backdrop) -> CGSize {
        let d = editorDocument
        return BackdropRenderer.layout(contentSize: d.canvasRect.size, backdrop: b, scale: scale, balance: d.backdropBalance,
                                       screen: d.shownRect.offsetBy(dx: -d.canvasRect.minX, dy: -d.canvasRect.minY)).canvas
    }

    /// What the picture for `b` is cached and loaded under (`BackgroundPicture.key`); nil for a
    /// backdrop drawn straight from its colours.
    func pictureKey(for b: Backdrop, preview: Bool = false) -> String? {
        BackgroundPicture.key(for: b, canvas: backdropCanvas(for: b), quality: preview ? .preview : .full)
    }

    /// Prepares the picture `b` is drawn from (a photo or the desktop picture read and scaled, a
    /// scene drawn, a finish applied; off the main thread) the first time it's needed. Falls back
    /// to a plain fill if a picture can't be read (dynamic and aerial wallpapers aren't plain
    /// images; a file may have gone), and says so for a file.
    ///
    /// `preview` (a slider moving) prepares it small, one at a time: a step asked for while one is
    /// under way waits, and only the latest waiting step runs. While the new picture is prepared
    /// the canvas keeps the old one if it's of the same background (a finish being tuned);
    /// a different background's never shows.
    func loadPictureIfNeeded(for b: Backdrop, preview: Bool = false) {
        guard let key = pictureKey(for: b, preview: preview), key != pictureShown, key != pictureLoad?.source,
              !picturesUnavailable.contains(key) else { return }
        if preview, let full = pictureKey(for: b), full == pictureShown || full == pictureLoad?.source { return }
        if preview, pictureLoad != nil {
            pendingPicturePreview = b
            return
        }
        pendingPicturePreview = nil
        if let hit = BackgroundPicture.cached(key) {
            pictureLoad = nil
            showPicture(hit, key: key, fill: b.fill)
            return
        }
        var desktop: URL?
        var isFile = false
        switch b.fill {
        case .wallpaper:
            guard let screen = window?.screen ?? NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
            desktop = url
        case .image, .photo:
            isFile = true
        default:
            break
        }
        if pictureShownFill != b.fill {
            // A different background: its old picture goes at once, never shown (or exported) for this one.
            pictureShown = nil
            pictureShownFill = nil
            canvas.wallpaper = nil
        }
        // As large as the backdrop is likely to be exported, within reason.
        let canvasSize = backdropCanvas(for: b)
        let maxSide = Int(min(4096, max(1600, max(canvasSize.width, canvasSize.height))))
        let fill = b.fill, desktopURL = desktop
        let load = PictureLoad(source: key, isFile: isFile, fill: fill) {
            BackgroundPicture.render(b, canvas: canvasSize, quality: preview ? .preview : .full) {
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                func read(_ url: URL) -> CGImage? {
                    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
                }
                switch fill {
                case .wallpaper(let blur):
                    return desktopURL.flatMap(read).flatMap { blur > 0 ? BackdropRenderer.preparedWallpaper($0, maxSide: maxSide, blur: blur) : $0 }
                case .image(let path):
                    return read(URL(fileURLWithPath: path))
                case .photo(let photo):
                    return BackgroundStore.standard.load(photo, maxSide: maxSide)
                default:
                    return nil
                }
            }
        }
        pictureLoad = load
        load.whenRead { [weak self] image in self?.pictureRead(image, by: load) }
    }

    private func showPicture(_ image: CGImage, key: String, fill: Backdrop.Fill) {
        pictureShown = key
        pictureShownFill = fill
        canvas.wallpaper = image
    }

    /// A load finished (or an export waited it out): the canvas shows the picture, or the plain
    /// fill if it couldn't be read. A load a newer one replaced does nothing. Only an editor on
    /// screen says so with a toast: a hidden one (a command-line document) is silent, and the
    /// command's reply says it (`scriptBackdropPictureUnreadable`).
    func pictureRead(_ image: CGImage?, by load: PictureLoad) {
        guard pictureLoad === load else { return }
        pictureLoad = nil
        defer {
            // The slider moved on while this was prepared: its latest step next.
            if let next = pendingPicturePreview {
                pendingPicturePreview = nil
                loadPictureIfNeeded(for: next, preview: true)
            }
        }
        guard let image else {
            picturesUnavailable.insert(load.source)   // don't re-read it on every slider tick
            if pictureShownFill != load.fill { canvas.wallpaper = nil }
            if load.isFile, window?.isVisible == true { Toast.show("Couldn't open that picture", kind: .info) }
            return
        }
        pictureShown = load.source
        pictureShownFill = load.fill
        canvas.wallpaper = image
    }

    /// The picture an export draws the backdrop with: the one the canvas shows (nil: none, or
    /// unreadable, and the renderer's plain fill, as on the canvas), or the load still under way.
    func exportPicture() -> ExportPicture {
        guard let b = editorDocument.backdrop, let key = pictureKey(for: b) else { return .ready(nil) }
        loadPictureIfNeeded(for: b)   // a restored document's picture may not have been asked for yet
        if let load = pictureLoad, load.source == key { return .loading(load) }
        return .ready(key == pictureShown ? canvas.wallpaper : nil)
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

    /// What it prepares (`BackgroundPicture.key`).
    let source: String
    /// A file of the user's or a stored photo (not the desktop picture): if it can't be read, a toast says so.
    let isFile: Bool
    /// The background it's for.
    let fill: Backdrop.Fill?
    private let done = DispatchGroup()
    /// Written once, before `done` is left; read only after.
    private var image: CGImage?

    init(source: String, isFile: Bool, fill: Backdrop.Fill? = nil, read: @escaping @Sendable () -> CGImage?) {
        self.source = source
        self.isFile = isFile
        self.fill = fill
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
