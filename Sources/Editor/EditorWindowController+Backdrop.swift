import AppKit
import Annotations
import ImageIO

/// The Backdrop tool: live preview while a slider moves, one undoable change on release.
extension EditorWindowController {
    func backdropEdited(_ b: Backdrop, final: Bool) {
        loadWallpaperIfNeeded(for: b)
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
        // One resize, once the image has its new size and zoom.
        deferBarFit = true
        apply(.backdrop(old: b, new: nil))
        currentTool = .crop
        deferBarFit = false
        showWholeImage()
    }

    /// Loads the desktop picture (downscaled and blurred, off the main thread) the first
    /// time a wallpaper backdrop is used. Falls back to a plain fill if it can't be read
    /// (dynamic and aerial wallpapers aren't plain images).
    func loadWallpaperIfNeeded(for b: Backdrop) {
        guard case .wallpaper(let blur) = b.fill, canvas.wallpaper == nil, !wallpaperLoading, !wallpaperUnavailable else { return }
        guard let screen = window?.screen ?? NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        wallpaperLoading = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            let image = CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
                .flatMap { BackdropRenderer.preparedWallpaper($0, blur: blur) }
            await MainActor.run {
                guard let self else { return }
                self.wallpaperLoading = false
                self.wallpaperUnavailable = image == nil   // don't re-read it on every slider tick
                self.canvas.wallpaper = image
            }
        }
    }
}
