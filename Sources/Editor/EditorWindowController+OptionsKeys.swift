import AppKit

extension EditorWindowController {
    /// View ▸ Focus Tool Options (⌥Tab): the keyboard goes into the options panel (Tab and ⇧Tab
    /// between its controls, the arrows change a slider and elsewhere move too, Return or Space
    /// press; see `OptionsPanel.handleKeyboard`); again, or Esc, gives it back to the canvas. On the
    /// canvas, Tab alone still copies the colour under the pointer.
    @objc func focusToolOptions(_ sender: Any?) {
        guard let p = builtOptionsPanel, !p.isHidden else { return }
        if p.hasKeyboard { return p.endKeyboard() }
        p.keyboardReturn = canvas
        p.onOtherKey = { [weak self] event in self?.handleKey(event) ?? false }
        p.beginKeyboard()
    }

    /// ⌥Tab, then Tab `steps` times, for the UX snapshots.
    public func focusOptionsForSelfTest(steps: Int) {
        focusToolOptions(nil)
        for _ in 0..<steps { _ = builtOptionsPanel?.handleKeyboard(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!) }
    }
}
