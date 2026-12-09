import CoreGraphics
import Capture
import Testing
@testable import ScrollCapture

private let display = DisplayInfo(id: 1, appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2, safeTopInset: 0)

@MainActor private func session(sent: @escaping @MainActor (CGFloat) -> Void) -> ScrollSession {
    let s = ScrollSession(region: CGRect(x: 100, y: 100, width: 400, height: 300), display: display, mode: .auto(.down), maxHeight: 20_000, speed: 2)
    s.scrollDriver = sent
    return s
}

/// Every synthetic scroll (steps and rollbacks alike) goes through one check made right before it
/// is sent: once Stop or Esc has been pressed during a wait, nothing more is sent.
@Test @MainActor func noScrollIsSentOnceTheCaptureIsStopped() {
    var sent: [CGFloat] = []
    let running = session { sent.append($0) }
    #expect(running.dispatch(by: -120) == nil)
    #expect(sent == [-120])

    let finished = session { sent.append($0) }
    finished.finish()
    #expect(finished.dispatch(by: 120) == .stopped)
    let cancelled = session { sent.append($0) }
    cancelled.cancel()
    #expect(cancelled.dispatch(by: 120) == .stopped)
    #expect(sent == [-120])
}

@Test func holdsAreCheckedInOrderAndTheWindowListOnlyWhenNeeded() {
    var read = 0
    func target(_ same: Bool) -> Bool { read += 1; return same }
    #expect(ScrollHold.check(stopped: true, pointerOverRegion: false, targetUnchanged: target(false)) == .stopped)
    #expect(ScrollHold.check(stopped: false, pointerOverRegion: false, targetUnchanged: target(false)) == .pointerAway)
    #expect(read == 0)
    #expect(ScrollHold.check(stopped: false, pointerOverRegion: true, targetUnchanged: target(false)) == .targetChanged)
    #expect(ScrollHold.check(stopped: false, pointerOverRegion: true, targetUnchanged: target(true)) == nil)
    #expect(read == 2)
}

@Test func theTargetIsTheFrontmostOtherWindowUnderThePointer() {
    let me: pid_t = 10
    let hud = ScrollTarget(id: 1, pid: me, bounds: CGRect(x: 96, y: 96, width: 408, height: 308))
    let alert = ScrollTarget(id: 2, pid: 20, bounds: CGRect(x: 600, y: 100, width: 200, height: 200))
    let page = ScrollTarget(id: 3, pid: 30, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
    let p = CGPoint(x: 300, y: 250)
    // Our own HUD frame over the region lets events through; the alert isn't under the pointer.
    #expect(ScrollTarget.topmost(at: p, in: [hud, alert, page], excluding: me) == page)

    // Another window on top, the page moved, or gone (a Space switch): scrolling holds.
    let cover = ScrollTarget(id: 4, pid: 40, bounds: CGRect(x: 200, y: 200, width: 300, height: 200))
    #expect(!ScrollTarget.unchanged(start: page, now: ScrollTarget.topmost(at: p, in: [cover, page], excluding: me)))
    let moved = ScrollTarget(id: 3, pid: 30, bounds: CGRect(x: 40, y: 0, width: 800, height: 600))
    #expect(!ScrollTarget.unchanged(start: page, now: moved))
    #expect(!ScrollTarget.unchanged(start: page, now: nil))
    #expect(ScrollTarget.unchanged(start: page, now: page))
    // Nothing known at the start: nothing to hold for.
    #expect(ScrollTarget.unchanged(start: nil, now: cover))
}
