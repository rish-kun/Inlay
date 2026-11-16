import AppKit
import Annotations
import ImageIO
import UniformTypeIdentifiers

/// A copied annotation on the pasteboard, under Snapline's own type only (other apps see
/// nothing to paste). A pasted image carries its pixels, for pasting into another editor.
struct AnnotationClip: Codable {
    static let type = NSPasteboard.PasteboardType("dev.snapline.annotation")
    var annotation: Annotation
    /// PNG of an image annotation's pixels.
    var image: Data?
}

/// ⌘C / ⌘V of annotations and ⌥-drag duplicates.
extension EditorWindowController {
    func copyAnnotation(_ a: Annotation) {
        var clip = AnnotationClip(annotation: a)
        if case .image(let asset, _) = a.shape, let img = assets[asset] { clip.image = Self.png(img) }
        guard let data = try? JSONEncoder().encode(clip) else { return }
        annotationPasteboard.clearContents()
        annotationPasteboard.setData(data, forType: AnnotationClip.type)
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
        pasteRun = (pb.changeCount, pb.changeCount == pasteRun.change ? pasteRun.count + 1 : 1)
        let offset = 10 * scale * CGFloat(pasteRun.count)
        var a = AnnotationEditing.moved(clip.annotation, dx: offset, dy: offset)
        a.id = UUID()
        switch a.shape {
        case .counter(let c, _):
            a.shape = .counter(center: c, number: editorDocument.nextCounterNumber)
        case .image(let asset, let rect) where assets[asset] == nil:
            // Copied in another editor: its pixels come along.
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
