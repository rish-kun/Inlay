import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

// The editor's side of the auto-extending canvas: drawing and moving past the image, keeping
// the image where it is on screen, and what export, crop and undo make of it.

@MainActor private func makeEditor(exported: ((CGImage) -> Void)? = nil) -> EditorWindowController {
    _ = NSApplication.shared
    let copy: @MainActor (SharedPNG) -> Task<Bool, Never>? = { png in
        png.file().flatMap { try? Data(contentsOf: $0) }.flatMap { NSBitmapImageRep(data: $0)?.cgImage }.map { exported?($0) }
        return Task { true }
    }
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                   escCopies: false, actions: EditorActions(copy: copy, save: noop, saveAs: noop, pin: noop))
    e.scrollView.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)   // zoomed out: room around the image
    e.scrollView.contentView.scroll(to: e.scrollView.contentView.constrainBoundsRect(e.scrollView.contentView.bounds).origin)
    return e
}

/// Where image pixel (0, 0) is in the viewport: the image's place on screen.
@MainActor private func imagePlace(_ e: EditorWindowController) -> CGPoint {
    let p = e.canvas.viewPoint(fromImage: .zero), o = e.scrollView.contentView.bounds.origin
    return CGPoint(x: p.x - o.x, y: p.y - o.y)
}

@Test @MainActor func drawingBesideTheImageExtendsTheCanvasLiveAndKeepsTheImagePut() {
    let e = makeEditor()
    e.currentTool = .rectangle
    let place = imagePlace(e)
    e.canvas.onMouse?(.down(CGPoint(x: -150, y: 50), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: -50, y: 120), shift: false))
    // Mid-drag: the canvas has already grown left to the shape; the image hasn't moved.
    #expect(e.canvas.canvasRect.minX < -150 && e.canvas.frame.width > 500)
    #expect(imagePlace(e) == place)
    e.canvas.onMouse?(.up(CGPoint(x: -50, y: 120)))
    #expect(e.editorDocument.annotations.count == 1)
    #expect(e.editorDocument.canvasRect == e.canvas.canvasRect && e.editorDocument.canvasRect != e.editorDocument.cropRect)
    #expect(imagePlace(e) == place)
    e.editorUndo(nil)
    #expect(e.canvas.canvasRect == CGRect(x: 0, y: 0, width: 400, height: 300))
    #expect(imagePlace(e) == place)
    e.editorRedo(nil)
    #expect(e.canvas.canvasRect.minX < -150)
}

@Test @MainActor func movingAShapeOutAndBackGrowsAndShrinksTheCanvas() {
    let e = makeEditor()
    e.currentTool = .rectangle
    var style = AnnotationStyle.default; style.fill = .opaque
    e.currentStyle = style
    e.canvas.onMouse?(.down(CGPoint(x: 300, y: 100), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 350, y: 150), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 350, y: 150)))
    let place = imagePlace(e)
    // Drag it right, past the image's edge.
    e.canvas.onMouse?(.down(CGPoint(x: 325, y: 125), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 525, y: 125), shift: false))
    #expect(e.canvas.canvasRect.maxX > 550)
    e.canvas.onMouse?(.up(CGPoint(x: 525, y: 125)))
    #expect(e.editorDocument.canvasRect.maxX > 550 && imagePlace(e) == place)
    // And back in: the canvas shrinks to the image again.
    e.canvas.onMouse?(.down(CGPoint(x: 525, y: 125), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 325, y: 125), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 325, y: 125)))
    #expect(e.editorDocument.canvasRect == CGRect(x: 0, y: 0, width: 400, height: 300))
    #expect(imagePlace(e) == place)
}

@Test @MainActor func exportUsesTheExtendedCanvas() {
    var out: CGImage?
    let e = makeEditor { out = $0 }
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(CGPoint(x: 450, y: 50), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 520, y: 100), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 520, y: 100)))
    e.copyImage(nil)
    guard let out else { Issue.record("nothing exported"); return }
    #expect(CGSize(width: out.width, height: out.height) == e.editorDocument.outputSize)
    #expect(out.width > 520)
    #expect(PixelReader.color(out, at: CGPoint(x: 430, y: 200))?.a == 0)   // past the image, below the box
}

@Test @MainActor func blurDrawnPastTheImageIsKeptToIt() {
    let e = makeEditor()
    e.currentTool = .blur
    e.canvas.onMouse?(.down(CGPoint(x: 350, y: 250), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 500, y: 400), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 500, y: 400), command: true))
    #expect(e.editorDocument.annotations.first?.shape.box == CGRect(x: 350, y: 250, width: 50, height: 50))
    #expect(e.editorDocument.canvasRect == e.editorDocument.cropRect)
    // Wholly off the image: nothing to blur, nothing added.
    e.canvas.onMouse?(.down(CGPoint(x: 450, y: 50), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 500, y: 100), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 500, y: 100), command: true))
    #expect(e.editorDocument.annotations.count == 1)
}

@Test @MainActor func cropCanTakeInTheExtendedArea() {
    let e = makeEditor()
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(CGPoint(x: 450, y: 50), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 520, y: 100), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 520, y: 100)))
    e.currentTool = .crop
    e.setPendingCrop(CGRect(x: 380, y: 20, width: 2000, height: 100))   // clamped to the canvas
    #expect(e.pendingCrop.map { $0.minX == 380 && $0.maxX == e.editorDocument.canvasRect.maxX } == true)
    e.commitCrop()
    #expect(e.editorDocument.cropRect.minX == 380 && e.editorDocument.outputSize.width > 140)
}

@Test @MainActor func rasterizeKeepsShapesPastTheImage() {
    let e = makeEditor()
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(CGPoint(x: -100, y: 50), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: -20, y: 100), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: -20, y: 100)))
    let size = e.editorDocument.outputSize
    e.rasterize(nil)
    #expect(e.editorDocument.annotations.isEmpty)
    #expect(e.editorDocument.outputSize == size && e.baseImage.width == Int(size.width))
}

@Test @MainActor func emptyCanvasAroundTheImageTakesTheMouse() {
    let e = makeEditor()
    let clip = e.scrollView.contentView
    // A point in the viewport (the clip view's superview's space) but off the smaller canvas.
    let p = CGPoint(x: clip.frame.minX + 2, y: clip.frame.minY + 2)
    #expect(!e.canvas.frame.contains(clip.convert(p, from: clip.superview)))
    #expect(clip.hitTest(p) === e.canvas)
}

@Test func heldViewportKeepsASmallDocumentWhereItIs() {
    // Held: the proposed origin stands while the document stays on screen (to the margin).
    #expect(CenteringClipView.origin(-300, length: 1000, document: 400, margin: 8, holding: true) == -300)
    #expect(CenteringClipView.origin(-700, length: 1000, document: 400, margin: 8, holding: true) == -608)
    #expect(CenteringClipView.origin(50, length: 1000, document: 400, margin: 8, holding: true) == 8)
    // A larger document scrolls as before.
    #expect(CenteringClipView.origin(120, length: 300, document: 1000, margin: 8, holding: true) == 120)
}
