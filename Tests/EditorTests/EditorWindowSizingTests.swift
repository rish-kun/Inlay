import AppKit
import Annotations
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
    // The 52 pt title bar over the 120 pt minimum canvas: 15 pt above and below the 90 pt image.
    #expect(l.frame == CGRect(x: 760, y: 485, width: 400, height: 172))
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
    #expect(l.frame == CGRect(x: 252, y: 472, width: 1416, height: 198))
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

@Test func toolbarDropsColourThenToolsThenTightensThenRulerThenSize() {
    // Readouts per level: all; size and zoom; zoom over a compact size; zoom.
    let widths: [CGFloat] = [290, 140, 56, 44]
    func fit(_ w: CGFloat) -> EditorToolbar.Fit {
        EditorToolbar.fit(width: w, readoutWidths: widths, maxInline: 9, minInline: 4)
    }
    let regular = EditorToolbar.Metrics.regular, compact = EditorToolbar.Metrics.compact
    func need(_ n: Int, _ m: EditorToolbar.Metrics, _ level: Int) -> CGFloat {
        EditorToolbar.requiredWidth(inline: n, metrics: m, readout: widths[level])
    }
    #expect(fit(2000) == .init(inline: 9, readoutLevel: 0, metrics: regular))
    #expect(fit(need(9, regular, 0)) == .init(inline: 9, readoutLevel: 0, metrics: regular))
    #expect(fit(need(9, regular, 0) - 1) == .init(inline: 9, readoutLevel: 1, metrics: regular))   // colour gone first
    #expect(fit(need(5, regular, 1)) == .init(inline: 5, readoutLevel: 1, metrics: regular))       // tools down to five
    #expect(fit(need(5, regular, 1) - 1) == .init(inline: 5, readoutLevel: 1, metrics: compact))   // then the bar tightens
    #expect(fit(need(5, compact, 1) - 1) == .init(inline: 4, readoutLevel: 1, metrics: compact))   // then Ruler goes
    #expect(fit(need(4, compact, 1) - 1) == .init(inline: 4, readoutLevel: 2, metrics: compact))   // only then the size folds under the zoom
    #expect(fit(need(4, compact, 2) - 1) == .init(inline: 4, readoutLevel: 3, metrics: compact))   // and last goes
    #expect(fit(10) == .init(inline: 4, readoutLevel: 3, metrics: compact))   // narrower than the window allows
    // Every step needs less room than the one before, so nothing comes back as the bar narrows.
    var last = fit(2000)
    for w in stride(from: 1999, through: 0, by: -1) {
        let f = fit(CGFloat(w))
        #expect(f.inline <= last.inline && f.readoutLevel >= last.readoutLevel && f.metrics.pitch <= last.metrics.pitch, "\(w)")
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
    #expect(e.topBar.readoutLevel == 1 && e.topBar.inlineCount > EditorToolbar.minInline && e.topBar.inlineCount < EditorToolbar.maxInline)
    #expect(e.topBar.metrics == .regular)
    let minimum = e.topBar.minimumWidth
    #expect(minimum >= 420 && minimum <= 448)
    e.topBar.fit(width: minimum)                // the minimum window: the four core tools, "…", and the size under the zoom, tightened
    #expect(e.topBar.readoutLevel == 2 && e.topBar.inlineCount == EditorToolbar.minInline && e.topBar.metrics == .compact)
    #expect(e.topBar.inlineEntries == [.tool(.crop), .tool(.arrow), .tool(.text), .tool(.rectangle)])
    #expect(e.topBar.zoomInfo.isHidden == false && e.topBar.sizeInfo.isHidden && e.topBar.colorInfo.isHidden)
    #expect(e.topBar.zoomInfo.value == "100%" && e.topBar.zoomInfo.caption == "1686×970")
    #expect(e.topBar.overflowCount == EditorToolbar.entries.count - EditorToolbar.minInline)
    #expect(e.topBar.tools.items.count == EditorToolbar.minInline + 1)
    #expect(e.topBar.tools.itemWidth == 29 && e.topBar.actions.itemWidth == 29)
    e.topBar.fit(width: 640)                    // wider: the size has its own readout again
    #expect(e.topBar.zoomInfo.caption == "Zoom" && !e.topBar.sizeInfo.isHidden)
    e.topBar.fit(width: 859)                    // wide again: Shottr's pitch
    #expect(e.topBar.tools.itemWidth == SLTheme.toolbarItemWidth && e.topBar.metrics == .regular)
}

@Test @MainActor func rulerMovesToTheOverflowBeforeTheSizeReadoutGoes() {
    let e = makeEditor()
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 320, height: 180), zoom: 1)
    var sawRulerOutWithSize = false
    for w in stride(from: 700, through: Int(e.topBar.minimumWidth), by: -1) {
        e.topBar.fit(width: CGFloat(w))
        let rulerInline = e.topBar.inlineEntries.contains(.tool(.ruler))
        if !rulerInline, e.topBar.readoutLevel == 1 { sawRulerOutWithSize = true }
        if e.topBar.readoutLevel >= 2 { #expect(!rulerInline, "\(w)") }   // the size never folds while Ruler is still in the bar
    }
    #expect(sawRulerOutWithSize)
    e.currentTool = .ruler                      // from the keyboard: the "…" shows it
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount && e.topBar.tools.items.last?.icon == .ruler)
    e.currentTool = .rectangle                  // still inline, fourth
    #expect(e.topBar.tools.selectedIndex == 3)
}

@Test func coreToolsAreAmongTheOnesThatNeverLeaveTheBar() {
    #expect(EditorToolbar.inlineEntries(EditorToolbar.minInline) == [.tool(.crop), .tool(.arrow), .tool(.text), .tool(.rectangle)])
    // Above the core, the bar shows Shottr's order, Ruler fifth.
    #expect(EditorToolbar.inlineEntries(5) == Array(EditorToolbar.entries.prefix(5)))
    #expect(EditorToolbar.inlineEntries(5)[3] == .tool(.ruler))
    #expect(EditorToolbar.minInline < EditorToolbar.maxInline)
}

@Test @MainActor func minimumWidthNeverChangesWithTheZoom() {
    let e = makeEditor()
    let window = e.window!
    let minimum = window.minSize.width
    #expect(minimum == max(EditorWindowSizing.minSize.width, e.topBar.minimumWidth))
    // Pinching from 10% to 1600%, and cropping: the minimum, and the layout at it, hold still.
    e.topBar.fit(width: minimum)
    let layout = (e.topBar.inlineCount, e.topBar.readoutLevel)
    for (zoom, size) in [(0.1, CGSize(width: 320, height: 180)), (1, CGSize(width: 320, height: 180)), (9.99, CGSize(width: 320, height: 180)),
                         (16, CGSize(width: 320, height: 180)), (1, CGSize(width: 120, height: 80))] as [(CGFloat, CGSize)] {
        e.topBar.setInfo(color: nil, hex: nil, size: size, zoom: zoom)
        #expect(window.minSize.width == minimum && e.topBar.minimumWidth == minimum)
        #expect((e.topBar.inlineCount, e.topBar.readoutLevel) == layout, "\(zoom)")
    }
    // The widest zoom text fits the slot the minimum keeps for it.
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 320, height: 180), zoom: 16)
    #expect(e.topBar.zoomInfo.value == "1600%")
    #expect(EditorToolbar.requiredWidth(inline: EditorToolbar.minInline, metrics: .compact,
                                        readout: e.topBar.zoomInfo.intrinsicContentSize.width) <= minimum)
}

@Test @MainActor func moreButtonShowsTheActiveOverflowTool() {
    let e = makeEditor()
    e.topBar.fit(width: 600)
    let more = { e.topBar.tools.items[e.topBar.inlineCount] }
    #expect(more().icon == .more && !more().showsChevron)
    e.currentTool = .counter                    // always in the overflow
    #expect(more().icon == .counter && more().showsChevron && more().toolTip.contains("Counter"))
    #expect(e.topBar.tools.selectedIndex == e.topBar.inlineCount)
    e.currentTool = .arrow                      // back to an inline tool: "…" again
    #expect(more().icon == .more && !more().showsChevron)
    e.currentTool = .magnifier
    e.topBar.fit(width: 1435)                   // re-fitting keeps showing it
    #expect(more().icon == .magnifier && more().showsChevron)
}

/// The inset visible frame's height on the `make uxshots` screen: the tallest a grown window gets.
private let maxHeight = main.height - 2 * EditorWindowSizing.screenInset

private func grow(base: CGFloat, image: CGFloat, bar: CGFloat, userSized: Bool = false) -> CGFloat {
    EditorWindowSizing.barGrowth(baseHeight: base, imageHeight: image, barHeight: bar, titleHeight: chrome, maxHeight: maxHeight, userSized: userSized)
}

@Test func windowGrowsByWhatTheBarTakesWithinTheScreen() {
    // Shottr's reference capture hugging its 553 pt window: the 48 pt options bar adds 48 pt,
    // the 92 pt backdrop bar 92, and no bar nothing.
    #expect(grow(base: 553, image: 485, bar: 48) == 48)
    #expect(grow(base: 553, image: 485, bar: 92) == 92)
    #expect(grow(base: 553, image: 485, bar: 0) == 0)
    // A small capture in a window with room to spare grows only by what it lacks.
    #expect(grow(base: 200, image: 90, bar: 48) == 6)
    #expect(grow(base: 200, image: 40, bar: 48) == 0)
    // The large capture, fitted to the inset screen, doesn't grow into the inset; it scrolls.
    #expect(grow(base: 935, image: 867, bar: 48) == 0)
    // A tall window part-way: grows only as far as the inset allows.
    #expect(grow(base: 900, image: 832, bar: 48) == 35)
}

@Test func windowDoesNotGrowForAnImageTheUserZoomedOrSizedPastIt() {
    // Shottr's reference capture zoomed to 250% (1212 pt tall) in its 553 pt window: no growth.
    #expect(grow(base: 553, image: 1212.5, bar: 48, userSized: true) == 0)
    #expect(grow(base: 553, image: 1212.5, bar: 92, userSized: true) == 0)
    // Sized by hand to 400 pt, which the 485 pt image overflows: no growth either.
    #expect(grow(base: 400, image: 485, bar: 48, userSized: true) == 0)
    // Sized by hand taller than the image needs: grows only by what the bar leaves it short.
    #expect(grow(base: 580, image: 485, bar: 48, userSized: true) == 21)
    #expect(grow(base: 700, image: 485, bar: 48, userSized: true) == 0)
    // Zoomed out: the image fits with room to spare, so nothing.
    #expect(grow(base: 553, image: 300, bar: 48, userSized: true) == 0)
    // The editor's own change (a backdrop's padding) that outgrows the window does grow it.
    #expect(grow(base: 200, image: 186, bar: 92) == 146)
}

@Test func switchingBarsGivesBackTheSurplus() {
    // Heights measured from the window's height before any bar growth, as the editor does:
    // options (48) → backdrop (92) → options → none, for Shottr's reference capture.
    let base: CGFloat = 553
    var height = base
    for (bar, expected) in [(48, 601), (92, 645), (48, 601), (0, 553)] as [(CGFloat, CGFloat)] {
        height = base + grow(base: base, image: 485, bar: bar)
        #expect(height == expected, "bar \(bar)")
    }
}

@Test func backdropZoomShowsTheFramedImageWholeAtUpTo100Percent() {
    // A small capture with a backdrop (256×186 pt) in the narrowest window: 100%, not enlarged.
    #expect(EditorWindowSizing.zoomToShow(CGSize(width: 256, height: 186), width: 443, maxHeight: maxHeight, chromeHeight: 52 + 128) == 1)
    // Shottr's reference with a backdrop (939×581 pt) in its 859 pt window: as wide as fits, margins kept.
    #expect(EditorWindowSizing.zoomToShow(CGSize(width: 939, height: 581), width: 859, maxHeight: maxHeight, chromeHeight: 52 + 92) == 843.0 / 939)
    // A tall framed image: as tall as the screen's inset allows.
    #expect(EditorWindowSizing.zoomToShow(CGSize(width: 400, height: 2000), width: 859, maxHeight: maxHeight, chromeHeight: 52 + 92)
            == (maxHeight - 52 - 92 - 16) / 2000)
}

@Test func grownWindowKeepsItsTopEdgeOrMovesUpAtTheScreenBottom() {
    let frame = CGRect(x: 531, y: 294, width: 859, height: 553)
    let grown = EditorWindowSizing.resized(frame, toHeight: 601, in: main)
    #expect(grown.maxY == frame.maxY && grown.height == 601 && main.contains(grown))
    let low = CGRect(x: 100, y: 100, width: 600, height: 500)
    let up = EditorWindowSizing.resized(low, toHeight: 548, in: main)
    #expect(up.minY == main.minY && up.height == 548 && main.contains(up))
}

@Test func backdropGroupsFlowOntoRows() {
    #expect(BackdropBar.flow([100, 100, 100], spacing: 10, available: 320) == [0, 0, 0])
    #expect(BackdropBar.flow([100, 100, 100], spacing: 10, available: 319) == [0, 0, 1])
    #expect(BackdropBar.flow([400, 50, 50], spacing: 10, available: 300) == [0, 1, 1])   // too wide for any row: its own
    #expect(BackdropBar.height(rows: 2) == 92 && BackdropBar.height(rows: 3) == 128)
}

@Test func balancedFlowEvensOutTheRows() {
    // Greedy leaves one stray group on the second row; balanced splits three and three.
    let six: [CGFloat] = [100, 100, 100, 100, 100, 100]
    #expect(BackdropBar.flow(six, spacing: 10, available: 600) == [0, 0, 0, 0, 0, 1])
    #expect(BackdropBar.balancedFlow(six, spacing: 10, available: 600) == [0, 0, 0, 1, 1, 1])
    // As few rows as greedy: one row when everything fits, and an over-wide item still gets its own.
    #expect(BackdropBar.balancedFlow(six, spacing: 10, available: 650) == [0, 0, 0, 0, 0, 0])
    #expect(BackdropBar.balancedFlow([400, 50, 50], spacing: 10, available: 300) == [0, 1, 1])
    let widths: [CGFloat] = [145, 144, 128, 144, 177, 203]
    for available in stride(from: CGFloat(120), through: 900, by: 13) {
        let greedy = BackdropBar.flow(widths, spacing: 16, available: available)
        let balanced = BackdropBar.balancedFlow(widths, spacing: 16, available: available)
        #expect(balanced.last == greedy.last, "\(available)")
        #expect(balanced == balanced.sorted(), "\(available)")
    }
}

@Test @MainActor func backdropBarNeverClipsDownToTheMinimumWidth() {
    let e = makeEditor()
    let bar = BackdropBar()
    for width in stride(from: 1600, through: e.window!.minSize.width, by: -7) {
        bar.fit(width: width)
        bar.frame = CGRect(x: 0, y: 0, width: width, height: bar.barHeight)
        bar.layout()
        for v in bar.subviews where !v.isHidden && !(v is SLSeparator) {
            #expect(v.frame.minX >= BackdropBar.horizontalInset - 0.5 && v.frame.maxX <= width - BackdropBar.horizontalInset + 0.5, "\(width)")
            #expect(v.frame.minY >= 0 && v.frame.maxY <= bar.barHeight, "\(width)")
        }
    }
    func allSlidersShow() -> Bool {
        [bar.padding, bar.shadowSlider, bar.inset, bar.outer, bar.inner].allSatisfy { !$0.isHidden } && bar.sliderPicker.isHidden
    }
    bar.fit(width: 1435)                       // the large capture's window: Shottr's two rows, every slider labelled
    #expect(bar.rows == 2 && !bar.collapsed && allSlidersShow())
    bar.fit(width: 859)                        // Shottr's reference: the sliders and the labelled aspect wrap onto a third row
    #expect(bar.rows == 3 && !bar.collapsed && allSlidersShow() && !bar.aspect.isHidden)
    #expect(bar.subviews.contains { ($0 as? SLLabel)?.text == "Aspect" && !$0.isHidden })
    #expect(bar.valueLabels.allSatisfy { !$0.isHidden })
    // Never a fourth row: where the fill controls wrap, the sliders collapse instead, and stay
    // collapsed all the way down.
    var collapsesBelow: CGFloat?
    for width in stride(from: 1600, through: e.window!.minSize.width, by: -1) {
        bar.fit(width: width)
        #expect(bar.rows <= BackdropBar.maxRows, "\(width)")
        if bar.collapsed, collapsesBelow == nil { collapsesBelow = width + 1 }
        if collapsesBelow != nil { #expect(bar.collapsed, "\(width)") }
    }
    #expect(collapsesBelow.map { $0 > 650 && $0 < 859 } == true, "\(String(describing: collapsesBelow))")
    bar.fit(width: 600)                        // between 560 and 650: three rows, the picker
    #expect(bar.rows == 3 && bar.collapsed && !bar.sliderPicker.isHidden && !bar.padding.isHidden && bar.inner.isHidden)
    #expect(!bar.valueLabels[0].isHidden && bar.valueLabels[4].isHidden)   // the picked slider's value only
    bar.fit(width: e.window!.minSize.width)    // the narrowest window: three rows
    #expect(bar.rows == 3 && bar.collapsed)
    bar.sliderPicker.select(4, fromUser: true) // picking "Image corners" shows its slider and value instead
    #expect(bar.padding.isHidden && !bar.inner.isHidden && !bar.valueLabels[4].isHidden && bar.valueLabels[0].isHidden)
}

@Test @MainActor func backdropSlidersShowTheirValuesLiveWithoutReflowing() {
    let bar = BackdropBar()
    bar.configure(.default)
    #expect(bar.valueLabels.map(\.text) == ["48", "50%", "0", "0", "10"])
    bar.fit(width: 859)
    bar.frame = CGRect(x: 0, y: 0, width: 859, height: bar.barHeight)
    bar.layout()
    let frames = bar.subviews.map(\.frame)
    var previews: [Backdrop] = []
    bar.onChange = { b, final in if !final { previews.append(b) } }
    bar.padding.setValueFromUser(199.6, final: false)      // mid-drag: the value follows
    bar.shadowSlider.setValueFromUser(0.734, final: false)
    #expect(bar.valueLabels[0].text == "200" && bar.valueLabels[1].text == "73%" && previews.count == 2)
    bar.inner.setValueFromUser(40, final: true)            // released
    #expect(bar.valueLabels[4].text == "40" && bar.backdrop.innerRadius == 40)
    // The widest values take the room kept for them: nothing moves.
    #expect(!bar.fit(width: 859, force: true))
    bar.layout()
    #expect(bar.subviews.map(\.frame) == frames)
    for v in bar.valueLabels { #expect(v.frame.width >= v.intrinsicContentSize.width) }
    bar.configure(.default)                                // undo: back to the document's values
    #expect(bar.valueLabels.map(\.text) == ["48", "50%", "0", "0", "10"])
}

@Test @MainActor func backdropValuesSitRightAfterTheirSlidersAndGroupsStandApart() {
    let bar = BackdropBar()
    bar.configure(.default)                                // short values: "0", "10"
    for width: CGFloat in [1435, 859] {
        bar.fit(width: width, force: true)
        bar.frame = CGRect(x: 0, y: 0, width: width, height: bar.barHeight)
        bar.layout()
        let sliders = [bar.padding, bar.shadowSlider, bar.inset, bar.outer, bar.inner]
        let labels = bar.subviews.compactMap { $0 as? SLLabel }.filter { BackdropBar.sliderTitles.contains($0.text) || $0.text == "Aspect" }
        for (s, v) in zip(sliders, bar.valueLabels) {
            #expect(v.alignment == .left && v.frame.minX - s.frame.maxX == BackdropBar.valueGap, "\(width)")
            // The next group on the same row starts clearly further from the value's text than
            // the 6 pt between a label and its slider.
            let textEnd = v.frame.minX + v.intrinsicContentSize.width
            if let next = labels.filter({ abs($0.frame.midY - v.frame.midY) < 1 && $0.frame.minX > v.frame.minX }).min(by: { $0.frame.minX < $1.frame.minX }) {
                #expect(next.frame.minX - textEnd >= 3 * 6, "\(width) \(next.text)")
            }
        }
    }
}

// Round 9: wrapped slider rows share columns: each row's sliders and values line up with the row above.
@Test @MainActor func backdropSliderRowsShareColumns() {
    let e = makeEditor()
    let bar = BackdropBar()
    bar.configure(.default)
    let sliders = [bar.padding, bar.shadowSlider, bar.inset, bar.outer, bar.inner]
    var wrapped = 0
    for width in stride(from: 1600, through: e.window!.minSize.width, by: -3) {
        bar.fit(width: width)
        bar.frame = CGRect(x: 0, y: 0, width: width, height: bar.barHeight)
        bar.layout()
        guard !bar.collapsed else { continue }
        let rows = Dictionary(grouping: sliders.indices) { sliders[$0].frame.midY }.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        guard rows.count > 1 else { continue }
        wrapped += 1
        for row in rows.dropFirst() {
            for (column, i) in row.enumerated() {
                let above = rows[0][column]
                #expect(sliders[i].frame.minX == sliders[above].frame.minX, "\(width) slider \(i)")
                #expect(bar.valueLabels[i].frame.minX == bar.valueLabels[above].frame.minX, "\(width) value \(i)")
            }
        }
        // Each label ends the same 6 pt before its slider.
        let labels = bar.subviews.compactMap { $0 as? SLLabel }.filter { !$0.isHidden && BackdropBar.sliderTitles.contains($0.text) }
        for l in labels {
            let s = sliders[BackdropBar.sliderTitles.firstIndex(of: l.text)!]
            #expect(s.frame.minX - l.frame.maxX == BackdropBar.labelGap, "\(width) \(l.text)")
        }
    }
    #expect(wrapped > 10)
    // The columns: fewest rows that fit, evened out (five in two rows go three and two).
    #expect(BackdropBar.grid(labelWidths: [40, 40, 30, 45, 80], cell: 100, spacing: 24, available: 1000).count == 5)
    #expect(BackdropBar.grid(labelWidths: [40, 40, 30, 45, 80], cell: 100, spacing: 24, available: 700) == [45, 80, 30])
    #expect(BackdropBar.grid(labelWidths: [40, 40, 30, 45, 80], cell: 100, spacing: 24, available: 100) == [80])
}

@Test @MainActor func litMoreButtonKeepsItsDistanceFromTheCompactReadout() {
    let e = makeEditor()
    let window = e.window!
    let minimum = window.minSize.width
    window.setFrame(CGRect(x: 0, y: 0, width: minimum, height: 553), display: false)
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 9999, height: 999), zoom: 16)   // the widest readout the minimum keeps room for
    e.topBar.fit(width: minimum)
    e.currentTool = .counter                    // an overflow tool: the "…" chip lights up
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(e.topBar.readoutLevel == 2 && e.topBar.tools.selectedIndex == e.topBar.inlineCount)
    let item = e.topBar.tools.convert(e.topBar.tools.rect(forItem: e.topBar.inlineCount), to: nil)
    let chipEdge = item.midX + min(SLTheme.toolbarChipSide, e.topBar.metrics.pitch - 2) / 2
    let text = e.topBar.zoomInfo.convert(e.topBar.zoomInfo.bounds, to: nil).minX
    #expect(text - chipEdge >= 8, "\(text - chipEdge)")
}

@Test @MainActor func everyToolsOptionsFitTheMinimumWidth() {
    let e = makeEditor()
    let bar = OptionsBar()
    for tool in Tool.allCases {
        bar.configure(tool: tool, style: .default)
        #expect(bar.contentWidth <= e.window!.minSize.width, "\(tool): \(bar.contentWidth)")
    }
}

@Test @MainActor func zoomReadoutKeepsItsSlotWhateverTheZoom() {
    let e = makeEditor()
    let window = e.window!
    for width in [859, e.topBar.minimumWidth] as [CGFloat] {
        window.setFrame(CGRect(x: 0, y: 0, width: width, height: 553), display: false)
        e.topBar.fit(width: width)
        var frames: [CGRect]?
        for zoom in [0.1, 1, 2.5, 9.99, 16] as [CGFloat] {
            e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 1686, height: 970), zoom: zoom)
            window.contentView?.layoutSubtreeIfNeeded()
            let now = [e.topBar.zoomInfo, e.topBar.sizeInfo, e.topBar.colorInfo].map { $0.convert($0.bounds, to: nil) }
            // "10%" and "1600%" alike: neither the zoom readout nor its neighbours move.
            #expect(frames == nil || frames! == now, "\(width) at \(zoom)")
            frames = now
            #expect(e.topBar.zoomInfo.frame.width >= e.topBar.zoomInfo.intrinsicContentSize.width)
        }
    }
}

@Test @MainActor func minimumWidthShowsSizeAndZoomAndOpensWiderForALongSize() {
    let e = makeEditor()
    let minimum = e.topBar.minimumWidth
    #expect(minimum <= 448)
    for (size, caption) in [(CGSize(width: 320, height: 180), "320×180"), (CGSize(width: 1686, height: 970), "1686×970"),
                            (CGSize(width: 700, height: 2600), "700×2600"), (CGSize(width: 9999, height: 999), "9999×999")] {
        e.topBar.setInfo(color: nil, hex: nil, size: size, zoom: 16)
        e.topBar.fit(width: minimum)
        #expect(e.topBar.readoutLevel == 2 && e.topBar.zoomInfo.caption == caption && e.topBar.zoomInfo.value == "1600%")
        #expect(e.topBar.compactWidth <= minimum)
    }
    // A size longer than the minimum keeps room for: the editor opens wide enough for it;
    // narrowed past that by hand, the zoom shows alone.
    e.topBar.setInfo(color: nil, hex: nil, size: CGSize(width: 3600, height: 22000), zoom: 1)
    #expect(e.topBar.compactWidth > minimum)
    e.topBar.fit(width: e.topBar.compactWidth)
    #expect(e.topBar.readoutLevel == 2 && e.topBar.zoomInfo.caption == "3600×22000")
    e.topBar.fit(width: minimum)
    #expect(e.topBar.readoutLevel == 3 && e.topBar.zoomInfo.caption == "Zoom")
}

@Test func minimumHeightMakesRoomForTheBarAndACanvas() {
    #expect(EditorWindowSizing.minSize.height == chrome + EditorWindowSizing.minCanvasHeight)
    #expect(EditorWindowSizing.minHeight(titleHeight: chrome, barHeight: 0) == 172)
    #expect(EditorWindowSizing.minHeight(titleHeight: chrome, barHeight: 48) == 220)
    #expect(EditorWindowSizing.minHeight(titleHeight: chrome, barHeight: BackdropBar.height(rows: 3)) == 300)
}

/// Steps a window's height through bars, zooms and resizes as the editor does.
private struct HeightModel {
    var height: EditorWindowSizing.Height
    var userResized = false
    var barInBase: CGFloat = 0
    mutating func step(image: CGFloat, bar: CGFloat, userZoomed: Bool = false, refit: Bool = false) -> CGFloat {
        height = EditorWindowSizing.fittedHeight(base: height.base, imageHeight: image, barHeight: bar, titleHeight: chrome,
                                                 maxHeight: maxHeight, userSized: userResized || userZoomed, refitDocument: refit,
                                                 barInBase: barInBase)
        return height.total
    }
    /// The user drags the window to `h` with a `bar` showing: its bar share is forgotten, the
    /// bar's room now part of the user's height.
    mutating func resize(to h: CGFloat, bar: CGFloat = 0) { height = .init(base: h, bar: 0); userResized = true; barInBase = bar }
}

@Test func smallCaptureThroughBackdropArrowSelectKeepsTheFramedImagesRoom() {
    // The small capture (90 pt tall) opens at the 172 pt minimum; with the default backdrop it's
    // 186 pt tall, shown whole at 100% over the three-row backdrop bar.
    var m = HeightModel(height: .init(base: 172, bar: 0))
    let framed: CGFloat = 186, backdropBar = BackdropBar.height(rows: 3)
    let heights = [
        m.step(image: framed, bar: backdropBar, refit: true),   // Backdrop: 254 for the framed image + 128 for the bar
        m.step(image: framed, bar: 48),                         // Arrow: the options bar's room
        m.step(image: framed, bar: 0),                          // Select: no bar, the framed image still whole (was 200)
        m.step(image: framed * 2.5, bar: 48, userZoomed: true), // 250% with Arrow: no growth
        m.step(image: framed, bar: 48),                         // ⌘0: back to the editor's zoom, the bar's room again
        m.step(image: 90, bar: 0, refit: true),                 // backdrop removed: back to the plain window
    ]
    #expect(heights == [382, 302, 254, 254, 302, 172])
}

@Test func liveResizedWindowKeepsItsHeightButMakesRoomForTheBar() {
    var m = HeightModel(height: .init(base: 254, bar: 128))
    m.resize(to: 330, bar: 128)                         // dragged shorter, with the backdrop bar up
    let held = [m.step(image: 186, bar: 48),            // Arrow: the user's height
                m.step(image: 186, bar: 0)]             // Select: nothing given back, nothing taken
    #expect(held == [330, 330])
    m.resize(to: 180)                                   // dragged to almost the minimum
    let floored = [m.step(image: 186, bar: 48),         // a bar still gets its 120 pt canvas
                   m.step(image: 186, bar: 128),
                   m.step(image: 186, bar: 0)]          // and gives back only what the minimum added
    #expect(floored == [220, 300, 180])
}

@Test func refitAfterResizingWithABarShowingKeepsTheUsersHeight() {
    // Shottr's reference with the options bar (601 pt), dragged to 580: the image runs 21 pt
    // under the bar, as the user left it.
    var m = HeightModel(height: .init(base: 553, bar: 48))
    m.resize(to: 580, bar: 48)
    let held = [m.step(image: 485, bar: 48),            // the drag ends, or ⌘0: not 601
                m.step(image: 485, bar: 0),             // Select: nothing given back
                m.step(image: 485, bar: 48),            // Arrow again: the user's height still
                m.step(image: 485, bar: 128)]           // a taller bar over an image that already overflowed: no growth
    #expect(held == [580, 580, 580, 580])
    m.resize(to: 700, bar: 48)                          // dragged taller than the image needs
    #expect(m.step(image: 485, bar: 128) == 700)        // the backdrop bar fits in the room the user gave
    m.resize(to: 290, bar: 164)                         // let go under the minimum of a bar that re-flowed mid-drag
    #expect(m.step(image: 485, bar: 164) == EditorWindowSizing.minHeight(titleHeight: chrome, barHeight: 164))
}

@Test func referenceCaptureZoomedThenBackAt100PercentGrowsForTheBar() {
    var m = HeightModel(height: .init(base: 553, bar: 0))
    let heights = [m.step(image: 485 * 2.5, bar: 48, userZoomed: true),   // 250% then Arrow: the window holds
                   m.step(image: 485, bar: 48),                           // ⌘0: the image no longer under the bar
                   m.step(image: 485, bar: 0)]                            // Select: back
    #expect(heights == [553, 601, 553])
}

@Test func viewportScrollsAMarginPastTheImageEdges() {
    // Narrower than the image: the image's edge can sit 8 pt in from the viewport's.
    #expect(CenteringClipView.origin(-50, length: 300, document: 1000, margin: 8) == -8)
    #expect(CenteringClipView.origin(900, length: 300, document: 1000, margin: 8) == 708)
    #expect(CenteringClipView.origin(120, length: 300, document: 1000, margin: 8) == 120)
    // Wider than the image: centred.
    #expect(CenteringClipView.origin(0, length: 1010, document: 1000, margin: 8) == -5)
}

@Test @MainActor func narrowedViewportKeepsTheCanvasMargin() {
    let clip = CenteringClipView(frame: CGRect(x: 0, y: 0, width: 1016, height: 516))
    clip.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 500))
    // Scrolls as the scroll view does, through the clip view's constraint.
    func scroll(to p: CGPoint) { clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: p, size: clip.bounds.size)).origin) }
    scroll(to: .zero)
    #expect(clip.bounds.minX == -8 && clip.bounds.maxY == 508)   // hugging: centred, 8 pt all round
    clip.setFrameSize(NSSize(width: 640, height: 468))            // narrowed, with an options bar
    #expect(clip.bounds.minX == -8 && clip.bounds.maxY == 508)   // still 8 pt left of and above the image
    scroll(to: CGPoint(x: 5000, y: -5000))                        // as far right and down as it goes
    #expect(clip.bounds.maxX == 1008 && clip.bounds.minY == -8)
}

@Test @MainActor func bottomBarsAreBuiltOnlyWhenNeeded() {
    let e = makeEditor()
    #expect(e.builtOptionsBar == nil)           // Select & Crop shows no bar
    e.currentTool = .rectangle
    #expect(e.builtOptionsBar != nil && !e.optionsBar.isHidden)
    #expect(!e.optionsBar.fill.isHidden && e.optionsBar.arrowKind.isHidden)   // set up for the tool it was built for
    e.currentTool = .crop
    #expect(e.optionsBar.isHidden)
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

// MARK: - The real controller's height through bars, drags and zooms

/// `makeEditor`'s window on the main screen, 368 pt tall (its 300 pt image at 100% with margins
/// under the title bar), ordered in but transparent: AppKit treats it as showing.
@MainActor private func shownEditor(width: CGFloat) -> EditorWindowController {
    let e = makeEditor()
    let window = e.window!
    let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
    window.alphaValue = 0
    window.setFrame(CGRect(x: visible.minX + 12, y: visible.maxY - 12 - 368, width: width, height: 368), display: false)
    window.orderFront(nil)
    return e
}

/// A drag of the window's edge through `sizes`, as AppKit reports one to the delegate.
@MainActor private func liveResize(_ e: EditorWindowController, through sizes: [CGSize], check: (CGSize) -> Void = { _ in }) {
    let window = e.window!
    e.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
    for size in sizes {
        window.setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height), display: false)
        check(size)
    }
    e.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
}

@Test @MainActor func backdropBarReflowMovesTheMinimumHeightAndTheDragsEndRefits() {
    let e = shownEditor(width: 1435)
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    e.currentTool = .backdrop
    let bar = e.backdropBar
    func minimum(for barHeight: CGFloat) -> CGFloat { EditorWindowSizing.minHeight(titleHeight: SLTheme.titleBarHeight, barHeight: barHeight) }
    #expect(bar.rows == 2 && window.minSize.height == minimum(for: bar.barHeight))
    // Dragged short while wide, then narrower in the same drag: each re-flow moves the minimum at
    // once; the window's height is the user's until they let go.
    let short = minimum(for: BackdropBar.height(rows: 2)) + 6
    var sizes = [CGSize(width: 1435, height: short)]
    sizes += stride(from: 1400, through: window.minSize.width, by: -9).map { CGSize(width: $0, height: short) }
    var sawThirdRow = false
    liveResize(e, through: sizes) { size in
        #expect(window.minSize.height == minimum(for: bar.barHeight), "\(size.width)")
        #expect(window.frame.height == short, "\(size.width)")
        sawThirdRow = sawThirdRow || bar.rows == 3
    }
    #expect(sawThirdRow && bar.collapsed)
    // Let go under the new minimum: the window grows to it, keeping the canvas its 120 pt.
    #expect(window.frame.height == minimum(for: bar.barHeight))
    #expect(window.frame.height - SLTheme.titleBarHeight - bar.barHeight >= EditorWindowSizing.minCanvasHeight)
    // Wide again (not by hand): two rows, the minimum follows and the floor's growth is given back.
    window.setFrame(CGRect(x: window.frame.minX, y: window.frame.minY, width: 1435, height: window.frame.height), display: false)
    #expect(bar.rows == 2 && window.minSize.height == minimum(for: bar.barHeight) && window.frame.height == short)
    // Tool changes: each bar's own minimum.
    e.currentTool = .arrow
    #expect(window.minSize.height == minimum(for: OptionsBar.height) && window.frame.height >= window.minSize.height)
    e.currentTool = .crop
    #expect(window.minSize.height == minimum(for: 0))
    e.currentTool = .backdrop
    #expect(window.minSize.height == minimum(for: bar.barHeight) && window.frame.height >= window.minSize.height)
}

@Test @MainActor func everySliderPickedAtEveryWidthKeepsTheBarsRowsAndTheCanvasMinimum() {
    let e = shownEditor(width: 1100)
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    e.currentTool = .backdrop
    let bar = e.backdropBar
    let content = window.contentView!
    func minimum(for barHeight: CGFloat) -> CGFloat { EditorWindowSizing.minHeight(titleHeight: SLTheme.titleBarHeight, barHeight: barHeight) }
    // Every value takes the same slot, the widest any slider shows ("100%").
    #expect(bar.valueLabels.allSatisfy { $0.alignment == .left })
    for v in ["200", "100%", "60", "40"] { #expect(SLLabel(v, style: .info).intrinsicContentSize.width <= bar.valueWidth) }
    for width in stride(from: window.minSize.width, through: 1100, by: 1) {
        // Each width as short as the window may go (not by hand: the window re-fits).
        window.setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - window.minSize.height, width: width, height: window.minSize.height),
                        display: false)
        let rows = bar.rows
        for pick in BackdropBar.sliderTitles.indices {
            bar.sliderPicker.select(pick, fromUser: true)
            content.layoutSubtreeIfNeeded()
            // Picking a slider never re-flows the bar (Shadow's "100%" fits the slot every value has).
            #expect(bar.rows == rows && bar.rows <= BackdropBar.maxRows, "\(width) \(pick)")
            #expect(window.minSize.height == minimum(for: bar.barHeight), "\(width) \(pick)")
            #expect(window.frame.height >= window.minSize.height, "\(width) \(pick)")
            #expect(e.scrollView.frame.height >= EditorWindowSizing.minCanvasHeight, "\(width) \(pick)")
            #expect(bar.frame.height == bar.barHeight, "\(width) \(pick)")
        }
    }
    // A bar whose height changes on its own (here a two-row layout forced on the narrowest window)
    // tells the controller, which re-fits the window; the bar re-flows for the window's real width
    // and the minimum follows it back, with the canvas never under its own.
    window.setFrame(CGRect(x: window.frame.minX, y: window.frame.minY, width: window.minSize.width, height: window.minSize.height), display: false)
    #expect(bar.rows == 3)
    bar.fit(width: 1435, force: true)
    content.layoutSubtreeIfNeeded()
    #expect(bar.rows == 3 && window.minSize.height == minimum(for: BackdropBar.height(rows: 3)))
    #expect(window.frame.height >= window.minSize.height && e.scrollView.frame.height >= EditorWindowSizing.minCanvasHeight)
}

@Test @MainActor func closingEditorsRemovesTheirObservers() {
    for _ in 0..<3 {
        let e = shownEditor(width: 600)
        #expect(e.installedObservers == 1)
        e.window!.close()
        #expect(e.installedObservers == 0)
    }
}

@Test @MainActor func zoomingBackAfterResizingWithABarShowingDoesNotCountTheBarTwice() {
    let e = shownEditor(width: 600)
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    e.currentTool = .arrow                      // the window grows by the options bar
    #expect(window.frame.height == 368 + OptionsBar.height)
    liveResize(e, through: [CGSize(width: 600, height: 400)])   // 16 pt of image now under the bar
    #expect(window.frame.height == 400)
    e.zoomIn(nil)
    e.zoomToActualSize(nil)                     // back at the editor's zoom: re-fitted, yet still the user's 400
    #expect(e.scrollView.magnification == 1 && window.frame.height == 400)
    e.currentTool = .crop                       // the bar goes: nothing given back
    e.currentTool = .arrow
    #expect(window.frame.height == 400)
}

@Test @MainActor func pinchingBackToTheEditorsZoomFitsTheBar() {
    let e = shownEditor(width: 600)
    defer { e.window?.orderOut(nil) }
    let window = e.window!
    e.zoomIn(nil)                               // the user's zoom: a bar appearing doesn't grow the window
    e.currentTool = .arrow
    #expect(window.frame.height == 368)
    func pinch(to m: CGFloat) {
        e.scrollView.magnification = m
        NotificationCenter.default.post(name: NSScrollView.didEndLiveMagnifyNotification, object: e.scrollView)
    }
    pinch(to: 1.6)                              // still the user's zoom
    #expect(window.frame.height == 368)
    pinch(to: 1)                                // back at the editor's zoom, as ⌘0 does: room for the bar
    #expect(window.frame.height == 368 + OptionsBar.height)
}

@Test func aTurnedImageRefitsAboutTheWindowsCentreAndStaysOnScreen() {
    // The reference capture turned a quarter: 970×1686 px, 485×843 pt, still at 100%.
    let size = CGSize(width: 485, height: 843)
    let centred = EditorWindowSizing.layout(imageSize: size, chromeHeight: chrome, visibleFrame: main, center: CGPoint(x: 960, y: 570.5))
    #expect(centred.magnification == 1 && centred.frame == CGRect(x: 710, y: 115, width: 501, height: 911))
    // A window near the right edge keeps its centre's height but is pulled back on screen.
    let edge = EditorWindowSizing.layout(imageSize: size, chromeHeight: chrome, visibleFrame: main, center: CGPoint(x: 1800, y: 570))
    #expect(edge.frame == CGRect(x: 1419, y: 115, width: 501, height: 911))
}
