import AppKit
import Annotations
import ImageIO
import UniformTypeIdentifiers

/// A copied annotation on the pasteboard, under Snapline's own type, beside the composed image
/// (for pasting into other apps). A snapshot: an image annotation carries its own pixels, so a
/// rotate or an edit after the copy never changes what pastes.
struct AnnotationClip: Codable {
    static let type = NSPasteboard.PasteboardType("dev.snapline.annotation")
    var annotation: Annotation
    /// PNG of an image annotation's pixels, as they were when copied.
    var image: Data?
    /// Tells one copy from the next: each paste of the same copy lands further on.
    var copyID = UUID()
}

/// ⌘C / ⌘V of annotations and ⌥-drag duplicates.
extension EditorWindowController {
    /// ⌘C with an annotation selected: the annotation goes on the pasteboard at once (a quick ⌘V
    /// finds it); the composed image, as Copy Image makes it, joins it once encoded (off the main
    /// thread), unless something else was copied meanwhile. The task is for tests to await.
    @discardableResult
    func copyAnnotation(_ a: Annotation) -> Task<Void, Never>? {
        var clip = AnnotationClip(annotation: a)
        if case .image(let asset, _) = a.shape {
            guard let img = assets[asset], let png = Self.png(img) else { return nil }
            clip.image = png
        }
        guard let data = try? JSONEncoder().encode(clip) else { return nil }
        let pb = annotationPasteboard
        pb.clearContents()
        pb.setData(data, forType: AnnotationClip.type)
        guard let image = exportImage() else { Toast.show("Couldn't export the image"); return nil }
        Toast.show("Copied")
        let change = pb.changeCount
        return Task { await PasteboardWriter.shared.write(image, to: pb, extra: [AnnotationClip.type: data], unlessChangedSince: change) }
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
            // Always the copy's own pixels, under a new id: the copied asset may have turned or gone since.
            guard let png = clip.image, let src = CGImageSourceCreateWithData(png as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return false }
            a.shape = .image(asset: assets.add(img), rect: rect)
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

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
