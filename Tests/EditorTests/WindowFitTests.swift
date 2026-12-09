import AppKit
import Annotations
import SnaplineUI
import Testing
import TestSupport
@testable import Editor

// Round 15: a wide window's toolbar shows more tools (all of them, and no "…", when they fit),
// and the window follows the document's size as the canvas grows, shrinks, is cropped or framed.

/// The `make uxshots` screen: 1920×1050 pt with the menu bar and Dock taken out.
private let main = CGRect(x: 0, y: 91, width: 1920, height: 959)
private let chrome: CGFloat = 52

// MARK: - Toolbar

@Test func wideBarShowsMoreToolsOneByOneAndDropsTheMoreButton() {
    let widths: [CGFloat] = [290, 140, 56, 44]
    let total = EditorToolbar.entries.count
    func fit(_ w: CGFloat) -> EditorToolbar.Fit {
        EditorToolbar.fit(width: w, readoutWidths: widths, maxInline: 9, minInline: 4, total: total)
    }
    let regular = EditorToolbar.Metrics.regular
    func need(_ n: Int, _ level: Int = 0) -> CGFloat { EditorToolbar.requiredWidth(inline: n, metrics: regular, readout: widths[level]) }
    // Every entry inline: no slot is kept for a "…".
    #expect(need(total) == regular.fixedWidth + CGFloat(total) * regular.pitch + widths[0])
    #expect(need(total - 1) == regular.fixedWidth + CGFloat(total) * regular.pitch + widths[0])
    #expect(fit(5000) == .init(inline: total, readoutLevel: 0, metrics: regular))
    #expect(fit(need(total)) == .init(inline: total, readoutLevel: 0, metrics: regular))
    // A point less: the last entry moves out, and the "…" takes its slot (the same room), so one more goes.
    #expect(fit(need(total) - 1) == .init(inline: total - 2, readoutLevel: 0, metrics: regular))
    // One by one, in order, every readout kept; readouts come first, so a tenth tool never shows
    // while the colour readout is hidden.
    #expect(fit(need(12)) == .init(inline: 12, readoutLevel: 0, metrics: regular))
    #expect(fit(need(10) - 1) == .init(inline: 9, readoutLevel: 0, metrics: regular))
    #expect(fit(need(9) - 1) == .init(inline: 9, readoutLevel: 1, metrics: regular))
    // The entries shown are always a prefix of `entries` past the core.
    #expect(EditorToolbar.inlineEntries(12) == Array(EditorToolbar.entries.prefix(12)))
    #expect(EditorToolbar.inlineEntries(total) == EditorToolbar.entries)
}

@MainActor private func makeEditor(width: Int = 400, height: Int = 300) -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: width, height: height, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

@Test @MainActor func veryWideToolbarShowsEveryToolAndNoMoreButton() {
    let e = makeEditor()
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 1686, height: 970), zoom: 1)
    e.topBar.fit(width: 1900)
    let total = EditorToolbar.entries.count
    #expect(e.topBar.inlineCount == total && !e.topBar.showsMore && e.topBar.overflowCount == 0)
    #expect(e.topBar.tools.items.count == total && !e.topBar.tools.items.contains { $0.icon == .more })
    // Every tool lights its own segment; there is no "…" to light.
    e.currentTool = .counter
    #expect(e.topBar.tools.selectedIndex == EditorToolbar.entries.firstIndex(of: .tool(.counter)))
    #expect(e.topBar.tools.items[e.topBar.tools.selectedIndex!].icon == .counter && !e.topBar.tools.items.contains { $0.showsChevron })
    // VoiceOver: one radio button per tool, none of them "More Tools".
    let children = e.topBar.tools.accessibilityChildren() as? [NSAccessibilityElement] ?? []
    #expect(children.count == total && !children.contains { $0.accessibilityLabel()?.hasPrefix("More Tools") == true })
    // Narrowed: the "…" comes back and lights up for the overflowed tool.
    e.topBar.fit(width: 995)
    #expect(e.topBar.showsMore && e.topBar.inlineCount > EditorToolbar.maxInline && e.topBar.inlineCount < total)
    #expect(e.topBar.readoutLevel == 0 && e.topBar.tools.items.last?.icon == .counter || e.topBar.inlineEntries.contains(.tool(.counter)))
    e.topBar.fit(width: 900)
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount && e.topBar.tools.items.last?.icon == .counter)
}

@Test @MainActor func theUsersWindowOf995PointsShowsMoreThanNineTools() {
    // The user's report: at ~995 pt the bar showed nine tools and "…", then a wide gap.
    let e = makeEditor()
    e.topBar.setInfo(color: RGBAColor(r: 1, g: 1, b: 1, a: 1), hex: "#FFFFFF", size: CGSize(width: 1940, height: 1180), zoom: 0.5)
    e.topBar.fit(width: 995)
    #expect(e.topBar.inlineCount >= 11 && e.topBar.readoutLevel == 0, "\(e.topBar.inlineCount)")
}

// MARK: - Re-fit maths

/// Shottr's reference capture's window: 843×485 pt at 100%, 8 pt margins, under the 52 pt bar.
private let reference = CGRect(x: 531, y: 294, width: 859, height: 553)
/// That canvas's top-left on screen.
private let referenceTopLeft = CGPoint(x: 539, y: 787)

@Test func canvasGrownLeftGrowsTheWindowLeftAndKeepsTheImagePut() {
    let l = EditorWindowSizing.refit(canvasSize: CGSize(width: 873, height: 485), canvasTopLeft: CGPoint(x: 509, y: 787), currentZoom: 1,
                                     frame: reference, chromeHeight: chrome, visibleFrame: main)
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 501, y: 294, width: 889, height: 553))
    // The image's left edge (30 pt into the canvas) stays at 539.
    #expect(l.frame.minX + 8 + 30 == 539)
}

@Test func canvasGrownDownGrowsTheWindowDownKeepingItsTop() {
    let l = EditorWindowSizing.refit(canvasSize: CGSize(width: 843, height: 525), canvasTopLeft: referenceTopLeft, currentZoom: 1,
                                     frame: reference, chromeHeight: chrome, visibleFrame: main)
    #expect(l.frame == CGRect(x: 531, y: 254, width: 859, height: 593))
    #expect(l.frame.maxY == reference.maxY)
}

@Test func aWindowAtTheScreenEdgeIsPulledBackOnScreen() {
    // Hugging the screen's left inset, the canvas grows 100 pt left: the window can't follow it off
    // the screen, so it grows right instead, an inset from the edge.
    let atEdge = CGRect(x: 12, y: 294, width: 859, height: 553)
    let l = EditorWindowSizing.refit(canvasSize: CGSize(width: 943, height: 485), canvasTopLeft: CGPoint(x: -80, y: 787), currentZoom: 1,
                                     frame: atEdge, chromeHeight: chrome, visibleFrame: main)
    #expect(l.frame == CGRect(x: 12, y: 294, width: 959, height: 553))
    // A window the user left touching an edge, whose size doesn't change, isn't nudged.
    let touching = CGRect(x: 0, y: 294, width: 859, height: 553)
    let same = EditorWindowSizing.refit(canvasSize: CGSize(width: 843, height: 485), canvasTopLeft: CGPoint(x: 8, y: 787), currentZoom: 1,
                                        frame: touching, chromeHeight: chrome, visibleFrame: main)
    #expect(same.frame == touching)
}

@Test func aCanvasTooBigFor100PercentScalesToFitAndRecentres() {
    let l = EditorWindowSizing.refit(canvasSize: CGSize(width: 1800, height: 1100), canvasTopLeft: referenceTopLeft, currentZoom: 1,
                                     frame: CGRect(x: 243, y: 103, width: 1435, height: 935), chromeHeight: chrome, visibleFrame: main)
    #expect(abs(l.magnification - 867.0 / 1100) < 1e-9)
    // As the editor would open on it: centred where the window was.
    #expect(l.frame == CGRect(x: 243, y: 103, width: 1435, height: 935))
    #expect(main.contains(l.frame))
}

@Test func theUsersZoomIsKept() {
    let l = EditorWindowSizing.refit(canvasSize: CGSize(width: 400, height: 300), canvasTopLeft: CGPoint(x: 100, y: 800), currentZoom: 2, zoom: 2,
                                     frame: CGRect(x: 92, y: 300, width: 600, height: 500), chromeHeight: chrome, visibleFrame: main)
    #expect(l.magnification == 2 && l.frame == CGRect(x: 92, y: 192, width: 816, height: 668))
}

// MARK: - The real editor's window

/// An editor whose window shows its 400×300 px image at 100%, hugging it, ordered in but
/// transparent (no animation then).
@MainActor private func shownEditor() -> EditorWindowController {
    let e = makeEditor()
    let window = e.window!
    let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
    window.alphaValue = 0
    window.setFrame(CGRect(x: visible.midX - 300, y: visible.midY - 184, width: max(window.minSize.width, 416), height: 368), display: false)
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    e.scrollView.magnification = 1
    e.fittedCanvasSize = e.canvas.bounds.size
    return e
}

/// Image pixel (0, 0) on screen.
@MainActor private func imageOnScreen(_ e: EditorWindowController) -> CGPoint {
    e.window!.contentView?.layoutSubtreeIfNeeded()
    return e.window!.convertPoint(toScreen: e.canvas.convert(e.canvas.viewPoint(fromImage: .zero), to: nil))
}

@MainActor private func drag(_ e: EditorWindowController, _ a: CGPoint, _ b: CGPoint) {
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b, command: true))
}

@Test @MainActor func drawingPastTheImageRefitsTheWindowAtMouseUpAndTheImageStaysPut() {
    let e = shownEditor()
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    let before = window.frame, image = imageOnScreen(e)
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(CGPoint(x: -120, y: 40), shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(CGPoint(x: -20, y: 380), shift: false))
    #expect(window.frame == before)                       // mid-drag: the window waits
    e.canvas.onMouse?(.up(CGPoint(x: -20, y: 380), command: true))
    let canvas = e.canvas.bounds.size
    #expect(canvas.width > 500 && canvas.height > 380)
    // The window hugs the grown canvas, grown left and down; the image hasn't moved on screen.
    #expect(window.frame.width == canvas.width + 16 && window.frame.height == canvas.height + 16 + chrome, "\(window.frame) \(canvas)")
    #expect(window.frame.minX < before.minX && window.frame.maxY == before.maxY)
    let after = imageOnScreen(e)
    #expect(abs(after.x - image.x) <= 1 && abs(after.y - image.y) <= 1, "\(image) → \(after)")
    // Undo: back to the image's own size, and where it was.
    e.editorUndo(nil)
    #expect(window.frame.size == before.size)
    let back = imageOnScreen(e)
    #expect(abs(back.x - image.x) <= 1 && abs(back.y - image.y) <= 1, "\(image) → \(back)")
}

@Test @MainActor func cropAndResetCropRefitTheWindow() {
    let e = shownEditor()
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    let before = window.frame
    e.setPendingCrop(CGRect(x: 0, y: 0, width: 200, height: 250))
    e.commitCrop()
    #expect(window.frame.height == 250 + 16 + chrome && window.frame.width == max(window.minSize.width, e.topBar.compactWidth))
    e.resetCrop(nil)
    #expect(window.frame.size == before.size)
}

@Test @MainActor func aWindowSizedByHandStaysUntilFitOr100Percent() {
    let e = shownEditor()
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    e.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
    window.setFrame(CGRect(x: window.frame.minX, y: window.frame.minY, width: 700, height: 500), display: false)
    let sized = window.frame
    e.currentTool = .rectangle
    drag(e, CGPoint(x: -120, y: 40), CGPoint(x: -20, y: 100))
    #expect(window.frame == sized)                       // the user's size holds
    e.editorUndo(nil)
    e.zoomToFit(NSMenuItem())                            // ⌘1: the window follows the document again
    drag(e, CGPoint(x: -120, y: 40), CGPoint(x: -20, y: 100))
    #expect(window.frame != sized && window.frame.width == e.canvas.bounds.width * e.scrollView.magnification + 16)
}

@Test @MainActor func aBackdropRefitsTheWholeWindowAndRemovingItRefitsBack() {
    let e = shownEditor()
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    let before = window.frame
    e.currentTool = .backdrop
    #expect(window.frame.width == e.canvas.bounds.width + 16 && window.frame.height > before.height)
    e.backdropBar.remove.performPress()
    #expect(window.frame.size == before.size)
}
