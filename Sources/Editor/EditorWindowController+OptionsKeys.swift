import AppKit

extension EditorWindowController {
    /// View ▸ Focus Tool Options (⌥Tab): the keyboard goes into the options panel (← → between its
    /// controls, ↑ ↓ change a slider, Return or Space press); again, or Esc, gives it back to the
    /// canvas. Tab alone still copies the colour under the pointer.
    @objc func focusToolOptions(_ sender: Any?) {
        guard let p = builtOptionsPanel, !p.isHidden else { return }
        if p.hasKeyboard { return p.endKeyboard() }
        p.keyboardReturn = canvas
        p.onOtherKey = { [weak self] event in self?.handleKey(event) ?? false }
        p.beginKeyboard()
    }

    /// ⌥Tab, then → `steps` times, for the UX snapshots.
    public func focusOptionsForSelfTest(steps: Int) {
        focusToolOptions(nil)
        for _ in 0..<steps { _ = builtOptionsPanel?.handleKeyboard(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!) }
    }
}
