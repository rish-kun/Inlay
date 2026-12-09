import AppKit
import Testing
import Overlay
@testable import AppShell

@Test func countdownCountsDownAndEscCancelsOnlyWhileCounting() {
    var t = CountdownTimer(seconds: 3)
    var shown: [Int] = []
    while let n = t.remaining { shown.append(n); t.tick() }
    #expect(shown == [3, 2, 1] && t.state == .finished)
    t.cancel()
    #expect(t.state == .finished)   // too late to cancel
    var c = CountdownTimer(seconds: 5)
    c.tick()
    c.cancel()
    #expect(c.state == .cancelled && c.remaining == nil)
    c.tick()
    #expect(c.state == .cancelled)
    #expect(CountdownTimer(seconds: 0).state == .finished)
}

@Test @MainActor func captureSettingsDefaultsAndLimits() {
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    #expect(s.windowShadow && s.windowPadding == 0 && !s.hideDesktopIcons && !s.crosshairLines && s.allInOneMode == .area)
    #expect(s.hotkeys[.allInOne]?.displayString == "⇧⌘6")
    s.windowPadding = 500
    #expect(s.windowPadding == 100)
    s.allInOneMode = .scrolling
    #expect(s.allInOneMode == .scrolling)
}
