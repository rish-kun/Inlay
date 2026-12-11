import AppKit
import Testing
@testable import Pin

// See-through pins: opacity steps, nudges, and the click-through way back that exists only while
// it's needed.

@Test func opacityClampsAndSnapsToWholePercents() {
    #expect(PinGeometry.clampedOpacity(0) == 0.1)
    #expect(PinGeometry.clampedOpacity(1.7) == 1)
    #expect(PinGeometry.clampedOpacity(0.456) == 0.46)
    #expect(PinGeometry.clampedOpacity(.nan) == 1)
    #expect(PinOptions(opacity: 0.02).opacity == 0.1)
}

@Test func digitsSetOpacityAsInDesignTools() {
    #expect(PinGeometry.opacity(forDigit: "1") == 0.1)
    #expect(PinGeometry.opacity(forDigit: "5") == 0.5)
    #expect(PinGeometry.opacity(forDigit: "0") == 1)
    #expect(PinGeometry.opacity(forDigit: "a") == nil)
    #expect(PinGeometry.opacity(forDigit: "٣") == nil)   // Arabic-Indic three: not the number row
}

@Test func optionScrollSteps() {
    // A wheel notch is 5%; a trackpad's 10 points are 5% too; both stop at the ends.
    #expect(PinGeometry.opacity(0.5, scrolledBy: 1, precise: false) == 0.55)
    #expect(PinGeometry.opacity(0.5, scrolledBy: -10, precise: true) == 0.45)
    #expect(PinGeometry.opacity(0.98, scrolledBy: 3, precise: false) == 1)
    #expect(PinGeometry.opacity(0.12, scrolledBy: -3, precise: false) == 0.1)
    #expect(PinGeometry.opacityLabel(0.4) == "Opacity 40%")
}

@Test func nudgesMoveOneOrTenPoints() {
    let o = CGPoint(x: 100, y: 200)
    #expect(PinGeometry.nudged(o, .left, shift: false) == CGPoint(x: 99, y: 200))
    #expect(PinGeometry.nudged(o, .right, shift: true) == CGPoint(x: 110, y: 200))
    // AppKit's y grows upward: up is +y.
    #expect(PinGeometry.nudged(o, .up, shift: false) == CGPoint(x: 100, y: 201))
    #expect(PinGeometry.nudged(o, .down, shift: true) == CGPoint(x: 100, y: 190))
    #expect(PinGeometry.direction(keyCode: 123) == .left && PinGeometry.direction(keyCode: 126) == .up)
    #expect(PinGeometry.direction(keyCode: 0) == nil)
}

@Test func cliCoordinatesFlipAgainstTheMainDisplay() {
    let appKit = CGRect(x: 10, y: 700, width: 200, height: 100)
    let cli = PinGeometry.flipped(appKit, mainHeight: 900)
    #expect(cli == CGRect(x: 10, y: 100, width: 200, height: 100))
    #expect(PinGeometry.flipped(cli, mainHeight: 900) == appKit)
}

/// Counts grabs and releases of the way-back shortcut.
@MainActor private final class FakeHotkeys {
    var held: Set<UInt32> = []
    var grabs = 0
    var next: UInt32 = 1000
    var action: (@MainActor () -> Void)?
    func install(on w: PinWayBack) {
        w.installsMonitors = false
        w.grab = { [unowned self] a in grabs += 1; action = a; next += 1; held.insert(next); return next }
        w.release = { [unowned self] id in held.remove(id) }
    }
}

@Test @MainActor func wayBackShortcutIsHeldOnlyWhileNeeded() {
    let w = PinWayBack()
    let keys = FakeHotkeys()
    keys.install(on: w)
    w.update(needed: false)
    #expect(keys.grabs == 0 && !w.isActive)
    w.update(needed: true)
    w.update(needed: true)
    #expect(keys.grabs == 1 && keys.held.count == 1 && w.token != nil)
    w.update(needed: false)
    #expect(keys.held.isEmpty && w.token == nil && !w.isActive)
}

@Test @MainActor func wayBackRetriesAShortcutAnotherAppHeld() {
    let w = PinWayBack()
    w.installsMonitors = false
    var free = false
    w.grab = { _ in free ? 7 : nil }
    w.release = { _ in }
    w.update(needed: true)
    #expect(w.isActive && w.token == nil)
    free = true
    w.update(needed: true)
    #expect(w.token == 7)
}

private func image() -> CGImage {
    let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    return ctx.makeImage()!
}

@Test @MainActor func clickThroughPinsHoldTheWayBackAndTheShortcutRestoresThem() {
    _ = NSApplication.shared
    let m = PinManager()
    m.showsWindows = false
    let keys = FakeHotkeys()
    keys.install(on: m.wayBack)
    let actions = PinActions(edit: { _, _ in }, fileName: { "x" })
    m.defaults = { PinOptions(opacity: 0.4, clickThrough: false) }
    let a = m.pin(image(), scale: 1, at: CGRect(x: 100, y: 100, width: 40, height: 20), actions: actions)
    #expect(a.id == "p1" && a.opacity == 0.4 && !a.clickThrough && a.window?.ignoresMouseEvents == false)
    #expect(keys.grabs == 0)

    // `doc pin --click-through`: this pin only; the defaults are back after.
    var b: PinWindowController!
    m.with(PinOptions(opacity: 1, clickThrough: true)) { b = m.pin(image(), scale: 1, actions: actions) }
    #expect(b.id == "p2" && b.clickThrough && b.window?.ignoresMouseEvents == true)
    #expect(keys.grabs == 1 && keys.held.count == 1)
    a.setClickThrough(true, announce: false)
    #expect(keys.grabs == 1)   // still the one grab

    // ⌘ over b makes it take the mouse; let go, it passes clicks again.
    let inside = CGPoint(x: b.window!.frame.midX, y: b.window!.frame.midY)
    m.peek(at: inside, command: true)
    #expect(b.peeking && b.window?.ignoresMouseEvents == false && !a.peeking)
    m.peek(at: inside, command: false)
    #expect(!b.peeking && b.window?.ignoresMouseEvents == true)

    // The shortcut: every pin clickable, and the shortcut given back.
    keys.action?()
    #expect(!a.clickThrough && !b.clickThrough && keys.held.isEmpty)

    // Opacity, lock and nudge persist for the pin's life; closing lets it go.
    b.setOpacity(0.25, announce: false)
    b.setLocked(true, announce: false)
    #expect(b.opacity == 0.25 && b.locked && b.window?.isMovableByWindowBackground == false)
    b.setClickThrough(true, announce: false)
    #expect(keys.held.count == 1)
    b.close()
    #expect(m.pins.map(\.id) == ["p1"] && keys.held.isEmpty)
    m.closeAll()
    #expect(m.count == 0)
}
