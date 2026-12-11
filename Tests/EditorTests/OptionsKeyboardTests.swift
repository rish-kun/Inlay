import AppKit
import Testing
import TestSupport
import Annotations
import SnaplineUI
@testable import Editor

// ⌥Tab moves the keyboard into the options panel; Tab and ⇧Tab step through its controls, the
// arrows change a slider (and step elsewhere), Return presses one, Esc gives the keyboard back.

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                   escCopies: false, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
    e.window!.setContentSize(CGSize(width: 1000, height: 800 + SLTheme.titleBarHeight))
    e.window!.contentView!.layoutSubtreeIfNeeded()
    e.scrollView.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 800))
    return e
}

@MainActor private func key(_ code: UInt16, _ chars: String = "", _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
}

@Test @MainActor func optionTabMovesTheKeyboardIntoTheOptionsPanel() throws {
    let e = makeEditor()
    e.currentTool = .arrow
    let panel = e.optionsPanel, bar = e.optionsBar
    e.window!.makeFirstResponder(e.canvas)
    // ⌥Tab from the canvas: the keyboard is on the first option (the colour), past the "‹".
    #expect(e.handleKey(key(48, "\t", .option)))
    #expect(panel.hasKeyboard && e.window!.firstResponder === panel)
    let stops = panel.keyStops()
    #expect(stops.first?.control === panel.collapseButton && stops[1].control === bar.colorSwatch && panel.keyStop == 1)
    // Each of the arrow kinds is a stop of its own.
    let kinds = stops.filter { $0.control === bar.arrowKind }.compactMap(\.segment)
    #expect(kinds == Array(bar.arrowKind.items.indices))
    // Tab onto the size slider: → and ↑ grow the size, ← and ↓ shrink it, and the keyboard stays
    // on the slider; ⇧Tab steps back, and ← ↑ step back too off a slider, stopping at the "‹".
    let size = e.style(for: .arrow).sizeStep
    panel.keyDown(with: key(48, "\t"))
    #expect(stops[panel.keyStop!].control === bar.sizeSlider)
    panel.keyDown(with: key(124))
    panel.keyDown(with: key(126))
    #expect(e.style(for: .arrow).sizeStep == size + 2 && stops[panel.keyStop!].control === bar.sizeSlider)
    panel.keyDown(with: key(123))
    #expect(e.style(for: .arrow).sizeStep == size + 1)
    panel.keyDown(with: key(48, "\t", .shift))
    #expect(panel.keyStop == 1)
    panel.keyDown(with: key(123)); panel.keyDown(with: key(126))
    #expect(panel.keyStop == 0)
    // Return on the second arrow kind picks it.
    let curved = try #require(stops.firstIndex { $0.control === bar.arrowKind && $0.segment == 1 })
    for _ in 0..<curved { panel.keyDown(with: key(48, "\t")) }
    panel.keyDown(with: key(36, "\r"))
    #expect(e.style(for: .arrow).arrow == ArrowKind.allCases[1])
    // A segment's ring sits inside the segment, clear of its neighbours.
    let segment = panel.convert(bar.arrowKind.rect(forItem: 1), from: bar.arrowKind)
    #expect(panel.ring.inside && segment.contains(panel.ring.path.bounds.insetBy(dx: -1.25, dy: -1.25)))
    // Esc gives the keyboard back to the canvas, and keeps the editor open.
    panel.keyDown(with: key(53, "\u{1B}"))
    #expect(!panel.hasKeyboard && e.window!.firstResponder === e.canvas && panel.keyStop == nil)
    // ⌥Tab twice: in and out again.
    e.focusToolOptions(nil)
    #expect(panel.hasKeyboard)
    e.focusToolOptions(nil)
    #expect(!panel.hasKeyboard && e.window!.firstResponder === e.canvas)
}

@Test @MainActor func theKeyboardLeavesAPanelThatFoldsOrHides() {
    let e = makeEditor()
    e.currentTool = .arrow
    let panel = e.optionsPanel
    e.window!.makeFirstResponder(e.canvas)
    e.focusToolOptions(nil)
    // Return on the "‹" folds the panel: the keyboard is on the tab, and Return opens it again.
    panel.keyDown(with: key(123))
    panel.keyDown(with: key(36, "\r"))
    #expect(panel.collapsed && panel.keyStops().map(\.control) == [panel.expandButton] && panel.keyStop == 0 && panel.hasKeyboard)
    panel.keyDown(with: key(36, "\r"))
    #expect(!panel.collapsed && panel.hasKeyboard)
    // A tool without options hides the panel: the keyboard goes back to the canvas.
    e.currentTool = .crop
    #expect(panel.isHidden && !panel.hasKeyboard && e.window!.firstResponder === e.canvas)
}

/// A click on a control while the panel has the keyboard moves the ring there (a segmented bar's
/// clicked segment).
@Test @MainActor func clickingAControlMovesTheKeyboardRingToIt() throws {
    let e = makeEditor()
    e.currentTool = .arrow
    let panel = e.optionsPanel, bar = e.optionsBar
    e.window!.makeFirstResponder(e.canvas)
    e.focusToolOptions(nil)
    #expect(panel.keyStop == 1)
    panel.layoutSubtreeIfNeeded()
    let segment = bar.arrowKind.rect(forItem: 2)
    let point = bar.arrowKind.convert(CGPoint(x: segment.midX, y: segment.midY), to: panel.superview)
    let hit = try #require(panel.hitTest(point))
    panel.ringFollowsClick(on: hit, at: point)
    let stops = panel.keyStops()
    #expect(panel.hasKeyboard && stops[panel.keyStop!].control === bar.arrowKind && stops[panel.keyStop!].segment == 2)
    let slider = bar.sizeSlider.convert(CGPoint(x: bar.sizeSlider.bounds.midX, y: bar.sizeSlider.bounds.midY), to: panel.superview)
    panel.ringFollowsClick(on: try #require(panel.hitTest(slider)), at: slider)
    #expect(stops[panel.keyStop!].control === bar.sizeSlider)
}

@Test @MainActor func theBackdropPresetGridTakesTheKeyboard() {
    // The grid's places: gradients 0–11 (two rows of six), colours 12–17, scenes 18–23, the three
    // picture tiles 24–26 (desktop, Image File…, Unsplash…), the finishes 27–37 (None first) four
    // to a row, then the Amount slider 38.
    typealias G = BackdropPresetGrid
    #expect(G.rows == [Array(0...5), Array(6...11), Array(12...17), Array(18...23), [24, 25, 26], Array(27...30), Array(31...34), Array(35...37), [38]])
    #expect(G.place(after: .right, from: nil, home: 3) == 3)              // the first key rings the chip in use
    #expect(G.place(after: .right, from: 5, home: 0) == 6)                // on past a row's end
    #expect(G.place(after: .left, from: 0, home: 0) == 0)
    #expect(G.place(after: .right, from: 38, home: 0) == 38)
    #expect(G.place(after: .down, from: 3, home: 0) == 9)
    #expect(G.place(after: .down, from: 21, home: 0) == 26)               // the nearest in the shorter picture row
    #expect(G.place(after: .down, from: 37, home: 0) == 38)
    #expect(G.place(after: .down, from: 38, home: 0) == 38)
    #expect(G.place(after: .up, from: 25, home: 0) == 19)
    #expect(G.place(after: .up, from: 2, home: 0) == 2)
    #expect(G.place(after: .next, from: 38, home: 0) == 0)                // Tab goes round
    #expect(G.place(after: .previous, from: 0, home: 0) == 38)

    let grid = G(selected: Backdrop(fill: Backdrop.solidPresets[0]))
    var picked: [Backdrop.Fill] = []
    grid.onPick = { picked.append($0) }
    // ↓ from White (the chip in use) through the scenes reaches the desktop picture; Return picks it.
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 12 && grid.solids[0].showsKeyFocus)
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 18 && grid.scenes[0].showsKeyFocus)
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 24 && grid.desktop.showsKeyFocus && !grid.solids[0].showsKeyFocus)
    #expect(grid.popoverKeyDown(key(36)) && picked == [.wallpaper(blur: 0.5)] && grid.desktop.isSelected && !grid.chooseImage.isSelected)
    #expect(grid.popoverKeyDown(key(124)) && grid.focused == 25 && grid.chooseImage.showsKeyFocus)
    #expect(grid.popoverKeyDown(key(124)) && grid.focused == 26 && grid.unsplash.showsKeyFocus)
    // ↓ to the finishes; Return gives the background a finish, and the amount slider wakes.
    var finishes: [BackgroundFinish?] = []
    grid.onFinish = { f, final in if final { finishes.append(f) } }
    #expect(!grid.amount.isEnabled && grid.finishName.text == "None")
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 29 && grid.finishes[2].showsKeyFocus)
    #expect(grid.finishName.text == "Newsprint")                          // the keyboard's chip is named
    #expect(grid.popoverKeyDown(key(123)) && grid.focused == 28)
    #expect(grid.popoverKeyDown(key(36)) && finishes == [BackgroundFinish(.risograph)] && grid.finishes[1].isSelected && grid.amount.isEnabled)
    #expect(grid.finishName.text == "Risograph")
    // ↓ ↓ ↓ to the Amount slider: ← → move it by 5, ⌥ by 1, each a finished change.
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 32)
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 36)
    #expect(grid.popoverKeyDown(key(125)) && grid.focused == 38 && grid.amount.showsKeyFocus)
    #expect(grid.popoverKeyDown(key(123)) && grid.amount.value == 95 && grid.focused == 38)
    #expect(grid.popoverKeyDown(key(123, "", .option)) && grid.amount.value == 94)
    #expect(grid.popoverKeyDown(key(124)) && grid.amount.value == 95)
    #expect(finishes.last == BackgroundFinish(.risograph, amount: 95) && finishes.count == 4)
    #expect(grid.finishName.text == "Risograph")
    // VoiceOver: a radio group of named presets, the one in use selected.
    #expect(grid.accessibilityRole() == .radioGroup)
    #expect(grid.gradients[0].accessibilityLabel() == "Coral" && grid.solids[0].accessibilityLabel() == "White")
    #expect(grid.scenes[1].accessibilityLabel() == "Ridges" && grid.finishes[1].accessibilityLabel() == "Risograph")
    #expect(grid.desktop.accessibilityLabel() == "Desktop picture" && grid.desktop.accessibilityRole() == .radioButton)
    #expect(grid.desktop.isAccessibilitySelected() && !grid.solids[0].isAccessibilitySelected())
}
