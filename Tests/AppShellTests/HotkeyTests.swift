import AppKit
import Carbon.HIToolbox
import Testing
@testable import AppShell

@Test func carbonModifiers() {
    let hk = Hotkey(keyCode: 0x1F, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)
    #expect(hk.carbonModifiers == UInt32(controlKey | optionKey | cmdKey))
    #expect(hk.displayString == "⌃⌥⌘O")
}

@Test func displayStringOrderAndNamedKeys() {
    #expect(Hotkey(keyCode: 0x12, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue).displayString == "⇧⌘1")
    #expect(Hotkey(keyCode: UInt32(kVK_F5), modifiers: NSEvent.ModifierFlags([.option]).rawValue).displayString == "⌥F5")
    #expect(Hotkey(keyCode: UInt32(kVK_Space), modifiers: NSEvent.ModifierFlags([.control]).rawValue).displayString == "⌃Space")
}

@Test func osStatusMapsToAlreadyTaken() {
    #expect(HotkeyCenter.mapStatus(OSStatus(eventHotKeyExistsErr)) == .alreadyTaken)
    #expect(HotkeyCenter.mapStatus(noErr) == nil)
    #expect(HotkeyCenter.mapStatus(OSStatus(-50)) == .registrationFailed(-50))
}

@Test @MainActor func duplicateHotkeyIsRejected() {
    let c = HotkeyCenter()
    let hk = Hotkey(keyCode: 0x13, modifiers: NSEvent.ModifierFlags([.command, .shift, .option, .control]).rawValue)
    #expect(c.register(hk, for: .area) == nil)
    #expect(c.register(hk, for: .fullscreen) == .alreadyTaken)
    c.unregister(.area)
    #expect(c.register(hk, for: .fullscreen) == nil)
    c.unregister(.fullscreen)
}
