import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

@MainActor private func makeEditor(_ image: CGImage, pasteboard: NSPasteboard) -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: image, scale: 1, escCopies: false,
                                   actions: EditorActions(copy: { _ in Task { true } }, save: noop, saveAs: noop, pin: noop))
    e.annotationPasteboard = pasteboard
    return e
}

/// A copied image annotation's payload (its pixels as PNG, in the clip's JSON) is made off the main
/// thread with the composed image: once the copy is done, it's ready, and a paste into another
/// editor reads those bytes and gets the pixels whole.
@Test @MainActor func aCopiedImageAnnotationsPayloadIsReadyWhenTheCopyIsDone() async throws {
    let pb = NSPasteboard(name: NSPasteboard.Name("dev.snapline.tests.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let source = makeEditor(TestImages.flatUI(width: 640, height: 400), pasteboard: pb)
    let pixels = TestImages.noise(width: 300, height: 200)
    let asset = source.assets.add(pixels)
    let image = Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 20, y: 20, width: 300, height: 200)), style: .default)
    source.apply(.add(image))
    let written = try #require(source.copyAnnotation(image))
    await written.value
    let entry = try #require(PasteboardWriter.shared.providers.values.first { $0.pasteboard === pb })
    #expect(entry.provider.isPrepared && entry.provider.extras[AnnotationClip.type] != nil)
    let target = makeEditor(TestImages.flatUI(width: 640, height: 400), pasteboard: pb)
    target.paste(nil)
    guard case .image(let id, let rect)? = target.editorDocument.annotations.last?.shape else { Issue.record("no image"); return }
    #expect(rect == CGRect(x: 30, y: 30, width: 300, height: 200))
    let pasted = try #require(target.assets[id])
    #expect(pasted.width == 300 && pasted.height == 200)
    for p in [CGPoint(x: 0, y: 0), CGPoint(x: 151, y: 77), CGPoint(x: 299, y: 199)] {
        #expect(PixelReader.color(pasted, at: p) == PixelReader.color(pixels, at: p))
    }
}

/// ⌘C on an annotation when the composed image is over the output cap: the annotation alone is
/// copied (no PNG promised that would come up empty), it pastes, and the toast says the image was
/// left out.
@Test @MainActor func copyingAnAnnotationOverTheOutputCapCopiesTheAnnotationAlone() async throws {
    let pb = NSPasteboard(name: NSPasteboard.Name("dev.snapline.tests.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let source = makeEditor(TestImages.flatUI(width: 400, height: 300), pasteboard: pb)
    let box = Annotation(id: UUID(), shape: .rect(CGRect(x: 20, y: 20, width: 80, height: 60)), style: .default)
    source.apply(.add(box))
    source.apply(.resize(old: 1, new: 30))   // 108 MP: over the cap
    #expect(!source.editorDocument.fitsOutputLimit)
    let written = try #require(source.copyAnnotation(box))
    await written.value
    #expect(pb.types == [AnnotationClip.type])
    let (text, kind) = EditorWindowController.copyMessage(true, withImage: false)
    #expect(kind == .warning && text.contains("too large") && EditorWindowController.copyMessage(false, withImage: false).1 == .error)
    let target = makeEditor(TestImages.flatUI(width: 400, height: 300), pasteboard: pb)
    target.paste(nil)
    guard case .rect(let r)? = target.editorDocument.annotations.last?.shape else { Issue.record("no rect"); return }
    #expect(r == CGRect(x: 30, y: 30, width: 80, height: 60))
}
