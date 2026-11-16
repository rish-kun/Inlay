import AppKit
import Testing
@testable import AppShell
@testable import SnaplineUI

/// The real menu-bar item, clicked while another app is frontmost (`isAppActive` pins that down):
/// its dropdown takes the keyboard itself, without activating Snapline, and its rows run what they say.
@Test @MainActor func statusMenuOpenedWhileAnotherAppIsActiveTakesTheKeyboardAndRunsTheChosenRow() async {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    var captures: [String] = []
    var opened = 0
    let menu = StatusMenu(settings: settings, perform: { captures.append("\($0)") },
                          commands: .init(recognizeText: {}, openFile: { opened += 1 }, openFromClipboard: {}, showSettings: {}))
    defer { menu.remove() }
    menu.popover.isAppActive = { false }
    guard let button = menu.item.button, let action = button.action else { Issue.record("no status item button"); return }
    // The click goes through the item's own target and action. (`performClick` would run the status
    // button's click tracking, which stops the main run loop of a process that isn't an app.)
    func click() { NSApp.sendAction(action, to: button.target, from: button) }
    func key(_ code: UInt16) -> NSEvent? {
        menu.popover.keyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                              characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
    }
    // The menu-bar item's window can never be key, so the dropdown's own panel takes the keyboard.
    #expect(button.window?.canBecomeKey == false)
    click()
    let panel = menu.popover.window
    #expect(menu.popover.isShown && panel?.isKeyWindow == true && menu.popover.installedHooks == 5)
    let rows = panel?.contentView?.subviews.first as? SLMenuPanel
    #expect(rows?.highlightedRow == nil)
    // Return before any arrow key chooses nothing, and stops at the menu.
    #expect(key(36) == nil && menu.popover.isShown && opened == 0 && captures.isEmpty)
    // Down past the ten rows above it and the separator to "Open File…", then Return.
    for _ in 0..<11 { #expect(key(125) == nil) }
    #expect(rows?.highlightedRow == 11)
    #expect(key(36) == nil && opened == 1 && !menu.popover.isShown && menu.popover.installedHooks == 0)
    // Opened again: Area Capture runs once the menu is off screen (after its 0.15 s pause).
    click()
    #expect(key(125) == nil && key(125) == nil && key(36) == nil && !menu.popover.isShown)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(captures == ["area"])
    // A second click on the item, or Esc, closes it without running anything; so does the panel
    // losing the keyboard (a click in the other app).
    click()
    click()
    #expect(!menu.popover.isShown)
    click()
    #expect(key(53) == nil && !menu.popover.isShown)
    click()
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: menu.popover.window)
    #expect(!menu.popover.isShown && menu.popover.installedHooks == 0 && captures == ["area"] && opened == 1)
}
