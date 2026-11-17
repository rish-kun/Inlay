import AppKit
import Testing
import TestSupport
import Annotations
import SnaplineUI
@testable import Editor

// Round 13 (lane b): ⌥Tab moves the keyboard into the options panel; arrows step through its
// controls, Return presses one, Esc gives the keyboard back; Tab still copies a colour.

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
    // → onto the size slider: ↑ grows the size; ← ← reaches the "‹" and stops there.
    let size = e.style(for: .arrow).sizeStep
    panel.keyDown(with: key(124))
    #expect(stops[panel.keyStop!].control === bar.sizeSlider)
    panel.keyDown(with: key(126))
    #expect(e.style(for: .arrow).sizeStep == size + 1)
    panel.keyDown(with: key(123)); panel.keyDown(with: key(123)); panel.keyDown(with: key(123))
    #expect(panel.keyStop == 0)
    // Return on the second arrow kind picks it.
    let curved = try #require(stops.firstIndex { $0.control === bar.arrowKind && $0.segment == 1 })
    for _ in 0..<curved { panel.keyDown(with: key(124)) }
    panel.keyDown(with: key(36, "\r"))
    #expect(e.style(for: .arrow).arrow == ArrowKind.allCases[1])
    // Tab isn't the panel's: it still copies the colour (nothing under the pointer here), and the
    // keyboard stays put.
    let before = panel.keyStop
    panel.keyDown(with: key(48, "\t"))
    #expect(panel.keyStop == before && panel.hasKeyboard)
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
