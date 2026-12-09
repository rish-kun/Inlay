import AppKit
import Testing
import TestSupport
@testable import Editor

// The post-capture card stack: its layout, its cap and order, Esc through it, auto-close with the
// hover pause, and the swipe's thresholds. The panel is global, so the panel tests are synchronous.

// MARK: - Pure

@Test func olderCardsPeekPastTheFrontOneAndOnlyTwoShow() {
    let front = CGRect(x: 800, y: 100, width: 202, height: 180)
    let sizes = Array(repeating: front.size, count: 4)
    let slots = ThumbnailStackLayout.collapsed(sizes: sizes, front: front, direction: .up)
    #expect(slots[0] == .init(frame: front))
    // Each one back sits `peek` further past the front card's top edge, a step smaller.
    #expect(slots[1].frame.maxY == front.maxY + ThumbnailStackLayout.peek && slots[1].scale < 1 && slots[1].alpha == 1)
    #expect(slots[2].frame.maxY == front.maxY + 2 * ThumbnailStackLayout.peek && slots[2].scale < slots[1].scale)
    #expect(slots[3].alpha == 0 && slots[3].frame.maxY == slots[2].frame.maxY)
    // Fanned out with no room above: the column closes up but stays in order, inside the screen.
    let vf = CGRect(x: 0, y: 0, width: 1920, height: 500)
    let fan = ThumbnailStackLayout.expanded(sizes: sizes, front: front, direction: .up, visibleFrame: vf)
    #expect(zip(fan, fan.dropFirst()).allSatisfy { $1.frame.minY > $0.frame.minY })
    #expect(fan.allSatisfy { $0.frame.maxY <= vf.maxY - ThumbnailStackLayout.margin + 0.5 })
}

@Test func aSwipeGoesWhenFarOrFlickedAndSpringsBackOtherwise() {
    let w: CGFloat = 202
    #expect(ThumbnailSwipe.outcome(offset: 0.4 * w, velocity: 0, width: w) == .dismiss(direction: 1))
    #expect(ThumbnailSwipe.outcome(offset: -0.2 * w, velocity: 0, width: w) == .restore)
    // A short, fast flick sends it; a twitch doesn't; thrown back the other way, it stays.
    #expect(ThumbnailSwipe.outcome(offset: -20, velocity: -800, width: w) == .dismiss(direction: -1))
    #expect(ThumbnailSwipe.outcome(offset: 5, velocity: 1000, width: w) == .restore)
    #expect(ThumbnailSwipe.outcome(offset: 0.5 * w, velocity: -800, width: w) == .restore)
}

// MARK: - Panel

/// Hot keys that remember their actions, so a test can press one.
@MainActor private final class PressableKeys {
    var actions: [UInt32: (code: UInt32, action: @MainActor () -> Void)] = [:]
    private var next: UInt32 = 0
    var grab: ThumbnailKeyGrab {
        ThumbnailKeyGrab(grab: { [unowned self] code, action in next += 1; actions[next] = (code, action); return next },
                         release: { [unowned self] in actions[$0] = nil })
    }
    func press(_ code: UInt32) { actions.values.first { $0.code == code }?.action() }
}

/// Somewhere on the main screen well away from the pointer, so a card shown there isn't hovered.
@MainActor private func anchorAwayFromPointer() -> CGPoint {
    let vf = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let p = NSEvent.mouseLocation
    return CGPoint(x: p.x < vf.midX ? vf.maxX - 300 : vf.minX + 300, y: p.y < vf.midY ? vf.maxY - 300 : vf.minY + 300)
}

@MainActor private func showStacked(_ clock: ManualClock, keys: ThumbnailKeyGrab? = nil, autoClose: ThumbnailAutoClose = .never,
                                    hide: ThumbnailHide = .manual, closed: (@MainActor () -> Void)? = nil,
                                    edited: (@MainActor () -> Void)? = nil) -> ThumbnailPanel {
    ThumbnailPanel.clock = clock
    ThumbnailPanel.keyGrab = keys
    ThumbnailPanel.accessibilityTrusted = { false }
    ThumbnailPanel.show(image: TestImages.solid(width: 400, height: 300, rgba: (1, 2, 3, 255)), scale: 1, anchor: anchorAwayFromPointer(),
                        hide: hide, autoClose: autoClose, stacks: true, fileName: { "x" },
                        actions: ThumbnailActions(edit: edited ?? {}, copy: {}, save: {}, close: closed ?? {}))
    let card = ThumbnailPanel.currentPanel!
    card.firstFrameDone()
    return card
}

@MainActor private func resetStack() {
    ThumbnailPanel.dismiss()
    ThumbnailPanel.clock = .system
    ThumbnailPanel.keyGrab = nil
    ThumbnailPanel.accessibilityTrusted = { AXIsProcessTrusted() }
}

@MainActor @Test func aStackKeepsTheFiveNewestWithTheNewestInFront() {
    let clock = ManualClock()
    defer { resetStack() }
    let shown = (0..<6).map { _ in showStacked(clock) }
    #expect(ThumbnailPanel.count == ThumbnailStackLayout.cap)
    #expect(ThumbnailPanel.stack.map(ObjectIdentifier.init) == shown.dropFirst().map(ObjectIdentifier.init))
    #expect(ThumbnailPanel.currentPanel === shown.last)
    // Without stacking (the editor's own Add Capture, say), a new card replaces them all.
    ThumbnailPanel.show(image: TestImages.solid(width: 40, height: 30, rgba: (1, 2, 3, 255)), scale: 1, anchor: anchorAwayFromPointer(),
                        hide: .manual, fileName: { "x" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    #expect(ThumbnailPanel.count == 1)
}

@MainActor @Test func escClosesTheStackCardByCardAndTheKeysMoveBack() {
    let keys = PressableKeys(), clock = ManualClock()
    defer { resetStack() }
    var closes = 0
    let older = showStacked(clock, keys: keys.grab) { closes += 1 }
    let newer = showStacked(clock, keys: keys.grab) { closes += 1 }
    // Only the newest card holds Return and Esc.
    #expect(newer.holdsKeys && !older.holdsKeys && keys.actions.count == ThumbnailPanel.keyCodes.count)
    keys.press(53)
    #expect(closes == 1 && ThumbnailPanel.currentPanel === older && older.holdsKeys)
    keys.press(53)
    #expect(closes == 2 && ThumbnailPanel.count == 0 && keys.actions.isEmpty)
}

@MainActor @Test func autoCloseWaitsWhileThePointerIsOnTheStack() {
    let clock = ManualClock()
    defer { resetStack() }
    #expect(showStacked(clock).autoClose == nil)   // Never: no countdown at all
    ThumbnailPanel.dismiss()
    let card = showStacked(clock, autoClose: .fiveSeconds)
    clock.advance(.seconds(3))
    let view = ThumbnailPanel.currentView!
    let hover = view.trackingAreas.first { $0.userInfo == nil }!
    view.mouseEntered(with: crossing(.mouseEntered, hover))
    clock.advance(.seconds(60))
    #expect(ThumbnailPanel.count == 1 && card.autoClose?.isRunning == false)
    view.mouseExited(with: crossing(.mouseExited, hover))
    clock.advance(.milliseconds(1990))
    #expect(ThumbnailPanel.count == 1)
    clock.advance(.milliseconds(20))
    #expect(ThumbnailPanel.count == 0)
}

@MainActor @Test func aCaptureTakesTheStackOffScreenAndBringsItBack() {
    let keys = PressableKeys(), clock = ManualClock()
    defer { resetStack() }
    _ = showStacked(clock, keys: keys.grab)
    let front = showStacked(clock, keys: keys.grab)
    #expect(ThumbnailPanel.hideForCapture())
    #expect(!ThumbnailPanel.isShowing && ThumbnailPanel.stack.allSatisfy { !$0.window.isVisible } && keys.actions.isEmpty)
    ThumbnailPanel.restoreAfterCapture()
    #expect(ThumbnailPanel.isShowing && ThumbnailPanel.count == 2 && ThumbnailPanel.stack.allSatisfy { $0.window.isVisible })
    // Back settled: no short claim, so no keys until the pointer comes over a card.
    #expect(!front.holdsKeys && keys.actions.isEmpty)
}

/// A real enter or exit event for `area`, as AppKit sends it (the event carries the area).
@MainActor private func crossing(_ type: NSEvent.EventType, _ area: NSTrackingArea) -> NSEvent {
    NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                           trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)!
}

/// A press and release at `p` (screen points) in `window`, through `NSApp.sendEvent` as AppKit
/// delivers a click; `count` is the click's place in a double or triple click.
@MainActor private func click(_ window: NSWindow, at p: CGPoint, count: Int = 1) {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: p), modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
    }
}

/// A point on the card's image.
@MainActor private func onImage(_ card: ThumbnailPanel) -> CGPoint { CGPoint(x: card.home.midX, y: card.home.maxY - 30) }

@MainActor @Test func aDoubleClickOnTheFrontCardOpensItAloneNotTheCardThatTakesItsPlace() {
    let clock = ManualClock()
    defer { resetStack() }
    var edited: [Int] = []
    let older = showStacked(clock, edited: { edited.append(0) })
    let newer = showStacked(clock, edited: { edited.append(1) })
    let spot = onImage(newer)
    click(newer.window, at: spot)
    // The double click's second press lands where the front card was, now the older card's place.
    click(older.window, at: spot, count: 2)
    #expect(edited == [1] && ThumbnailPanel.currentPanel === older)
}

@MainActor @Test func aClickOnACardOnItsWayOutIsNoClickOutsideTheStack() {
    let clock = ManualClock()
    defer { resetStack() }
    _ = showStacked(clock, hide: .auto)
    let front = showStacked(clock, hide: .auto)
    clock.advance(.seconds(2))   // both settled: a click outside closes the lot
    front.cardView.closeBadge.performPress()   // fades out
    #expect(ThumbnailPanel.count == 1 && front.window.isVisible && front.window.ignoresMouseEvents)
    click(front.window, at: onImage(front))
    #expect(ThumbnailPanel.count == 1)
}

@MainActor @Test func aClickOnTheFoldedStacksPeeksFansItOutAndAFannedBackCardOpens() {
    let clock = ManualClock()
    defer { resetStack() }
    var edited: [Int] = []
    let back = showStacked(clock, edited: { edited.append(0) })
    let front = showStacked(clock, edited: { edited.append(1) })
    ThumbnailPanel.relayout(animated: false)
    // The stack grows up or down with the room on screen (the cards sit away from the real
    // pointer, so either can happen): the peeks are just past the front card's edge on that side.
    let peekY = back.home.maxY > front.home.maxY ? front.home.maxY + 3 : front.home.minY - 3
    // Its peek, past the front card's edge: the click fans the stack out and opens nothing.
    click(back.window, at: CGPoint(x: back.home.midX, y: peekY))
    #expect(ThumbnailPanel.expanded && edited.isEmpty)
    // The pointer isn't on it, so it folds back; the front card's peek strip fans it out too.
    clock.advance(ThumbnailPanel.collapseDelay)
    #expect(!ThumbnailPanel.expanded)
    click(front.window, at: CGPoint(x: front.home.midX, y: peekY))
    #expect(ThumbnailPanel.expanded && edited.isEmpty)
    // Fanned out, the back card is whole and a click on it opens it.
    ThumbnailPanel.relayout(animated: false)
    click(back.window, at: onImage(back))
    #expect(edited == [0] && ThumbnailPanel.currentPanel === front)
}
