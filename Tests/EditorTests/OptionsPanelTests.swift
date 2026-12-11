import AppKit
import Testing
import TestSupport
import Annotations
import SnaplineUI
@testable import Editor

// Round 12 (lane b): the options panel at Shottr's proportions, the image holding still under it,
// folding itself over a short canvas, and one fold for every editor.

@MainActor private func makeEditor(width: Int = 400, height: Int = 300, viewport: CGSize = CGSize(width: 1000, height: 800)) -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: width, height: height, rgba: (255, 255, 255, 255)), scale: 1,
                                   escCopies: false, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
    // The window's content holds the toolbar and, under it, a canvas `viewport` big.
    e.window!.setContentSize(CGSize(width: viewport.width, height: viewport.height + SLTheme.titleBarHeight))
    e.window!.contentView!.layoutSubtreeIfNeeded()
    e.scrollView.frame = CGRect(origin: .zero, size: viewport)
    e.scrollView.contentView.scroll(to: e.scrollView.contentView.constrainBoundsRect(e.scrollView.contentView.bounds).origin)
    return e
}

/// Where image pixel (0, 0) is in the viewport, and what part of the canvas shows.
@MainActor private func imagePlace(_ e: EditorWindowController) -> CGPoint {
    let p = e.canvas.viewPoint(fromImage: .zero), o = e.scrollView.contentView.bounds.origin
    return CGPoint(x: p.x - o.x, y: p.y - o.y)
}

@MainActor private func visibleRect(_ e: EditorWindowController) -> CGRect {
    e.scrollView.contentView.bounds.intersection(e.canvas.bounds).integral
}

@MainActor private func drawRect(_ e: EditorWindowController, from a: CGPoint, to b: CGPoint) {
    e.currentTool = .rectangle
    e.canvas.onMouse?(.down(a, shift: false, clicks: 1))
    e.canvas.onMouse?(.dragged(b, shift: false))
    e.canvas.onMouse?(.up(b, command: true))
}

@Test @MainActor func selectingAndSwitchingToolsNeverMovesTheImage() {
    for viewport in [CGSize(width: 1000, height: 800), CGSize(width: 300, height: 200)] {   // smaller than the image, and larger
        let e = makeEditor(viewport: viewport)
        drawRect(e, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 160))
        e.currentTool = .crop
        e.select(nil)
        #expect(e.builtOptionsPanel?.isHidden ?? true)
        let place = imagePlace(e), visible = visibleRect(e)
        // A click on the shape selects it: its options show, over the image, which stays put.
        e.canvas.onMouse?(.down(CGPoint(x: 150, y: 100), shift: false, clicks: 1))
        #expect(e.selectedID != nil && e.builtOptionsPanel?.isHidden == false)
        #expect(imagePlace(e) == place && visibleRect(e) == visible, "\(viewport)")
        e.canvas.onMouse?(.up(CGPoint(x: 150, y: 100), command: true))
        #expect(imagePlace(e) == place && visibleRect(e) == visible)
        for tool in [Tool.arrow, .blur, .text, .ruler, .spotlight, .highlighter, .crop, .rectangle] {
            e.currentTool = tool
            #expect(imagePlace(e) == place && visibleRect(e) == visible, "\(tool) \(viewport)")
        }
    }
}

@Test @MainActor func onlyTheBackdropReservesRoomAndNeverMidGesture() {
    let e = makeEditor()
    let clip = e.scrollView.contentView as! CenteringClipView
    e.currentTool = .arrow
    #expect(clip.topReserve == 0)
    e.currentTool = .backdrop
    #expect(clip.topReserve > 0 && e.builtOptionsPanel?.collapsed == false)
    let reserve = clip.topReserve
    // A drag in progress when the tool changes (a key mid-drag): the image holds still until it ends.
    e.canvas.onMouse?(.down(CGPoint(x: 100, y: 100), shift: false, clicks: 1))
    e.currentTool = .arrow
    #expect(clip.topReserve == reserve)
    e.canvas.onMouse?(.up(CGPoint(x: 100, y: 100), command: true))
    #expect(clip.topReserve == 0)
}

@Test func panelFoldsItselfOverAShortCanvasOrAShortImage() {
    // Shottr's blur panel (28 pt) over the reference image: open.
    #expect(!OptionsPanel.autoFolds(panelHeight: 28, canvasHeight: 485, imageHeight: 485, floats: true))
    // The minimum window (120 pt of canvas): a 28 pt panel still fits over 60 pt of image...
    #expect(!OptionsPanel.autoFolds(panelHeight: 28, canvasHeight: 120, imageHeight: 120, floats: true))
    // ...the Backdrop's 112 pt one doesn't: it folds rather than take ~90% of the canvas.
    #expect(OptionsPanel.autoFolds(panelHeight: 112, canvasHeight: 120, imageHeight: 120, floats: false))
    // A capture shorter than three panels: the floating panel folds; the Backdrop's, which the image keeps clear of, doesn't.
    #expect(OptionsPanel.autoFolds(panelHeight: 28, canvasHeight: 400, imageHeight: 80, floats: true))
    #expect(!OptionsPanel.autoFolds(panelHeight: 112, canvasHeight: 400, imageHeight: 186, floats: false))
    #expect(!OptionsPanel.autoFolds(panelHeight: 28, canvasHeight: 400, imageHeight: 90, floats: true))   // the small mock: 90 pt
    // Folded, it's a square tab as tall as the options' panel.
    #expect(OptionsPanel.size(content: CGSize(width: 300, height: 22), collapsed: true) == CGSize(width: 28, height: 28))
    #expect(OptionsPanel.size(content: CGSize(width: 300, height: 22), collapsed: false, padding: OptionsBar.padding).height == 28)
}

@Test @MainActor func autoFoldedPanelOpensForThisEditorWithoutChangingTheSession() {
    let saved = EditorWindowController.optionsPanelCollapsed
    defer { EditorWindowController.optionsPanelCollapsed = saved }
    EditorWindowController.optionsPanelCollapsed = false
    let e = makeEditor(width: 400, height: 60)                 // a 60 pt strip: shorter than three panels
    e.currentTool = .arrow
    let p = e.optionsPanel
    #expect(p.autoFolded && p.collapsed && p.frame.size == CGSize(width: 28, height: 28))
    p.toggleFromUser()                                         // the tab: open here, and it stays open
    #expect(!p.collapsed && !EditorWindowController.optionsPanelCollapsed && p.frame.height == 28 && p.frame.width > 28)
    e.currentTool = .rectangle
    #expect(!p.collapsed)
    // Zoomed in, the image is tall enough: a new editor's panel shows open.
    let tall = makeEditor(width: 400, height: 60)
    tall.scrollView.magnification = 4
    tall.currentTool = .arrow
    #expect(!tall.optionsPanel.collapsed)
}

@Test @MainActor func foldIsOneChoiceForEveryEditorTakenUpWhenKeyOrOnToolChange() {
    let saved = EditorWindowController.optionsPanelCollapsed
    defer { EditorWindowController.optionsPanelCollapsed = saved }
    EditorWindowController.optionsPanelCollapsed = false
    let a = makeEditor(), b = makeEditor()
    a.currentTool = .arrow
    b.currentTool = .arrow
    a.toggleToolOptions(nil)                                   // ⌥⌘O in the first
    #expect(a.optionsPanel.collapsed && EditorWindowController.optionsPanelCollapsed && !b.optionsPanel.collapsed)
    b.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    #expect(b.optionsPanel.collapsed && b.optionsPanel.frame.size == CGSize(width: 28, height: 28))
    a.optionsPanel.expandButton.performPress()                 // the tab in the first opens it
    #expect(!EditorWindowController.optionsPanelCollapsed && b.optionsPanel.collapsed)
    b.currentTool = .oval                                      // a tool change takes it up too
    #expect(!b.optionsPanel.collapsed)
    // The menu item names what it does, and the buttons' tooltips the key.
    let item = NSMenuItem(title: "", action: #selector(EditorWindowController.toggleToolOptions(_:)), keyEquivalent: "o")
    #expect(a.validateMenuItem(item) && item.title == "Hide Tool Options")
    #expect(a.optionsPanel.collapseButton.toolTip?.contains("⌥⌘O") == true && a.optionsPanel.expandButton.toolTip?.contains("⌥⌘O") == true)
    a.currentTool = .crop
    #expect(!a.validateMenuItem(item))                          // no options showing: nothing to fold
}

@Test @MainActor func blurPanelHasShottrsProportions() {
    let bar = OptionsBar()
    bar.configure(tool: .blur, style: .default)
    let size = bar.fit(maxWidth: 1600)
    let panel = OptionsPanel.size(content: size, collapsed: false, padding: bar.panelPadding)
    // Shottr's four modes, then "…" for pixelate; a short slider; small titles; 28 pt tall.
    #expect(bar.concealMode.items.compactMap(\.title) == ["Blur", "Blur Text", "Erase", "Erase Text", "…"])
    #expect(bar.concealMode.showsTitles && bar.concealMode.titleFont.pointSize == 11 && bar.sizeSlider.intrinsicContentSize.width == 56)
    // Round 17 adds Redact (about 70 pt) at the end: still one row, well short of Shottr's 591.
    #expect(bar.redact.items.compactMap(\.title) == ["Redact"] && bar.redact.showsTitles)
    #expect(panel.height == 28 && panel.width <= 410, "\(panel)")   // was 591 x 36
    bar.frame = CGRect(origin: .zero, size: size)
    bar.layout()
    #expect(!bar.clipsControls)
    // The drawing tools' panel is as tall.
    bar.configure(tool: .arrow, style: .default)
    #expect(OptionsPanel.size(content: bar.fit(maxWidth: 1600), collapsed: false, padding: bar.panelPadding).height == 28)
}

@Test @MainActor func pixelateModesSitBehindTheMoreSegment() {
    let bar = OptionsBar()
    var got: AnnotationStyle?, resized = 0
    bar.onStyleChange = { got = $0 }
    bar.onResize = { resized += 1 }
    bar.configure(tool: .blur, style: .default)
    bar.concealMode.press(at: 3)
    #expect(got?.conceal == .eraseText && bar.concealMode.selectedIndex == 3)
    // "…" opens the menu (not shown without a window) and leaves the mode and selection alone.
    got = nil
    bar.concealMode.press(at: 4)
    #expect(got == nil && bar.concealMode.selectedIndex == 3)
    // A pixelate mode in use: the "…" segment names it and is the selected one.
    var s = AnnotationStyle.default
    s.conceal = .pixelateText
    bar.configure(tool: .blur, style: s)
    #expect(bar.concealMode.selectedIndex == 4 && bar.concealMode.items[4].title == "Pixelate Text" && bar.concealMode.items[4].showsChevron)
    // Back to Blur: "…" again, and the panel told to re-fit.
    bar.concealMode.press(at: 0)
    #expect(got?.conceal == .blur && bar.concealMode.items[4].title == "…" && resized == 1)
    #expect(OptionsBar.concealIndex(.pixelate) == 4 && OptionsBar.concealIndex(.erase) == 2)
}

@Test @MainActor func rulerAndSpotlightKeysMovedOutOfThePanel() {
    let bar = OptionsBar()
    bar.configure(tool: .ruler, style: .default)
    #expect(bar.subviews.allSatisfy { !($0 is SLLabel) })
    #expect(bar.rulerUnits.items.allSatisfy { $0.toolTip.contains("1, 2") })
    bar.configure(tool: .spotlight, style: .default)
    #expect(bar.spotlightShape.items.allSatisfy { $0.toolTip.contains("1–9") })
}

@Test @MainActor func panelControlsReadInVoiceOver() {
    let bar = OptionsBar()
    bar.configure(tool: .blur, style: .default)
    bar.frame = CGRect(origin: .zero, size: bar.fit(maxWidth: 1600))
    bar.layout()
    #expect(bar.sizeSlider.isAccessibilityElement() && bar.sizeSlider.accessibilityRole() == .slider)
    #expect(bar.sizeSlider.accessibilityLabel() == "Strength")
    let segments = bar.concealMode.accessibilityChildren() as? [NSAccessibilityElement] ?? []
    #expect(bar.concealMode.accessibilityRole() == .radioGroup && segments.count == 5)
    #expect(segments.first?.accessibilityLabel() == "Blur" && segments.first?.accessibilityRole() == .radioButton)
    var got: AnnotationStyle?
    bar.onStyleChange = { got = $0 }
    #expect(segments[2].accessibilityPerformPress() && got?.conceal == .erase)
    #expect(bar.sizeSlider.accessibilityPerformIncrement() && got?.sizeStep == AnnotationStyle.default.sizeStep + 1)
    let panel = OptionsPanel()
    #expect(panel.collapseButton.isAccessibilityElement() && panel.collapseButton.accessibilityRole() == .button)
}
