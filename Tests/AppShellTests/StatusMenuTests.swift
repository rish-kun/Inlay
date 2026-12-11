import AppKit
import Testing
@testable import AppShell
@testable import SnaplineUI

/// The real menu-bar item, clicked while another app is frontmost (`isAppActive` pins that down):
/// its dropdown takes the keyboard itself, without activating Inlay, and its rows run what they say.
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
    // Down past the thirteen rows above it (the two Record rows among them) and the separator to "Open File…", then Return.
    for _ in 0..<14 { #expect(key(125) == nil) }
    #expect(rows?.highlightedRow == 14)
    #expect(key(36) == nil && opened == 1 && !menu.popover.isShown && menu.popover.installedHooks == 0)
    // Opened again: Area Capture runs once the menu is off screen (after its 0.15 s pause).
    click()
    #expect(key(125) == nil && key(125) == nil && key(125) == nil && key(36) == nil && !menu.popover.isShown)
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

/// Typed keys at the open dropdown: a row's shortcut chooses it; a letter highlights the next row starting with it.
@Test @MainActor func statusMenuTakesShortcutsAndTypeSelect() {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    var opened = 0, shown = 0
    let menu = StatusMenu(settings: settings, perform: { _ in },
                          commands: .init(recognizeText: {}, openFile: { opened += 1 }, openFromClipboard: {}, showSettings: { shown += 1 }))
    defer { menu.remove() }
    menu.popover.isAppActive = { false }
    guard let button = menu.item.button, let action = button.action else { Issue.record("no status item button"); return }
    func click() { NSApp.sendAction(action, to: button.target, from: button) }
    func key(_ c: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        menu.popover.keyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                              characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
    }
    click()
    let rows = menu.popover.window?.contentView?.subviews.first as? SLMenuPanel
    #expect(key("r", 15) == nil && rows?.highlightedRow == 3)      // Repeat Area Capture
    #expect(key("r", 15) == nil && rows?.highlightedRow == 10)     // then Recognize Text/QR
    #expect(key("O", 31, [.command, .shift]) == nil && opened == 1 && !menu.popover.isShown)
    click()
    #expect(key(",", 43, .command) == nil && shown == 1 && !menu.popover.isShown)
}

/// Restore Previous and Clear Capture History show only while captures are kept, and Clear asks first.
@Test @MainActor func statusMenuHistoryRowsFollowTheSettingAndClearAsksFirst() {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    var restored = 0, cleared = 0, shown = 0
    let menu = StatusMenu(settings: settings, perform: { _ in },
                          commands: .init(recognizeText: {}, openFile: {}, openFromClipboard: {}, showSettings: { shown += 1 },
                                          restorePrevious: { restored += 1 }, clearHistory: { cleared += 1 }))
    defer { menu.remove() }
    menu.popover.isAppActive = { false }
    guard let button = menu.item.button, let action = button.action else { Issue.record("no status item button"); return }
    func click() { NSApp.sendAction(action, to: button.target, from: button) }
    func content() -> NSView? { menu.popover.window?.contentView?.subviews.first }
    // On: Restore Previous (row 18), then Clear Capture History… (19), which asks in the same popover.
    click()
    (content() as? SLMenuPanel)?.activate(row: 18)
    #expect(restored == 1 && !menu.popover.isShown)
    click()
    (content() as? SLMenuPanel)?.activate(row: 19)
    let confirm = content() as? ClearHistoryConfirmation
    #expect(confirm != nil && menu.popover.isShown && cleared == 0)
    confirm?.cancel.performPress()
    #expect(!menu.popover.isShown && cleared == 0)
    click()
    (content() as? SLMenuPanel)?.activate(row: 19)
    (content() as? ClearHistoryConfirmation)?.clear.performPress()
    #expect(!menu.popover.isShown && cleared == 1)
    // Off: both rows are gone (18 is the separator, 19 Settings…).
    settings.keepCaptureHistory = false
    click()
    (content() as? SLMenuPanel)?.activate(row: 18)
    #expect(menu.popover.isShown && restored == 1)
    (content() as? SLMenuPanel)?.activate(row: 19)
    #expect(shown == 1 && restored == 1 && cleared == 1)
}

/// A click on the menu-bar button while the dropdown is open closes it, even when that same click
/// already shut it (the dropdown loses the key window first) before the button's action runs.
@Test @MainActor func statusMenuClickThatClosedTheDropdownDoesNotReopenIt() {
    let now = ProcessInfo.processInfo.systemUptime
    func click(_ type: NSEvent.EventType, at t: TimeInterval) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: t, windowNumber: 0, context: nil,
                           eventNumber: 0, clickCount: 1, pressure: 1)
    }
    // Closed during this press: the action that follows is the same click, so it stays closed.
    #expect(StatusMenu.clickClosedIt(closedAt: now, event: click(.leftMouseDown, at: now - 0.01)))
    #expect(StatusMenu.clickClosedIt(closedAt: now - 0.1, event: click(.leftMouseUp, at: now)))
    // Closed long before (a menu row ran, or a click elsewhere): this click opens it again.
    #expect(!StatusMenu.clickClosedIt(closedAt: now - 5, event: click(.leftMouseDown, at: now)))
    #expect(!StatusMenu.clickClosedIt(closedAt: -.infinity, event: click(.leftMouseUp, at: now)))
    // Not a click (a hot key or VoiceOver press): never swallowed.
    #expect(!StatusMenu.clickClosedIt(closedAt: now, event: nil))
}
