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
                                   actions: EditorActions(copy: { _ in copies.count += 1; return Task { true } }, save: noop, saveAs: noop, pin: noop))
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

@Test @MainActor func copyAndPasteASelectedAnnotation() async {
    let copies = Copies()
    let e = makeEditor(copies: copies)
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40))
    let original = e.editorDocument.annotations[0]
    e.currentTool = .crop
    drag(e, CGPoint(x: 10, y: 20), CGPoint(x: 10, y: 20))          // click its edge → select
    #expect(e.selectedID == original.id)
    let written = e.copyAnnotation(original)
    // One item, there at once: the annotation, and the composed image (PNG and TIFF for other apps),
    // pasteable before its encode has finished.
    let types = e.annotationPasteboard.types ?? []
    #expect(types.contains(AnnotationClip.type) && types.contains(.png) && types.contains(.tiff) && copies.count == 0)
    #expect(e.annotationPasteboard.pasteboardItems?.count == 1)
    let png = e.annotationPasteboard.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
    #expect(png?.pixelsWide == 200 && png?.pixelsHigh == 100)
    await written?.value
    // A snapshot: an edit after the copy doesn't change what pastes into other apps.
    let late = e.copyAnnotation(original)
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 100, y: 60, width: 20, height: 20)), style: .default)))
    await late?.value
    let lateImage = e.annotationPasteboard.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }?.cgImage
    #expect(lateImage.flatMap { PixelReader.color($0, at: CGPoint(x: 100, y: 70)) } == RGBA8(r: 255, g: 255, b: 255, a: 255))
    e.editorUndo(nil)
    e.copy(nil)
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

@Test @MainActor func aCopiedImageIsASnapshotThatSurvivesARotate() {
    let e = makeEditor()
    let asset = e.assets.add(TestImages.topRowRed(width: 4, height: 2))
    let image = Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 20, y: 10, width: 4, height: 2)), style: .default)
    e.apply(.add(image))
    e.copyAnnotation(image)
    e.rotateClockwise(nil)                                     // the shared asset turns to 2×4
    e.paste(nil)
    guard case .image(let id, let rect)? = e.editorDocument.annotations.last?.shape else { Issue.record("no image"); return }
    // Its own pixels, under a new id, as copied: 4×2 into a 4×2 rect, not the turned 2×4 stretched.
    #expect(id != asset && rect == CGRect(x: 30, y: 20, width: 4, height: 2))
    #expect(e.assets[id]?.width == 4 && e.assets[id]?.height == 2 && e.assets[asset]?.width == 2)
    var out = e.exportImage()!
    #expect(PixelReader.color(out, at: CGPoint(x: 31, y: 20))?.g == 0 && PixelReader.color(out, at: CGPoint(x: 31, y: 21))?.g == 255)
    e.editorUndo(nil)                                          // the paste
    out = e.exportImage()!
    #expect(e.editorDocument.annotations.count == 1 && PixelReader.color(out, at: CGPoint(x: 31, y: 20))?.g == 255)
    e.editorUndo(nil)                                          // the turn
    #expect(e.baseImage.width == 200 && e.assets[asset]?.width == 4 && e.editorDocument.annotations == [image])
    // Pasted again into the unturned image, still its own copy.
    e.paste(nil)
    guard case .image(let again, _)? = e.editorDocument.annotations.last?.shape else { Issue.record("no image"); return }
    #expect(again != asset && again != id && e.assets[again]?.width == 4)
}

@Test @MainActor func rotateUndoAndRedoDropALiveGestureAndThePendingCrop() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40))
    let rect = e.editorDocument.annotations[0]
    // Mid-move, ⌘R: the turn wins and the drag's release commits nothing.
    e.currentTool = .crop
    e.canvas.onMouse?(.down(CGPoint(x: 10, y: 20), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 40, y: 30), shift: false))
    e.rotateClockwise(nil)
    e.canvas.onMouse?(.dragged(CGPoint(x: 50, y: 50), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 50, y: 50)))
    #expect(e.editorDocument.annotations.count == 1 && e.editorDocument.annotations[0].shape == .rect(CGRect(x: 60, y: 10, width: 30, height: 50)))
    // Mid-draw, ⌘Z: the turn is undone and the new shape never lands.
    e.currentTool = .oval
    e.canvas.onMouse?(.down(CGPoint(x: 5, y: 5), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 30, y: 30), shift: false))
    e.editorUndo(nil)
    e.canvas.onMouse?(.up(CGPoint(x: 30, y: 30)))
    #expect(e.editorDocument.annotations == [rect] && e.baseImage.width == 200)
    // A pending crop is in the old orientation: undo or redo of a turn drops it.
    e.currentTool = .crop
    e.setPendingCrop(CGRect(x: 10, y: 10, width: 50, height: 20))
    e.editorRedo(nil)
    #expect(e.pendingCrop == nil && e.baseImage.width == 100)
    e.setPendingCrop(CGRect(x: 10, y: 10, width: 20, height: 50))
    e.editorUndo(nil)
    #expect(e.pendingCrop == nil && e.baseImage.width == 200)
    // An undo that doesn't turn the image keeps it.
    e.setPendingCrop(CGRect(x: 10, y: 10, width: 50, height: 20))
    e.editorUndo(nil)
    #expect(e.pendingCrop == CGRect(x: 10, y: 10, width: 50, height: 20) && e.editorDocument.annotations.isEmpty)
}

@Test @MainActor func editorLettersFollowTheKeyboardLayout() {
    let e = makeEditor()
    func type(_ chars: String, code: UInt16) {
        let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                  characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        _ = e.handleKey(ev)
    }
    type("a", code: 12)                                         // AZERTY's A, at US Q
    #expect(e.currentTool == .arrow)
    type("t", code: 17)
    #expect(e.currentTool == .text)
    type("л", code: 37)                                         // Russian: the key at US L falls back to its position
    #expect(e.currentTool == Tool.forKey("l"))
    e.currentTool = .crop
    type(",", code: 46)                                         // AZERTY's comma at US M is no letter
    #expect(e.currentTool == .crop)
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

@Test @MainActor func aLargeCopyPastesInAnotherAppAtOnce() async {
    // 3600×2200, with an arrow: the composed image is promised, composed and encoded in the
    // background; a paste that comes first waits for it and gets it whole.
    let e = makeEditor(TestImages.solid(width: 3600, height: 2200, rgba: (20, 40, 60, 255)))
    let arrow = Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 1800, y: 1100)), style: .default)
    e.apply(.add(arrow))
    let written = e.copyAnnotation(arrow)
    let png = e.annotationPasteboard.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
    #expect(png?.pixelsWide == 3600 && png?.pixelsHigh == 2200)
    #expect(NSBitmapImageRep(data: e.annotationPasteboard.data(forType: .tiff) ?? Data())?.pixelsWide == 3600)
    await written?.value
    e.annotationPasteboard.releaseGlobally()
}

@Test @MainActor func pastesOfOneCopyShareOneImageUntilItTurns() {
    let e = makeEditor()
    let asset = e.assets.add(TestImages.topRowRed(width: 4, height: 2))
    let image = Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 20, y: 10, width: 4, height: 2)), style: .default)
    e.apply(.add(image))
    e.copyAnnotation(image)
    for _ in 0..<5 { e.paste(nil) }
    func pastedAssets() -> [UUID] {
        e.editorDocument.annotations.dropFirst().compactMap { if case .image(let id, _) = $0.shape { id } else { nil } }
    }
    // Five pastes, one decoded copy of the clip's pixels (not the source asset, which may change).
    #expect(pastedAssets().count == 5 && Set(pastedAssets()).count == 1 && pastedAssets()[0] != asset && e.assets.count == 2)
    // After a turn, the next paste is the clip's own unturned pixels again: a new asset.
    e.rotateClockwise(nil)
    e.paste(nil)
    #expect(Set(pastedAssets()).count == 2 && e.assets[pastedAssets().last!]?.width == 4 && e.assets.count == 3)
}
