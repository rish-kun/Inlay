import AppKit
import SnaplineUI
import Testing
import TestSupport
@testable import Editor

// The `make uxshots` screen: 1920×1050 pt with the menu bar and Dock taken out; Retina (scale 2).
private let main = CGRect(x: 0, y: 91, width: 1920, height: 959)
/// The title bar alone (Select & Crop, the starting tool, has no options bar).
private let chrome: CGFloat = 52

private func layout(_ px: (Int, Int), scale: CGFloat = 2, on visible: CGRect = main) -> EditorWindowSizing.Layout {
    EditorWindowSizing.layout(imageSize: CGSize(width: CGFloat(px.0) / scale, height: CGFloat(px.1) / scale),
                              chromeHeight: chrome, visibleFrame: visible)
}

@Test func smallCaptureGetsTheMinimumWindowAtFullSize() {
    let l = layout((320, 180))
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 760, y: 471, width: 400, height: 200))
}

@Test func shottrReferenceSizeHugsTheImageAt100Percent() {
    let l = layout((1686, 970))
    #expect(l.magnification == 1)
    // 843×485 pt image + 8 pt margins + 52 pt title bar.
    #expect(l.frame == CGRect(x: 531, y: 294, width: 859, height: 553))
}

@Test func largeCaptureScalesToFitTheScreenLessItsInset() {
    let l = layout((3600, 2200))
    // 959 − 2 × 12 inset − 52 bar − 16 margins = 867 pt for 1100 pt of image.
    #expect(abs(l.magnification - 867.0 / 1100) < 1e-9)
    #expect(l.frame == CGRect(x: 243, y: 103, width: 1435, height: 935))
}

@Test func tallCaptureIsLimitedByHeightAndKeepsTheMinimumWidth() {
    let l = layout((700, 2600))
    #expect(abs(l.magnification - 867.0 / 1300) < 1e-9)
    #expect(l.frame == CGRect(x: 760, y: 103, width: 400, height: 935))
}

@Test func wideCaptureShowsAt100PercentWithMinimumHeight() {
    let l = layout((2800, 260))
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 252, y: 471, width: 1416, height: 200))
}

@Test func imageThatFitsTheScreenOpensAt100PercentNotAtABudget() {
    // 3600×1800 px @2x on a 1920×1050 pt visible frame: a fixed 90% budget made this 95%.
    let tall = CGRect(x: 0, y: 30, width: 1920, height: 1050)
    let l = layout((3600, 1800), on: tall)
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 52, y: 71, width: 1816, height: 968))
}

@Test func fitsAt100PercentUpToTheInsetAndScalesOnePointPast() {
    // The inset main screen leaves 1896×935 pt: 1880×867 pt of image with margins and bar.
    let inset = main.insetBy(dx: EditorWindowSizing.screenInset, dy: EditorWindowSizing.screenInset)
    let exact = layout((1880, 867), scale: 1)
    #expect(exact.magnification == 1)
    #expect(exact.frame == CGRect(x: 12, y: 103, width: 1896, height: 935))
    let taller = layout((1880, 868), scale: 1)
    #expect(abs(taller.magnification - 867.0 / 868) < 1e-9)
    #expect(taller.frame.height == 935 && inset.contains(taller.frame))
    let wider = layout((1881, 867), scale: 1)
    #expect(abs(wider.magnification - 1880.0 / 1881) < 1e-9)
    #expect(wider.frame.width == 1896 && inset.contains(wider.frame))
}

@Test func secondScreenLeftOfMainKeepsTheWindowOnIt() {
    let left = CGRect(x: -1440, y: 0, width: 1440, height: 875)
    let l = layout((3600, 2200), on: left)
    #expect(abs(l.magnification - 783.0 / 1100) < 1e-9)
    #expect(l.frame == CGRect(x: -1369, y: 12, width: 1298, height: 851))
    #expect(left.contains(l.frame))
}

@Test func everyWindowIsOnScreenAndShowsTheWholeImage() {
    let screens = [main, CGRect(x: -1440, y: 0, width: 1440, height: 875), CGRect(x: 1920, y: -300, width: 1280, height: 777),
                   CGRect(x: 0, y: 0, width: 500, height: 200)]
    let sizes = [(320, 180), (1686, 970), (3600, 2200), (700, 2600), (2800, 260), (1, 1), (8000, 40), (40, 8000)]
    for screen in screens {
        for px in sizes {
            for scale in [1.0, 2.0] as [CGFloat] {
                let l = layout(px, scale: scale, on: screen)
                #expect(screen.contains(l.frame), "\(px) on \(screen)")
                #expect(l.magnification > 0 && l.magnification <= 1)
                // The image at its magnification fits inside the canvas.
                #expect(CGFloat(px.0) / scale * l.magnification <= l.frame.width + 0.01)
                #expect(CGFloat(px.1) / scale * l.magnification <= l.frame.height - chrome + 0.01)
                // A scaled-down image's window keeps clear of the screen edges (screens with room for it).
                if l.magnification < 1, screen.height > 2 * EditorWindowSizing.minSize.height { #expect(screen.insetBy(dx: 11.5, dy: 11.5).contains(l.frame), "\(px) on \(screen)") }
            }
        }
    }
}

@Test func toolbarDropsColourThenToolsThenSizeAndZoom() {
    // Readouts per level: all; size and zoom; zoom; none.
    let widths: [CGFloat] = [290, 140, 40, 0]
    func fit(_ available: CGFloat) -> (Int, Int) {
        let f = EditorToolbar.fit(available: available, itemWidth: 32, readoutWidths: widths, maxInline: 12)
        return (f.inline, f.readoutLevel)
    }
    #expect(fit(800) == (12, 0))   // 13 items × 32 = 416, plus every readout
    #expect(fit(706) == (12, 0))
    #expect(fit(705) == (12, 1))   // colour hidden, every tool still in the bar
    #expect(fit(556) == (12, 1))
    #expect(fit(555) == (11, 1))   // then tools move into the overflow
    #expect(fit(300) == (4, 1))
    #expect(fit(172) == (0, 1))    // only "…", with size and zoom
    #expect(fit(171) == (0, 2))    // only now does the size go
    #expect(fit(72) == (0, 2))
    #expect(fit(71) == (0, 3))
    #expect(fit(10) == (0, 3))
    // As the bar narrows, nothing ever comes back.
    var last = fit(900)
    for a in stride(from: 899, through: 0, by: -1) {
        let f = fit(CGFloat(a))
        #expect(f.0 <= last.0 && f.1 >= last.1, "\(a)")
        last = f
    }
}

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: noop, save: noop, saveAs: noop, pin: noop))
}

@Test @MainActor func narrowEditorMovesToolsIntoTheOverflowAndKeepsSizeAndZoom() {
    let e = makeEditor()
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 1686, height: 970), zoom: 1)
    e.topBar.fit(width: 1435)
    #expect(e.topBar.inlineCount == EditorToolbar.maxInline && e.topBar.readoutLevel == 0)
    #expect(e.topBar.overflowCount == EditorToolbar.entries.count - EditorToolbar.maxInline)
    e.topBar.fit(width: 859)                    // hugging Shottr's reference capture: still everything
    #expect(e.topBar.inlineCount == EditorToolbar.maxInline && e.topBar.readoutLevel == 0)
    e.topBar.fit(width: 640)                   // colour gone, size and zoom kept, some tools
    #expect(e.topBar.readoutLevel == 1 && e.topBar.inlineCount > 3 && e.topBar.inlineCount < EditorToolbar.maxInline)
    let minimum = e.topBar.minimumWidth
    #expect(minimum >= EditorWindowSizing.minSize.width && minimum < 460)
    e.topBar.fit(width: minimum)                // the minimum window: "…" and both readouts
    #expect(e.topBar.readoutLevel == 1 && e.topBar.inlineCount == 0)
    #expect(e.topBar.overflowCount == EditorToolbar.entries.count)
    #expect(e.topBar.tools.items.count == 1)
    e.topBar.fit(width: minimum + 3 * SLTheme.toolbarItemWidth)
    #expect(e.topBar.readoutLevel == 1 && e.topBar.inlineCount == 3)
}

@Test @MainActor func viewportKeepsItsTopLeftWhenItShrinks() {
    let clip = CenteringClipView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
    clip.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))   // not flipped, like the canvas
    clip.scroll(to: CGPoint(x: 0, y: 600))     // the image's top-left corner in view
    clip.setFrameSize(NSSize(width: 300, height: 352))   // narrower, and an options bar showing
    #expect(clip.bounds.minX == 0 && clip.bounds.maxY == 1000)
    clip.scroll(to: CGPoint(x: 200, y: 300))   // somewhere in the middle
    clip.setFrameSize(NSSize(width: 500, height: 450))
    #expect(clip.bounds.minX == 200 && clip.bounds.maxY == 652)
    clip.setFrameSize(NSSize(width: 1200, height: 1100))   // larger than the image: centred
    #expect(clip.bounds.midX == 500 && clip.bounds.midY == 500)
}

@Test @MainActor func overflowedToolLightsUpMoreAndInlineToolsStillWork() {
    let e = makeEditor()
    e.topBar.fit(width: 600)
    e.currentTool = .magnifier                 // M, from the keyboard or the overflow menu
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount)
    e.topBar.tools.press(at: 1)
    #expect(e.currentTool == .arrow && e.topBar.tools.selectedIndex == 1)
    e.topBar.tools.press(at: e.topBar.inlineCount)   // "…" opens the menu; the selection stays on the tool
    #expect(e.currentTool == .arrow && e.topBar.tools.selectedIndex == 1)
    e.topBar.fit(width: 1435)
    e.currentTool = .blur                       // the last inline tool
    #expect(e.topBar.tools.selectedIndex == EditorToolbar.entries.firstIndex(of: .tool(.blur)))
    #expect(e.topBar.tools.selectedIndex == EditorToolbar.maxInline - 1)
    e.currentTool = .counter                    // always in the overflow
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount)
}
