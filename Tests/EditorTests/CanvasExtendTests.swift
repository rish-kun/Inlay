import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

// The editor's side of the auto-extending canvas: drawing and moving past the image, keeping
// the image where it is on screen, and what export, crop and undo make of it.

@MainActor private func makeEditor(_ extended: ExtendedCanvas = .transparent, exported: ((CGImage) -> Void)? = nil) -> EditorWindowController {
    _ = NSApplication.shared
    let copy: @MainActor (SharedPNG) -> Task<Bool, Never>? = { png in
        png.file().flatMap { try? Data(contentsOf: $0) }.flatMap { NSBitmapImageRep(data: $0)?.cgImage }.map { exported?($0) }
        return Task { true }
    }
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                   preferences: EditorPreferences(escCopies: false, extendedCanvas: extended),
                                   actions: EditorActions(copy: copy, save: noop, saveAs: noop, pin: noop))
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

// MARK: Round 13

@Test @MainActor func textTypedPastTheImageGrowsTheCanvasAsItIsTyped() {
    let e = makeEditor()
    e.currentTool = .text
    let place = imagePlace(e)
    // Clicked left of the image: the canvas grows to the text box at once, the image stays put.
    e.canvas.onMouse?(.down(CGPoint(x: -200, y: 60), shift: false, clicks: 1))
    guard let editor = e.textEditorForTests else { Issue.record("no text entry"); return }
    #expect(e.canvas.canvasRect.minX <= -200)
    #expect(imagePlace(e) == place)
    let tv = editor.textView
    #expect(e.canvas.bounds.contains(tv.frame))
    #expect(tv.frame.minX == e.canvas.viewPoint(fromImage: CGPoint(x: -200, y: 60)).x)
    // Typing on, to the right: still inside the canvas, which grows with it.
    tv.insertText("A long line of text typed beside the image", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(tv.frame.width > 200)   // the box grows with the text
    #expect(e.canvas.bounds.maxX >= tv.frame.maxX + 1)   // caret included
    #expect(e.canvas.bounds.contains(tv.frame))
    #expect(imagePlace(e) == place)
    e.finishTextEditing()
    #expect(e.editorDocument.annotations.count == 1 && e.canvas.canvasRect == e.editorDocument.canvasRect)
    #expect(e.editorDocument.canvasRect.minX <= -200)
    // An empty entry past the image leaves nothing behind: the canvas shrinks back.
    e.editorUndo(nil)
    e.canvas.onMouse?(.down(CGPoint(x: 600, y: 60), shift: false, clicks: 1))
    #expect(e.canvas.canvasRect.maxX > 600)
    e.finishTextEditing()
    #expect(e.canvas.canvasRect == CGRect(x: 0, y: 0, width: 400, height: 300))
}

@Test @MainActor func rasterizeAfterACropKeepsTheCutPixelsCut() {
    var outs: [CGImage] = []
    let e = makeEditor { outs.append($0) }
    e.apply(.crop(old: e.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 300)))
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 280, y: 100, width: 40, height: 40)), style: .default)))
    e.copyImage(nil)
    e.rasterize(nil)
    e.copyImage(nil)
    guard outs.count == 2 else { Issue.record("expected two exports"); return }
    #expect(PixelReader.color(outs[1], at: CGPoint(x: 250, y: 200))?.a == 0)
    #expect(TestImages.pixelsEqual(outs[0], outs[1]))
}

@Test @MainActor func aCutAnnotationShowsOnlyInsideItsCrop() {
    let e = makeEditor()
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 150, y: 100, width: 200, height: 40)), style: .default)
    e.apply(.add(a))
    e.apply(.crop(old: e.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 300)))
    #expect(e.canvas.layer(for: a.id)?.container.mask?.frame == CGRect(x: 0, y: 0, width: 200, height: 300))
    // Something drawn past the crop extends the canvas; the cut one stays cut.
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 380, y: 100, width: 40, height: 40)), style: .default)))
    #expect(e.canvas.canvasRect.maxX > 400 && e.canvas.layer(for: a.id)?.container.mask != nil)
    e.editorUndo(nil); e.editorUndo(nil)
    #expect(e.canvas.layer(for: a.id)?.container.mask == nil)
    e.editorRedo(nil)
    #expect(e.canvas.layer(for: a.id)?.container.mask != nil)
    // Dragged, it's whole again.
    e.currentTool = .crop
    e.canvas.onMouse?(.down(CGPoint(x: 160, y: 100), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 170, y: 110), shift: false))
    #expect(e.canvas.layer(for: a.id)?.container.mask == nil)
    e.canvas.onMouse?(.up(CGPoint(x: 170, y: 110), command: true))
    #expect(e.editorDocument.clips.isEmpty && e.canvas.layer(for: a.id)?.container.mask == nil)
}

@Test @MainActor func backdropShadowIsMaskedOffUnderTheScreenshotAsInTheExport() {
    let e = makeEditor()
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 450, y: 50, width: 40, height: 40)), style: .default)))
    e.apply(.backdrop(old: nil, new: Backdrop(fill: .solid(RGBAColor(r: 0, g: 0, b: 1, a: 1)), padding: 40, shadow: 0.5)))
    let c = e.canvas
    // The transparent extended area (right of the image, below the box): no shadow there.
    #expect(!c.shadowCovers(c.viewPoint(fromImage: CGPoint(x: 440, y: 250))))
    #expect(!c.shadowCovers(c.viewPoint(fromImage: CGPoint(x: 100, y: 100))))
    // Around the framed screenshot, and in its rounded-off corner: shadow.
    #expect(c.shadowCovers(c.viewPoint(fromImage: CGPoint(x: -20, y: 150))))
    let corner = c.viewPoint(fromImage: CGPoint(x: 0, y: 300))
    #expect(c.shadowCovers(CGPoint(x: corner.x + 0.5, y: corner.y + 0.5)))
}

@Test @MainActor func checkerboardSquaresKeepTheirScreenSizeAndStayOnTheImage() {
    let e = makeEditor()
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 450, y: 50, width: 40, height: 40)), style: .default)))
    for m in [0.1, 0.15, 0.5, 1, 4] as [CGFloat] {
        e.scrollView.magnification = m
        e.canvas.setMagnification(m, backingScale: 2)
        guard let g = e.canvas.checkerGrid else { Issue.record("no checkerboard"); return }
        #expect(abs(g.side * m - 8) < 0.001)
    }
    func phase() -> CGPoint? {
        guard let g = e.canvas.checkerGrid else { return nil }
        let o = e.canvas.viewPoint(fromImage: .zero), p = 2 * g.side
        func r(_ v: CGFloat) -> CGFloat { let x = v.truncatingRemainder(dividingBy: p); return abs(x) < 0.001 || abs(abs(x) - p) < 0.001 ? 0 : x }
        return CGPoint(x: r(o.x - g.corner.x), y: r(o.y - g.corner.y))
    }
    #expect(phase() == .zero)
    // The canvas grows left and down: the squares stay anchored to the image.
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: -333, y: 377, width: 40, height: 40)), style: .default)))
    #expect(e.canvas.canvasRect.minX < -333 && phase() == .zero)
    // It covers only what's visible: a handful of tiles at any zoom.
    #expect(e.canvas.checkerGrid.map { $0.side * 64 * 8 >= e.scrollView.contentView.bounds.width / 8 } == true)
}

@Test @MainActor func aChangedReserveLetsGoOfAHeldPlace() {
    let e = makeEditor()
    let clip = e.scrollView.contentView as! CenteringClipView
    clip.hold(at: CGPoint(x: -100, y: -100))
    #expect(clip.holdsPlacement)
    clip.topReserve = 120
    #expect(!clip.holdsPlacement)
    // A resize with nothing past the crop centres the image again.
    clip.hold(at: CGPoint(x: -100, y: -100))
    e.windowDidResize(Notification(name: NSWindow.didResizeNotification))
    #expect(!clip.holdsPlacement)
    // While something extends the canvas the image keeps its place.
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 450, y: 50, width: 40, height: 40)), style: .default)))
    clip.hold(at: clip.bounds.origin)
    e.windowDidResize(Notification(name: NSWindow.didResizeNotification))
    #expect(clip.holdsPlacement)
}

@Test @MainActor func aCopyOverTheOutputCapNeverReachesTheClipboard() {
    // Counted at the copy action itself: the one that would clear the clipboard.
    var copied = 0
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1, escCopies: false,
                                   actions: EditorActions(copy: { _ in copied += 1; return Task { true } }, save: noop, saveAs: noop, pin: noop))
    e.apply(.resize(old: 1, new: 30))   // 108 MP
    e.copyImage(nil)
    #expect(copied == 0)
    e.apply(.resize(old: 30, new: 1))
    e.copyImage(nil)
    #expect(copied == 1)
}

@Test @MainActor func magnifierRingGoesPastTheImageEdge() {
    let e = makeEditor()
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 450, y: 50, width: 40, height: 40)), style: .default)))
    let m = Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 390, y: 150), radius: 40, zoom: 2), style: .default)
    e.apply(.add(m))
    let rings = e.canvas.layer(for: m.id)?.container.sublayers?.compactMap { ($0 as? CAShapeLayer)?.path?.boundingBoxOfPath } ?? []
    #expect(rings.contains { $0.maxX >= 430 })
}

// MARK: Image background

@Test @MainActor func imageBackgroundFillsTheExtensionOnScreenAndInTheCopy() {
    var out: CGImage?
    let e = makeEditor(.imageBackground) { out = $0 }
    let white = RGBA8(r: 255, g: 255, b: 255, a: 255)
    #expect(e.canvas.fillRegions.isEmpty)
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: -80, y: 50, width: 40, height: 40)), style: .default)))
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 100, y: 340, width: 40, height: 40)), style: .default)))
    // Left, below and the corner between: filled with the image's white.
    #expect(e.canvas.fillRegions.count == 3 && e.canvas.fillRegions.allSatisfy { $0.color == white })
    e.copyImage(nil)
    guard let out else { Issue.record("nothing exported"); return }
    let o = e.editorDocument.canvasRect.origin
    #expect(PixelReader.color(out, at: CGPoint(x: -20 - o.x, y: 360 - o.y)) == white)
    // Undo takes the extension and its fill away.
    e.editorUndo(nil); e.editorUndo(nil)
    #expect(e.canvas.fillRegions.isEmpty)
    e.editorRedo(nil)
    #expect(e.canvas.fillRegions.count == 1)
}

@Test @MainActor func transparentSettingLeavesTheExtensionUnfilled() {
    let e = makeEditor(.transparent)
    e.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: -80, y: 50, width: 40, height: 40)), style: .default)))
    #expect(e.canvas.fillRegions.isEmpty && e.canvas.showsChecker && e.edgeFill == nil)
}
