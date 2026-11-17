import AppKit
import Testing
@testable import AppShell

@Test @MainActor func defaults() {
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    #expect(s.afterCaptureCopy && s.afterCaptureShow && !s.afterCaptureSave)
    #expect(s.fileNameTemplate == "SCR-%Y%m%d-%T")
    #expect(s.hotkeys[.area] == Hotkey(keyCode: 0x13, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue))
    #expect(s.hotkeys[.fullscreen] == Hotkey(keyCode: 0x12, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue))
    #expect(s.hotkeys[.ocr]?.displayString == "⌃⌥⌘O")
    #expect(s.ocrLanguage == nil && !s.ocrRemoveLineBreaks)
    #expect(s.saveFormat == .auto && s.areaPresentation == .thumbnail && s.thumbnailHide == .auto)
    #expect(s.captureCursor == .exclude && s.windowBackground == .transparent && s.escCopies)
    #expect(!s.hideMenuBarIcon && !s.launchAtLogin && !s.downscaleRetina && s.lastArea == nil)
    #expect(s.extendedCanvas == .imageBackground && s.editorPreferences.extendedCanvas == .imageBackground)
}

@Test @MainActor func roundTripsLastArea() {
    let d = UserDefaults(suiteName: "t-\(UUID())")!
    Settings(defaults: d).lastArea = StoredArea(cgRect: CGRect(x: 10, y: 20, width: 300, height: 200), displayID: 7)
    #expect(Settings(defaults: d).lastArea?.cgRect.width == 300)
}

@Test @MainActor func roundTripsHotkeysAndEnums() {
    let d = UserDefaults(suiteName: "t-\(UUID())")!
    let a = Settings(defaults: d)
    a.hotkeys[.ocr] = Hotkey(keyCode: 0x1F, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)
    a.saveFormat = .heic
    a.saveFolder = URL(fileURLWithPath: "/tmp/x y")
    let b = Settings(defaults: d)
    #expect(b.hotkeys[.ocr]?.keyCode == 0x1F && b.saveFormat == .heic && b.saveFolder.path == "/tmp/x y")
}

@Test @MainActor func settersPostDidChange() {
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    final class Flag: @unchecked Sendable { var fired = false }
    let flag = Flag()
    let token = NotificationCenter.default.addObserver(forName: Settings.didChange, object: s, queue: nil) { _ in flag.fired = true }
    s.escCopies = false
    NotificationCenter.default.removeObserver(token)
    #expect(flag.fired)
}

@Test @MainActor func phase1HotkeysGainTheOCRDefault() {
    // A phase 1 user who customised hotkeys: the stored set has no OCR entry and no known-actions list.
    let d = UserDefaults(suiteName: "t-\(UUID())")!
    let custom: [HotkeyAction: Hotkey] = [.area: Hotkey(keyCode: 0x14, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)]
    d.set(try! JSONEncoder().encode(custom), forKey: "hotkeys")
    let s = Settings(defaults: d)
    #expect(s.hotkeys[.ocr]?.displayString == "⌃⌥⌘O")
    #expect(s.hotkeys[.area]?.keyCode == 0x14 && s.hotkeys[.fullscreen] == nil)   // their choices stay
    // Clearing OCR now sticks.
    s.hotkeys[.ocr] = nil
    #expect(Settings(defaults: d).hotkeys[.ocr] == nil)
}

@Test @MainActor func scrollSettingsDefaultAndClamp() {
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    #expect(s.scrollMaxHeight == 20_000 && s.scrollSpeed == 2)
    #expect(s.hotkeys[.scrolling] == nil && s.hotkeys[.manualScrolling] == nil)
    s.scrollMaxHeight = 50
    #expect(s.scrollMaxHeight == 1_000)
    s.scrollMaxHeight = 900_000
    #expect(s.scrollMaxHeight == 200_000)
    s.scrollSpeed = 9
    #expect(s.scrollSpeed == 3)
}

@Test @MainActor func temporaryHotkeysRegisterAndRelease() {
    let c = HotkeyCenter()
    // F19 with ⌃⌥⇧⌘: nothing else will hold it.
    guard let id = c.registerTemporary(keyCode: 0x50, modifiers: UInt32(0x1B00), {}) else { Issue.record(); return }
    #expect(id >= 1000)
    c.unregisterTemporary(id)
}
