import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

/// White 200×100 with a black 10×10 square at (50, 40): something to remove.
private func squareImage() -> CGImage {
    let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 50, y: 100 - 50, width: 10, height: 10))
    return ctx.makeImage()!
}

@MainActor private final class Copies { var count = 0 }

@MainActor private func makeEditor(_ image: CGImage = squareImage(), copies: Copies = Copies()) -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: image, scale: 1, escCopies: false,
                                   actions: EditorActions(copy: { _ in copies.count += 1 }, save: noop, saveAs: noop, pin: noop))
    // Never the user's clipboard.
    e.annotationPasteboard = NSPasteboard(name: NSPasteboard.Name("dev.snapline.tests.\(UUID().uuidString)"))
    return e
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint, option: Bool = false) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1, option: option))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b))
}

@MainActor private func deleteKey(_ e: EditorWindowController) -> Bool {
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                              characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)!
    return e.handleKey(ev)
}

@Test @MainActor func deleteOverASelectedAreaErasesItUndoably() {
    let e = makeEditor()
    #expect(e.currentTool == .crop)
    e.setPendingCrop(CGRect(x: 40, y: 30, width: 30, height: 30))
    #expect(deleteKey(e))
    guard case .conceal(let r, .erase, _)? = e.editorDocument.annotations.first?.shape else { Issue.record("no erase"); return }
    #expect(r == CGRect(x: 40, y: 30, width: 30, height: 30) && e.pendingCrop == nil)
    // The square is gone from the export: filled from the white around it.
    let out = e.exportImage()!
    #expect(PixelReader.color(out, at: CGPoint(x: 55, y: 45)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    e.editorUndo(nil)
    #expect(e.editorDocument.annotations.isEmpty)
    #expect(PixelReader.color(e.exportImage()!, at: CGPoint(x: 55, y: 45))?.r == 0)
    // With nothing selected, Delete does nothing.
    #expect(deleteKey(e) && e.editorDocument.annotations.isEmpty)
}

@Test @MainActor func copyAndPasteASelectedAnnotation() {
    let copies = Copies()
    let e = makeEditor(copies: copies)
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40))
    let original = e.editorDocument.annotations[0]
    e.currentTool = .crop
    drag(e, CGPoint(x: 10, y: 20), CGPoint(x: 10, y: 20))          // click its edge → select
    #expect(e.selectedID == original.id)
    e.copy(nil)
    // Our own type only; the image was not copied.
    #expect(e.annotationPasteboard.types == [AnnotationClip.type] && copies.count == 0)
    e.paste(nil)
    e.paste(nil)
    let shapes = e.editorDocument.annotations.map(\.shape)
    #expect(shapes == [.rect(CGRect(x: 10, y: 10, width: 50, height: 30)), .rect(CGRect(x: 20, y: 20, width: 50, height: 30)),
                       .rect(CGRect(x: 30, y: 30, width: 50, height: 30))])
    #expect(Set(e.editorDocument.annotations.map(\.id)).count == 3 && e.selectedID == e.editorDocument.annotations[2].id)
    e.editorUndo(nil)
    #expect(e.editorDocument.annotations.count == 2)
    // ⌘⇧C still copies the image; ⌘C with nothing selected does too.
    e.copyImage(nil)
    e.select(nil)
    e.copy(nil)
    #expect(copies.count == 2)
}

@Test @MainActor func pastedCountersTakeTheNextNumberAndImagesKeepTheirPixels() {
    let e = makeEditor()
    let counter = Annotation(id: UUID(), shape: .counter(center: CGPoint(x: 30, y: 30), number: 1), style: .default)
    e.apply(.add(counter))
    e.copyAnnotation(counter)
    e.paste(nil)
    #expect(e.editorDocument.annotations.last?.shape == .counter(center: CGPoint(x: 40, y: 40), number: 2))
    // An image copied in one editor pastes into another with its pixels.
    let source = makeEditor()
    let asset = source.assets.add(TestImages.solid(width: 8, height: 8, rgba: (0, 0, 255, 255)))
    source.copyAnnotation(Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 0, y: 0, width: 8, height: 8)), style: .default))
    let target = makeEditor()
    target.annotationPasteboard = source.annotationPasteboard
    target.paste(nil)
    guard case .image(let id, let rect)? = target.editorDocument.annotations.last?.shape else { Issue.record("no image"); return }
    #expect(rect == CGRect(x: 10, y: 10, width: 8, height: 8) && target.assets[id]?.width == 8)
}

@Test @MainActor func optionDragDuplicatesAndLeavesTheOriginal() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40))
    let original = e.editorDocument.annotations[0]
    drag(e, CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 50), option: true)
    #expect(e.editorDocument.annotations.count == 2 && e.editorDocument.annotations[0] == original)
    let copy = e.editorDocument.annotations[1]
    #expect(copy.id != original.id && copy.shape == .rect(CGRect(x: 110, y: 40, width: 50, height: 30)) && e.selectedID == copy.id)
    // A ⌥-click without a drag adds nothing; a plain drag still moves.
    drag(e, CGPoint(x: 10, y: 20), CGPoint(x: 10, y: 20), option: true)
    #expect(e.editorDocument.annotations.count == 2)
    e.editorUndo(nil)
    #expect(e.editorDocument.annotations == [original])
}

@Test @MainActor func rotateTurnsImageAnnotationsAndExportAndUndoes() {
    let e = makeEditor()
    let rect = Annotation(id: UUID(), shape: .rect(CGRect(x: 10, y: 20, width: 30, height: 10)), style: .default)
    e.apply(.add(rect))
    let asset = e.assets.add(TestImages.topRowRed(width: 4, height: 2))
    e.apply(.add(Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 100, y: 10, width: 4, height: 2)), style: .default)))
    e.rotateClockwise(nil)
    #expect(e.baseImage.width == 100 && e.baseImage.height == 200 && e.editorDocument.imageSize == CGSize(width: 100, height: 200))
    #expect(e.editorDocument.annotations[0].shape == .rect(CGRect(x: 70, y: 10, width: 10, height: 30)))
    #expect(e.assets[asset]?.width == 2 && e.assets[asset]?.height == 4)
    let out = e.exportImage()!
    #expect(out.width == 100 && out.height == 200)
    // The black square (x 50…60, y 40…50) is now at x 100 − y = 50…60, y = 50…60.
    #expect(PixelReader.color(out, at: CGPoint(x: 55, y: 55))?.r == 0 && PixelReader.color(out, at: CGPoint(x: 55, y: 45))?.r == 255)
    e.rotateCounterclockwise(nil)
    e.rotateCounterclockwise(nil)
    #expect(e.baseImage.width == 100 && e.editorDocument.annotations[0].shape == .rect(CGRect(x: 20, y: 160, width: 10, height: 30)))
    e.editorUndo(nil); e.editorUndo(nil); e.editorUndo(nil)
    #expect(e.baseImage.width == 200 && e.editorDocument.annotations[0] == rect && e.assets[asset]?.width == 4)
    #expect(PixelReader.color(e.exportImage()!, at: CGPoint(x: 55, y: 45))?.r == 0)
    e.editorRedo(nil)
    #expect(e.baseImage.width == 100 && e.canvas.bounds.size == CGSize(width: 100, height: 200))
}

@Test @MainActor func anEditorKeepsAndRestoresItsDocument() {
    let e = makeEditor()
    let asset = e.assets.add(TestImages.solid(width: 4, height: 4, rgba: (0, 255, 0, 255)))
    e.apply(.add(Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 1, y: 1, width: 4, height: 4)), style: .default)))
    e.apply(.crop(old: e.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 100, height: 50)))
    e.rotateClockwise(nil)
    let state = e.historyState()
    #expect(e.baseImageChanged && state.images[asset]?.height == 4 && state.document.imageSize == CGSize(width: 100, height: 200))
    // A new editor on the turned pixels takes the document back, with no undo history.
    let restored = makeEditor(e.baseImage)
    restored.restore(state.document, images: state.images)
    #expect(restored.editorDocument.snapshot == state.document && !restored.editorDocument.canUndo && restored.assets[asset] != nil)
    #expect(restored.exportImage()?.width == 50)
    // A document for another image size is ignored.
    let other = makeEditor()
    other.restore(state.document, images: [:])
    #expect(other.editorDocument.annotations.isEmpty)
}
