import AppKit
import Annotations
import ImageIO
import Imaging

/// A copied annotation on the pasteboard, under Inlay's own type, beside the composed image
/// (for pasting into other apps). A snapshot: an image annotation carries its own pixels, so a
/// rotate or an edit after the copy never changes what pastes.
struct AnnotationClip: Codable {
    static let type = NSPasteboard.PasteboardType("dev.snapline.annotation")
    var annotation: Annotation
    /// PNG of an image annotation's pixels, as they were when copied.
    var image: Data?
    /// Tells one copy from the next: each paste of the same copy lands further on.
    var copyID = UUID()

    /// The clip's JSON, with `pixels` (an image annotation's, as copied) as its PNG.
    func encoded(pixels: CGImage?) -> Data? {
        var clip = self
        if let pixels {
            guard let png = try? ImageEncoder.encode(pixels, as: .png, downscaleTo1x: false, scale: 1) else { return nil }
            clip.image = png
        }
        return try? JSONEncoder().encode(clip)
    }
}

/// ⌘C / ⌘V of annotations and ⌥-drag duplicates.
extension EditorWindowController {
    /// ⌘C with an annotation selected: one pasteboard item, there at once, with the annotation and
    /// the composed image (as Copy Image makes it: a PNG, which AppKit converts to TIFF for apps that
    /// ask). Both are promised: made from a snapshot of the editor as it is now, the annotation (an
    /// image annotation's pixels encoded with it) and then the image made right away off the main
    /// thread, so a paste rarely waits and later edits never change it. An image too large to
    /// export is checked for first and left out (the annotation alone is copied, and the toast says
    /// so), so the promise never comes up empty. "Copied" once that's done (an error if it failed).
    /// The task is for tests to await.
    @discardableResult
    func copyAnnotation(_ a: Annotation) -> Task<Void, Never>? {
        let pixels: CGImage?
        if case .image(let asset, _) = a.shape {
            guard let img = assets[asset] else { return nil }
            pixels = img
        } else {
            pixels = nil
        }
        let clip = AnnotationClip(annotation: a)
        finishTextEditing()
        let withImage = editorDocument.fitsOutputLimit
        let png = withImage ? exportSnapshot() : nil
        guard let written = PasteboardWriter.shared.write(png, to: annotationPasteboard, extra: [AnnotationClip.type: { clip.encoded(pixels: pixels) }])
        else { Self.announceCopy(false); return nil }
        return Task { Self.announceCopy(await written.value, withImage: withImage) }
    }

    /// The toast for a copy once its image is ready (or failed); `withImage` false: only the
    /// annotation went (the image was too large).
    static func announceCopy(_ copied: Bool, withImage: Bool = true) {
        let (text, kind) = copyMessage(copied, withImage: withImage)
        Toast.show(text, kind: kind)
    }

    static func copyMessage(_ copied: Bool, withImage: Bool) -> (String, ToastKind) {
        guard copied else { return ("Couldn't copy the image", .error) }
        return withImage ? ("Copied", .success) : ("Copied the annotation — the image is too large to include", .warning)
    }

    /// A failure's toast: the error mark, and VoiceOver reads it at once.
    static func showError(_ text: String) { Toast.show(text, kind: .error) }

    /// The image Copy Image would make, composed later (off the main thread) from what the editor
    /// shows now: text being typed committed, and the base, document and images as they are.
    func exportSnapshot() -> SharedPNG {
        finishTextEditing()
        let base = baseImage, document = editorDocument, scale = scale, picture = exportPicture()
        let extended = preferences.extendedCanvas, edges = edgeFill, effected = effectsPicture
        let images = assets.snapshot(document.annotations.compactMap { if case .image(let id, _) = $0.shape { id } else { nil } })
        return SharedPNG {
            // A backdrop picture still loading is waited for here, off the main thread; one that
            // takes too long fails the copy (which says so) rather than copy a stand-in fill.
            let wallpaper: CGImage?
            switch picture {
            case .ready(let w): wallpaper = w
            case .loading(let load):
                switch load.wait(PictureLoad.copyWait) {
                case .picture(let w): wallpaper = w
                case .unreadable: wallpaper = nil   // the plain fill the canvas falls back to
                case .pending: return nil
                }
            }
            return Exporter.render(base: base, document: document, scale: scale, assets: images, wallpaper: wallpaper, extended: extended, edges: edges,
                                   effected: effected)
        }
    }

    /// ⌘V: a copied annotation if there is one, 10 pt further on with each paste of the same copy,
    /// selected; otherwise an image goes onto the canvas (text fields paste their own text).
    @objc func paste(_ sender: Any?) {
        if !pasteAnnotation() { pasteImage(sender) }
    }

    private func pasteAnnotation() -> Bool {
        let pb = annotationPasteboard
        guard let data = pb.data(forType: AnnotationClip.type), let clip = try? JSONDecoder().decode(AnnotationClip.self, from: data)
        else { return false }
        finishTextEditing()
        pasteRun = (clip.copyID, clip.copyID == pasteRun.copy ? pasteRun.count + 1 : 1)
        let offset = 10 * scale * CGFloat(pasteRun.count)
        var a = AnnotationEditing.moved(clip.annotation, dx: offset, dy: offset)
        a.id = UUID()
        switch a.shape {
        case .counter(let c, _):
            a.shape = .counter(center: c, number: editorDocument.nextCounterNumber)
        case .image(_, let rect):
            // Always the copy's own pixels: the copied asset may have turned or gone since. Every
            // paste of one copy shares the one decoded image, until the image turns.
            guard let asset = assets.add(key: clip.copyID, {
                clip.image.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            }) else { return false }
            a.shape = .image(asset: asset, rect: rect)
        default:
            break
        }
        currentTool = .crop
        addAndSelect(a)
        return true
    }

    /// Adds `a` and selects it; a text-only blur finds its words first (and is selected then).
    func addAndSelect(_ a: Annotation) {
        if case .conceal(_, let mode, let regions) = a.shape, mode.isTextOnly, regions.isEmpty {
            commit(.add(a))
            return
        }
        apply(.add(a))
        select(a)
    }
}
