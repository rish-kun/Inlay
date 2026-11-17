import AppKit
import Testing
@testable import AppShell
@testable import SnaplineUI

@MainActor private func freshSettings() -> Settings { Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!) }

@Test @MainActor func generalPaneWritesSettings() {
    let s = freshSettings()
    let pane = GeneralSettingsPane(settings: s)
    pane.saveAfterCapture.performPress()
    #expect(s.afterCaptureSave)
    pane.areaPresentation.select(1, fromUser: true)                  // Shottr order: Thumbnail, Editor
    #expect(s.areaPresentation == .editor)
    pane.areaPresentation.select(0, fromUser: true)
    #expect(s.areaPresentation == .thumbnail)
    pane.windowBackground.select(3, fromUser: true)
    #expect(s.windowBackground == .trimShadow)
    pane.windowBackground.select(0, fromUser: true)
    #expect(s.windowBackground == .wallpaper)
    pane.windowBackground.select(2, fromUser: true)
    #expect(s.windowBackground == .solid && !pane.solidColor.isHidden)
    pane.windowBackground.select(1, fromUser: true)
    #expect(s.windowBackground == .transparent && pane.solidColor.isHidden)
    pane.saveFormat.select(2, fromUser: true)
    #expect(s.saveFormat == .jpeg)
    pane.templateChanged("Shot-%Y")
    #expect(s.fileNameTemplate == "Shot-%Y" && pane.templatePreview.text.hasPrefix("Shot-20"))
}

@Test @MainActor func generalPaneReflectsCurrentSettings() {
    let s = freshSettings()
    s.captureCursor = .include
    s.escCopies = false
    let pane = GeneralSettingsPane(settings: s)
    #expect(pane.captureCursor.selectedIndex == CaptureCursor.allCases.firstIndex(of: .include))
    #expect(!pane.escCopies.isOn)
}

@Test @MainActor func hotkeysPaneRejectsDuplicates() {
    let s = freshSettings()
    let pane = HotkeysSettingsPane(settings: s, hotkeys: nil)
    let taken = s.hotkeys[.fullscreen]!
    #expect(pane.assign(taken, to: .area) == .alreadyTaken)
    #expect(s.hotkeys[.area] == Settings.defaultHotkeys[.area])
    #expect(pane.errorText(for: .area) == "Already in use")
}

@Test @MainActor func hotkeysPaneAssignsAndClears() {
    let s = freshSettings()
    let pane = HotkeysSettingsPane(settings: s, hotkeys: nil)
    let hk = Hotkey(keyCode: 0x14, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)
    #expect(pane.assign(hk, to: .delayed) == nil && s.hotkeys[.delayed] == hk)
    #expect(pane.assign(nil, to: .area) == nil && s.hotkeys[.area] == nil)
    #expect(pane.errorText(for: .delayed) == nil)
}

@Test @MainActor func advancedPaneWritesSettings() {
    let s = freshSettings()
    let pane = AdvancedSettingsPane(settings: s)
    pane.colorFormat.select(2, fromUser: true)
    #expect(s.colorFormat == .cssRGBA)
    pane.colorFormat.select(4, fromUser: true)
    #expect(s.colorFormat == .oklch)
    pane.contrast.select(1, fromUser: true)
    #expect(s.contrastMode == .apca)
    pane.convertToSRGB.performPress()
    #expect(!s.convertToSRGB)
    #expect(s.extendedCanvas == .imageBackground && pane.extendedCanvas.selectedIndex == 0)
    pane.extendedCanvas.select(1, fromUser: true)
    #expect(s.extendedCanvas == .transparent && s.editorPreferences.extendedCanvas == .transparent)
    #expect(AdvancedSettingsPane(settings: s).extendedCanvas.selectedIndex == 1)
    pane.ocrLanguage.select(1, fromUser: true)
    #expect(s.ocrLanguage == "en-US")
    pane.ocrLanguage.select(0, fromUser: true)
    #expect(s.ocrLanguage == nil)
    pane.removeLineBreaks.performPress()
    #expect(s.ocrRemoveLineBreaks)
}

@Test @MainActor func generalPaneScrollingOptions() {
    let s = freshSettings()
    let pane = GeneralSettingsPane(settings: s)
    #expect(pane.scrollMaxHeight.stringValue == 20_000.formatted() && pane.scrollSpeed.step == 2)
    pane.scrollMaxHeight.commitForTesting("50 000")
    #expect(s.scrollMaxHeight == 50_000)
    pane.scrollMaxHeight.commitForTesting("12")
    #expect(s.scrollMaxHeight == 1_000 && pane.scrollMaxHeight.stringValue == 1_000.formatted())
    pane.scrollSpeed.setStepFromUser(0)
    #expect(s.scrollSpeed == 0)
}

@Test @MainActor func hotkeysPaneListsTheNewActions() {
    let actions = HotkeysSettingsPane.actions.map(\.0)
    #expect(actions.contains(.ocr) && actions.contains(.scrolling) && actions.contains(.scrollingUp) && actions.contains(.manualScrolling))
}

@Test @MainActor func advancedPaneKeepsOrClearsCaptureHistory() {
    let s = freshSettings()
    var cleared = 0
    let pane = AdvancedSettingsPane(settings: s, clearHistory: { cleared += 1 })
    // In a window off screen: the confirmation is a popover beside the button.
    let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = pane
    defer { pane.confirmation.close(); window.close() }
    #expect(pane.keepHistory.isOn && s.keepCaptureHistory && pane.clearHistory.isEnabled)
    // Clear asks first: Cancel keeps everything; Clear clears.
    func confirmation() -> ClearHistoryConfirmation? { pane.confirmation.window?.contentView?.subviews.first as? ClearHistoryConfirmation }
    pane.clearHistory.performPress()
    #expect(pane.confirmation.isShown && cleared == 0)
    confirmation()?.cancel.performPress()
    #expect(!pane.confirmation.isShown && cleared == 0)
    pane.clearHistory.performPress()
    confirmation()?.clear.performPress()
    #expect(!pane.confirmation.isShown && cleared == 1 && s.keepCaptureHistory)
    // Turning it off forgets what's kept, at once, and the button has nothing left to clear;
    // turning it back on clears nothing.
    pane.keepHistory.performPress()
    #expect(!s.keepCaptureHistory && cleared == 2 && !pane.clearHistory.isEnabled)
    pane.clearHistory.performPress()
    #expect(!pane.confirmation.isShown && cleared == 2)
    pane.keepHistory.performPress()
    #expect(s.keepCaptureHistory && cleared == 2 && pane.clearHistory.isEnabled)
}

// Round 12: the Clear confirmation from the keyboard and VoiceOver. Tab rings Cancel, Space presses
// it (nothing cleared); Shift-Tab from none rings Clear; Return always clears; the buttons are buttons.
@Test @MainActor func clearConfirmationTakesTabSpaceAndVoiceOver() {
    let s = freshSettings()
    var cleared = 0
    let pane = AdvancedSettingsPane(settings: s, clearHistory: { cleared += 1 })
    let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = pane
    defer { pane.confirmation.close(); window.close() }
    func confirmation() -> ClearHistoryConfirmation? { pane.confirmation.window?.contentView?.subviews.first as? ClearHistoryConfirmation }
    func key(_ code: UInt16, shift: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }
    pane.clearHistory.performPress()
    guard let c = confirmation() else { Issue.record("no confirmation"); return }
    #expect(c.isAccessibilityElement() && c.accessibilityLabel() == "Clear capture history?")
    #expect(c.cancel.isAccessibilityElement() && c.cancel.accessibilityRole() == .button && c.cancel.accessibilityLabel() == "Cancel")
    #expect(c.popoverKeyDown(key(49)) == false)                       // Space with nothing ringed: not used
    #expect(c.popoverKeyDown(key(48)) && c.focused === c.cancel && c.cancel.showsKeyFocus && !c.clear.showsKeyFocus)
    #expect(c.popoverKeyDown(key(48)) && c.focused === c.clear)       // Tab again: the other one
    #expect(c.popoverKeyDown(key(48, shift: true)) && c.focused === c.cancel)
    #expect(c.popoverKeyDown(key(49)) && !pane.confirmation.isShown && cleared == 0)   // Space on Cancel: kept
    pane.clearHistory.performPress()
    guard let d = confirmation() else { Issue.record("no confirmation"); return }
    #expect(d.popoverKeyDown(key(48, shift: true)) && d.focused === d.clear)
    #expect(d.popoverKeyDown(key(48)) && d.focused === d.cancel)
    #expect(d.popoverKeyDown(key(36)) && cleared == 1)                // Return: the default button, whatever is ringed
    pane.clearHistory.performPress()
    #expect(confirmation()?.clear.accessibilityPerformPress() == true && cleared == 2)
}
