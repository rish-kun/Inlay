import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint, clicks: Int = 1) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: clicks))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b))
}

@MainActor private func key(_ e: EditorWindowController, _ code: UInt16, _ chars: String = "") -> Bool {
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                              characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    return e.handleKey(ev)
}

@Test @MainActor func drawSelectDeleteUndo() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    #expect(e.editorDocument.annotations.count == 1)
    drag(e, CGPoint(x: 10, y: 30), CGPoint(x: 10, y: 30))          // click its edge → select
    #expect(key(e, 51))                                              // Delete
    #expect(e.editorDocument.annotations.isEmpty)
    e.editorUndo(nil)
    #expect(e.editorDocument.annotations.count == 1)
}

@Test @MainActor func moveExistingShape() {
    let e = makeEditor()
    e.currentTool = .oval
    var style = AnnotationStyle.default; style.fill = .opaque
    e.currentStyle = style
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 60))
    drag(e, CGPoint(x: 35, y: 35), CGPoint(x: 135, y: 85))
    guard case .oval(let r) = e.editorDocument.annotations.first?.shape else { Issue.record(); return }
    #expect(r.origin == CGPoint(x: 110, y: 60) && e.editorDocument.annotations.count == 1)
}

@Test @MainActor func cropWithReturnAndEscCancels() {
    let e = makeEditor()
    #expect(key(e, 9, "v"))                                          // V → crop tool
    #expect(e.currentTool == .crop)
    drag(e, CGPoint(x: 20, y: 20), CGPoint(x: 220, y: 120))
    #expect(key(e, 53))                                              // Esc clears the pending crop
    #expect(key(e, 36))                                              // Return: nothing pending → no crop
    #expect(e.editorDocument.cropRect.width == 400)
    drag(e, CGPoint(x: 20, y: 20), CGPoint(x: 220, y: 120))
    #expect(key(e, 36))
    #expect(e.editorDocument.cropRect == CGRect(x: 20, y: 20, width: 200, height: 100))
}

@Test @MainActor func styleChangeRestylesSelection() {
    let e = makeEditor()
    e.currentTool = .line
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 10))
    drag(e, CGPoint(x: 100, y: 10), CGPoint(x: 100, y: 10))        // select it
    var s = e.currentStyle; s.color = .palette[1]
    e.currentStyle = s
    #expect(e.editorDocument.annotations.first?.style.color == .palette[1])
    #expect(e.editorDocument.canUndo)
}

@Test @MainActor func toolKeysSwitchTools() {
    let e = makeEditor()
    #expect(key(e, 15, "r") && e.currentTool == .rectangle)
    #expect(key(e, 37, "l") && e.currentTool == .line)
    #expect(!key(e, 7, "x"))
}

// Shottr opens on Select & Crop with no options; they appear for drawing tools and
// whenever a shape is selected, and Select & Crop can move shapes.
@Test @MainActor func selectToolIsDefaultAndShowsOptionsOnlyWhenNeeded() {
    let e = makeEditor()
    #expect(e.currentTool == .crop && e.optionsBar.isHidden)
    e.currentTool = .rectangle
    #expect(!e.optionsBar.isHidden)
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    #expect(key(e, 9, "v") && e.optionsBar.isHidden)
    drag(e, CGPoint(x: 10, y: 30), CGPoint(x: 10, y: 30))          // click its edge → selected
    #expect(!e.optionsBar.isHidden)
    drag(e, CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 30))          // drag the body (not a handle) moves it, no crop
    guard case .rect(let r) = e.editorDocument.annotations.first?.shape else { Issue.record(); return }
    #expect(r.origin == CGPoint(x: 30, y: 20) && e.selectionRect() != nil)
    #expect(key(e, 53) && e.optionsBar.isHidden)                     // Esc deselects → bar hides
}

@Test @MainActor func draggingSelectedCornerResizes() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    drag(e, CGPoint(x: 10, y: 30), CGPoint(x: 10, y: 30))            // select it
    e.currentTool = .crop
    drag(e, CGPoint(x: 111, y: 61), CGPoint(x: 210, y: 160))         // grab the bottom-right handle
    #expect(e.editorDocument.annotations.first?.shape == .rect(CGRect(x: 10, y: 10, width: 199, height: 149)))
}

@Test @MainActor func counterClicksNumberInOrderAndDigitsSetSpotlight() {
    let e = makeEditor()
    #expect(key(e, 8, "c") && e.currentTool == .counter)
    drag(e, CGPoint(x: 50, y: 50), CGPoint(x: 50, y: 50))
    drag(e, CGPoint(x: 150, y: 50), CGPoint(x: 150, y: 50))
    let numbers = e.editorDocument.annotations.compactMap { a -> Int? in
        if case .counter(_, let n) = a.shape { return n } else { return nil }
    }
    #expect(numbers == [1, 2])
    #expect(key(e, 1, "s") && e.currentTool == .spotlight)
    drag(e, CGPoint(x: 200, y: 100), CGPoint(x: 300, y: 200))
    #expect(key(e, 26, "7") && e.editorDocument.spotlightDarkness == 7)
    e.editorUndo(nil)
    #expect(e.editorDocument.spotlightDarkness == 5)
}

@Test @MainActor func highlighterUsesItsOwnPalette() {
    let e = makeEditor()
    #expect(key(e, 4, "h"))
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 100, y: 30))
    #expect(e.editorDocument.annotations.first?.style.color == RGBAColor.highlighterPalette[0])
    e.currentTool = .arrow
    #expect(e.currentStyle.color == RGBAColor.palette[0])
}

@Test @MainActor func blurToolAddsConceal() {
    let e = makeEditor()
    #expect(key(e, 11, "b") && e.currentTool == .blur && !e.optionsBar.concealMode.isHidden)
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    #expect(e.editorDocument.annotations.first?.shape == .conceal(CGRect(x: 10, y: 10, width: 100, height: 50), mode: .blur, regions: []))
}

@Test @MainActor func eraseTextOverBlankAreaAddsNothing() async {
    let e = makeEditor()
    var s = e.currentStyle
    s.conceal = .eraseText
    e.currentStyle = s
    e.currentTool = .blur
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 210, y: 110))
    for _ in 0..<80 where e.editorDocument.annotations.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
    #expect(e.editorDocument.annotations.isEmpty)
}

@MainActor private func panelsEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.panels(), scale: 1, escCopies: true,
                                  actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@MainActor private func strokeRect(_ e: EditorWindowController, hold: Bool) {
    var pts: [CGPoint] = []
    for x in stride(from: 20, through: 140, by: 6) { pts.append(CGPoint(x: x, y: 150)) }
    for y in stride(from: 150, through: 210, by: 6) { pts.append(CGPoint(x: 140, y: y)) }
    for x in stride(from: 140, through: 20, by: -6) { pts.append(CGPoint(x: x, y: 210)) }
    for y in stride(from: 210, through: 152, by: -6) { pts.append(CGPoint(x: 20, y: y)) }
    e.canvas.onMouse?(.down(pts[0], shift: false, clicks: 1))
    for (i, p) in pts.enumerated() { e.canvas.onMouse?(.dragged(p, shift: false, time: 10 + Double(i) * 0.01)) }
    let end = 10 + Double(pts.count) * 0.01
    e.canvas.onMouse?(.up(pts.last!, time: hold ? end + 0.6 : end + 0.05))
}

@Test @MainActor func freehandHeldStillBecomesARectangle() {
    let e = panelsEditor()
    e.currentTool = .freehand
    strokeRect(e, hold: true)
    guard case .rect(let r)? = e.editorDocument.annotations.first?.shape else { Issue.record("\(String(describing: e.editorDocument.annotations.first?.shape))"); return }
    #expect(abs(r.width - 120) <= 4 && abs(r.height - 60) <= 4)
}

@Test @MainActor func quickReleaseKeepsFreehand() {
    let e = panelsEditor()
    e.currentTool = .freehand
    strokeRect(e, hold: false)
    guard case .freehand? = e.editorDocument.annotations.first?.shape else { Issue.record(); return }
}

@Test @MainActor func clickInSelectAndCropSelectsAPanel() {
    let e = panelsEditor()
    drag(e, CGPoint(x: 100, y: 70), CGPoint(x: 100, y: 70))
    #expect(e.selectionRect() == TestImages.panelA)
    #expect(key(e, 36))
    #expect(e.editorDocument.cropRect == TestImages.panelA)
}

@Test @MainActor func drawnRectSnapsUnlessCommandIsHeld() {
    let e = panelsEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 44, y: 34), CGPoint(x: 156, y: 106))
    #expect(e.editorDocument.annotations.last?.shape == .rect(TestImages.panelA))
    e.canvas.onMouse?(.down(CGPoint(x: 205, y: 64), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: 256, y: 196), shift: false))
    e.canvas.onMouse?(.up(CGPoint(x: 256, y: 196), command: true))
    #expect(e.editorDocument.annotations.last?.shape == .rect(CGRect(x: 205, y: 64, width: 51, height: 132)))
}

@Test @MainActor func resizeAndRasterize() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    let half = NSMenuItem(); half.tag = 50
    e.resizeImage(half)
    #expect(e.exportImage()?.width == 200)
    e.rasterize(nil)
    #expect(e.editorDocument.annotations.isEmpty && !e.editorDocument.canUndo && e.editorDocument.outputScale == 0.5)
    // The rectangle is now part of the image.
    #expect(PixelReader.color(e.baseImage, at: CGPoint(x: 10, y: 30))?.g ?? 255 < 100)
}

@Test @MainActor func colorKeysCopyInTheChosenFormat() {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.panels(), scale: 1,
                                   preferences: EditorPreferences(colorFormat: .rgb),
                                   actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
    e.canvas.onHover?(CGPoint(x: 100, y: 70))
    #expect(key(e, 48, "\t"))
    #expect(NSPasteboard.general.string(forType: .string) == "48, 52, 60")
    // C in Select & Crop with a selection copies its average; the contrast readout appears.
    drag(e, CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 100))      // part panel, part page (no edges to snap to)
    #expect(!e.topBar.contrastInfo.isHidden)
    #expect(key(e, 8, "c") && e.currentTool == .crop)
    #expect(NSPasteboard.general.string(forType: .string)?.hasPrefix("1") == true)
    e.setPendingCrop(nil)
    #expect(e.topBar.contrastInfo.isHidden)
    #expect(key(e, 8, "c") && e.currentTool == .counter)
}

@Test @MainActor func rulerMeasuresAndImprints() {
    let e = panelsEditor()
    e.currentTool = .ruler
    e.canvas.onHover?(CGPoint(x: 100, y: 70))
    #expect(e.rulerMeasurement()?.shape == .ruler(from: CGPoint(x: 40, y: 70.5), to: CGPoint(x: 160, y: 70.5), label: "120 px"))
    #expect(key(e, 19, "2"))                       // vertical
    #expect(key(e, 35, "p"))                       // points (scale 1: same number)
    guard case .ruler(_, _, let label)? = e.rulerMeasurement()?.shape else { Issue.record(); return }
    #expect(label == "80 pt")
    e.canvas.onMouse?(.down(CGPoint(x: 100, y: 70), shift: false, clicks: 1))
    e.canvas.onMouse?(.up(CGPoint(x: 100, y: 70)))
    guard case .ruler(_, _, "80 pt")? = e.editorDocument.annotations.last?.shape else { Issue.record(); return }
    // Holding 1 with another tool shows a temporary ruler; Return imprints it instead of cropping.
    e.currentTool = .arrow
    #expect(key(e, 18, "1") && e.showsRuler)
    #expect(key(e, 36))
    #expect(e.editorDocument.annotations.count == 2 && e.editorDocument.cropRect.width == 300)
}

@Test @MainActor func backdropToolAddsEditsAndRemoves() {
    let e = makeEditor()
    #expect(key(e, 40, "k") && e.currentTool == .backdrop)
    // Its options in the panel (folded to a tab in this 120 pt canvas: round 12).
    #expect(e.editorDocument.backdrop == .default && e.optionsPanel.content === e.backdropBar && e.optionsBar.isHidden)
    e.backdropBar.padding.setValueFromUser(100, final: false)      // preview only
    #expect(e.editorDocument.backdrop?.padding == 48)
    e.backdropBar.padding.setValueFromUser(100, final: true)
    #expect(e.editorDocument.backdrop?.padding == 100)
    #expect(e.exportImage()?.width == 400 + 200)                   // scale 1: 100 px each side
    e.backdropBar.remove.performPress()
    #expect(e.editorDocument.backdrop == nil && e.currentTool == .crop && e.backdropBar.isHidden)
    e.editorUndo(nil)
    #expect(e.editorDocument.backdrop?.padding == 100)
}

@Test @MainActor func rasterizeWithABackdropKeepsTheImageSize() {
    let e = makeEditor()
    e.currentTool = .rectangle
    drag(e, CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60))
    e.currentTool = .backdrop
    e.rasterize(nil)
    #expect(e.baseImage.width == 400 && e.baseImage.height == 300)
    #expect(e.editorDocument.backdrop != nil && e.exportImage()?.width == 400 + 96)
}
