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
    private static func pictureSource(_ fill: Backdrop.Fill) -> String? {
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
        guard let source = Self.pictureSource(b.fill), source != pictureShown, source != pictureLoading,
              !picturesUnavailable.contains(source) else { return }
        let url: URL
        var blur = 0.0
        switch b.fill {
        case .wallpaper(let amount):
            guard let screen = window?.screen ?? NSScreen.main, let desktop = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
            url = desktop
            blur = amount
        case .image(let path):
            url = URL(fileURLWithPath: path)
        default:
            return
        }
        // The old picture goes at once: a fill never shows (or exports) another's picture.
        pictureLoading = source
        pictureShown = nil
        canvas.wallpaper = nil
        // As large as the backdrop is likely to be exported, within reason.
        let canvasSide = max(editorDocument.canvasSize.width, editorDocument.canvasSize.height)
        let maxSide = Int(min(4096, max(1600, canvasSide + 2 * b.padding * scale)))
        Task.detached(priority: .userInitiated) { [weak self] in
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            let image = CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
                .flatMap { blur > 0 ? BackdropRenderer.preparedWallpaper($0, maxSide: maxSide, blur: blur) : $0 }
            await MainActor.run {
                guard let self, self.pictureLoading == source else { return }
                self.pictureLoading = nil
                guard let image else {
                    self.picturesUnavailable.insert(source)   // don't re-read it on every slider tick
                    if case .image = b.fill { Toast.show("Couldn't open that picture", kind: .info) }
                    return
                }
                self.pictureShown = source
                self.canvas.wallpaper = image
            }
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
