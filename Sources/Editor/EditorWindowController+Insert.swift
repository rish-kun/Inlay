import AppKit
import Annotations
import UniformTypeIdentifiers

/// Paste Image and Add Capture: images placed on the canvas as movable annotations.
extension EditorWindowController {
    /// Where an inserted image goes (image pixels): its pixel size converted from the source's
    /// scale to the document's, so it keeps its on-screen size, then shrunk to fit `limit`
    /// and centred on `center`.
    static func insertedRect(imageSize: CGSize, sourceScale: CGFloat, docScale: CGFloat, center: CGPoint, limit: CGSize) -> CGRect {
        let k = docScale / max(sourceScale, 0.0001)
        var size = CGSize(width: imageSize.width * k, height: imageSize.height * k)
        let fit = min(1, limit.width / max(size.width, 1), limit.height / max(size.height, 1))
        size = CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
        return CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// Adds `image` as an annotation centred in the visible part of the canvas.
    func insert(image: CGImage, sourceScale: CGFloat) {
        let visible = scrollView.documentVisibleRect.intersection(canvas.bounds)
        let center = visible.isNull ? CGPoint(x: editorDocument.cropRect.midX, y: editorDocument.cropRect.midY)
                                    : canvas.imagePoint(fromView: CGPoint(x: visible.midX, y: visible.midY))
        let crop = editorDocument.cropRect
        let rect = Self.insertedRect(imageSize: CGSize(width: image.width, height: image.height), sourceScale: sourceScale,
                                     docScale: scale, center: center, limit: CGSize(width: crop.width * 0.8, height: crop.height * 0.8))
        let id = assets.add(image)
        let a = Annotation(id: UUID(), shape: .image(asset: id, rect: rect), style: currentStyle)
        apply(.add(a))
        currentTool = .crop
        select(a)
    }

    /// ⌘V or the toolbar's Paste Image: the clipboard image, or an image file if there is none.
    @objc func pasteImage(_ sender: Any?) {
        if let ns = NSImage(pasteboard: .general), let img = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            // A pasted image has no reliable scale; NSImage's size vs pixels gives the best guess.
            let pointWidth = max(ns.size.width, 1)
            insert(image: img, sourceScale: max(1, (CGFloat(img.width) / pointWidth).rounded()))
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .gif, .tiff]
        panel.allowsMultipleSelection = false
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url,
                  let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
            MainActor.assumeIsolated { self?.insert(image: img, sourceScale: 1) }
        }
    }

    /// ⌘V: text fields paste text; otherwise an image goes onto the canvas.
    @objc func paste(_ sender: Any?) { pasteImage(sender) }

    /// Hides the editor, runs an area capture and places the result on the canvas.
    func addCaptureFromScreen() {
        guard let window else { return }
        finishTextEditing()
        window.orderOut(nil)
        // Give the window server a frame to remove the editor before the screen is frozen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            actions.addCapture { [weak self] result in
                guard let self, let window = self.window else { return }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate()
                if let (img, s) = result { insert(image: img, sourceScale: s) }
            }
        }
    }
}
