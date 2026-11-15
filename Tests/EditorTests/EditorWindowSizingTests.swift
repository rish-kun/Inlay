import AppKit
import Testing
import TestSupport
@testable import Editor

// The `make uxshots` screen: 1920×1050 pt with the menu bar and Dock taken out; Retina (scale 2).
private let main = CGRect(x: 0, y: 91, width: 1920, height: 959)
/// The title bar alone (Select & Crop, the starting tool, has no options bar).
private let chrome: CGFloat = 42

private func layout(_ px: (Int, Int), scale: CGFloat = 2, on visible: CGRect = main) -> EditorWindowSizing.Layout {
    EditorWindowSizing.layout(imageSize: CGSize(width: CGFloat(px.0) / scale, height: CGFloat(px.1) / scale),
                              chromeHeight: chrome, visibleFrame: visible)
}

@Test func smallCaptureGetsTheMinimumWindowAtFullSize() {
    let l = layout((320, 180))
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 660, y: 451, width: 600, height: 240))
}

@Test func shottrReferenceSizeHugsTheImageAt100Percent() {
    let l = layout((1686, 970))
    #expect(l.magnification == 1)
    // 843×485 pt image + 8 pt margins + 42 pt title bar.
    #expect(l.frame == CGRect(x: 531, y: 299, width: 859, height: 543))
}

@Test func largeCaptureScalesToFitNinetyPercentOfTheScreen() {
    let l = layout((3600, 2200))
    #expect(abs(l.magnification - 805.0 / 1100) < 1e-9)
    #expect(l.frame == CGRect(x: 293, y: 139, width: 1334, height: 863))
}

@Test func tallCaptureIsLimitedByHeightAndKeepsTheMinimumWidth() {
    let l = layout((700, 2600))
    #expect(abs(l.magnification - 805.0 / 1300) < 1e-9)
    #expect(l.frame == CGRect(x: 660, y: 139, width: 600, height: 863))
}

@Test func wideCaptureShowsAt100PercentWithMinimumHeight() {
    let l = layout((2800, 260))
    #expect(l.magnification == 1)
    #expect(l.frame == CGRect(x: 252, y: 451, width: 1416, height: 240))
}

@Test func secondScreenLeftOfMainKeepsTheWindowOnIt() {
    let left = CGRect(x: -1440, y: 0, width: 1440, height: 875)
    let l = layout((3600, 2200), on: left)
    #expect(abs(l.magnification - 729.0 / 1100) < 1e-9)
    #expect(l.frame == CGRect(x: -1325, y: 44, width: 1209, height: 787))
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
                guard screen.width >= 600 else { continue }
                // The image at its magnification fits inside the canvas.
                #expect(CGFloat(px.0) / scale * l.magnification <= l.frame.width + 0.01)
                #expect(CGFloat(px.1) / scale * l.magnification <= l.frame.height - chrome + 0.01)
            }
        }
    }
}

@Test func toolbarDropsReadoutsBeforeTools() {
    let widths: [CGFloat] = [290, 230, 120, 0]
    func fit(_ available: CGFloat) -> (Int, Int) {
        let f = EditorToolbar.fit(available: available, itemWidth: 31, readoutWidths: widths, maxInline: 12)
        return (f.inline, f.readoutLevel)
    }
    #expect(fit(800) == (12, 0))   // 13 items × 31 = 403, plus every readout
    #expect(fit(650) == (12, 1))   // zoom hidden
    #expect(fit(530) == (12, 2))   // size hidden too
    #expect(fit(450) == (12, 3))   // no readouts, all tools
    #expect(fit(300) == (8, 3))    // tools move into the overflow
    #expect(fit(10) == (0, 3))
}

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: EditorActions(copy: noop, save: noop, saveAs: noop, pin: noop))
}

@Test @MainActor func narrowEditorMovesToolsIntoTheOverflow() {
    let e = makeEditor()
    e.topBar.fit(width: 1334)
    #expect(e.topBar.inlineCount == EditorToolbar.maxInline && e.topBar.readoutLevel == 0)
    #expect(e.topBar.overflowCount == EditorToolbar.entries.count - EditorToolbar.maxInline)
    e.topBar.fit(width: 640)
    #expect(e.topBar.readoutLevel == 3 && e.topBar.inlineCount == EditorToolbar.maxInline)
    e.topBar.fit(width: 600)                    // the minimum window
    #expect(e.topBar.inlineCount == 9 && e.topBar.overflowCount == 7)
    #expect(e.topBar.tools.items.count == 10)   // nine tools and "…"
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
    e.topBar.fit(width: 1334)
    e.currentTool = .line
    #expect(e.topBar.tools.selectedIndex == EditorToolbar.entries.firstIndex(of: .tool(.line)))
    e.currentTool = .counter                    // always in the overflow
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount)
}
