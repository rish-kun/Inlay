import Annotations
import CoreGraphics
import Editor
import Foundation
import ImageIO
import Layouts

// New Layout… (the menu-bar menu) and Combine… (a fanned-out card stack): the layout window, fed
// from Capture History; what it makes opens in an editor like a capture, and is kept like one.

extension CaptureCoordinator {
    /// Opens the layout window with `images` (or adds them to the one open).
    func showLayout(_ images: [LayoutImage]) {
        let fill = settings.lastBackdrop?.fill ?? Backdrop.default.fill
        let sources = LayoutSources(recents: { [weak self] in await self?.recentCapturesForLayout() ?? [] }, defaultFill: fill)
        LayoutWindowController.show(images: images, sources: sources) { [weak self] image, scale in
            self?.openLayout(image, scale: scale)
        }
    }

    /// The finished layout in an editor, kept in Capture History when that's on.
    func openLayout(_ image: CGImage, scale: CGFloat) {
        let id = settings.keepCaptureHistory ? history?.add(image, scale: scale) : nil
        openEditor(image, scale: scale, historyID: id)
    }

    /// The kept captures, newest first, as taken (read off the main thread).
    func recentCapturesForLayout(limit: Int = 9) async -> [LayoutImage] {
        guard settings.keepCaptureHistory, let history else { return [] }
        let ids = await CLIHistoryStore.ids(history)
        let dir = history.directory
        return await Task.detached(priority: .userInitiated) { () -> [LayoutImage] in
            ids.prefix(limit).compactMap { id in
                let entry = dir.appending(path: id)
                guard let src = CGImageSourceCreateWithURL(entry.appending(path: "capture.png") as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
                let meta = (try? Data(contentsOf: entry.appending(path: "meta.json")))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let scale = (meta?["scale"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
                return LayoutImage(image: image, scale: max(scale, 1))
            }
        }.value
    }
}
