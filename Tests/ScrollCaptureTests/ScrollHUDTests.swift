import AppKit
import Testing
@testable import ScrollCapture

// Without Accessibility, a scrolling capture falls back to manual scrolling, and its HUD says so
// every time, with a button that opens the setting; with it, the capture scrolls by itself.

@Test func autoScrollingFallsBackToManualWithoutAccessibility() {
    #expect(ScrollPlan.make(.auto(.down), trusted: { false }) == ScrollPlan(mode: .manual, needsAccessibility: true))
    #expect(ScrollPlan.make(.auto(.up), trusted: { false }) == ScrollPlan(mode: .manual, needsAccessibility: true))
    #expect(ScrollPlan.make(.auto(.down), trusted: { true }) == ScrollPlan(mode: .auto(.down), needsAccessibility: false))
    // Manual scrolling needs nothing, so it never asks.
    var asked = false
    #expect(ScrollPlan.make(.manual, trusted: { asked = true; return false }) == ScrollPlan(mode: .manual, needsAccessibility: false))
    #expect(!asked)
}

@Test @MainActor func theHUDShowsTheAccessibilityActionWhenItFallsBack() throws {
    var opened = 0, trusted = false
    let help = ScrollAccessibilityHelp(openSettings: { opened += 1 }, isTrusted: { trusted })
    let card = ScrollHUDCard(manual: true, status: "Scroll the page, then click Done", help: help, onDone: {}, onCancel: {})
    defer { card.close() }
    let notice = try #require(card.notice)
    #expect(notice.title.text == "Autoscroll needs Accessibility" && !notice.open.isHidden && notice.open.title == "Open Settings")
    notice.open.performPress()
    #expect(opened == 1)
    // Allowed meanwhile: the notice says the next capture scrolls, and the button goes.
    trusted = true
    notice.granted = true
    #expect(notice.open.isHidden && notice.title.text.contains("next capture"))

    // A capture that scrolls by itself (or was asked to be manual) shows no notice.
    let plain = ScrollHUDCard(manual: false, status: "Scrolling…", help: nil, onDone: {}, onCancel: {})
    #expect(plain.notice == nil)
}

/// With INLAY_UX_DIR set, draws the HUD's card with the notice, light and dark, for design review.
@Test @MainActor func renderScrollHUDNotice() throws {
    guard let dir = ProcessInfo.processInfo.environment["INLAY_UX_DIR"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: dir)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        for granted in [false, true] {
            let card = ScrollHUDCard(manual: true, status: "Scroll the page, then click Done",
                                     help: ScrollAccessibilityHelp(openSettings: {}, isTrusted: { false }), onDone: {}, onCancel: {})
            card.notice?.granted = granted
            card.update(height: 2_480, strip: nil, direction: .down)
            let m = SurfaceCard.shadowMargin
            card.frame = CGRect(x: 0, y: 0, width: ScrollHUD.sideWidth + 2 * m, height: 300 + 2 * m)
            let host = NSView(frame: card.frame.insetBy(dx: -12, dy: -12))
            host.wantsLayer = true
            host.layer?.backgroundColor = (look == .aqua ? NSColor(white: 0.86, alpha: 1) : NSColor(white: 0.12, alpha: 1)).cgColor
            card.frame.origin = CGPoint(x: 12, y: 12)
            host.addSubview(card)
            host.appearance = NSAppearance(named: look)
            host.layoutSubtreeIfNeeded()
            card.appear()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            NSAppearance(named: look)!.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
            try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "scroll-hud-\(granted ? "allowed" : "notice")-\(name).png"))
            card.close()
        }
    }
}
