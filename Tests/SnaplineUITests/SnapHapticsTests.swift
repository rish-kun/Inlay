import CoreGraphics
import Testing
@testable import SnaplineUI

/// A haptic fires on the move into a snap target, never while it holds, never on leaving it.
@Test func snapTransitionFiresOnlyOnEnteringATarget() {
    var t = SnapTransition<Int>()
    // The pointer's path: nothing, onto window 1, inside it, straight onto window 2, off onto the
    // desktop (no tap), still off, back onto window 2 (it snaps again).
    let path: [Int?] = [nil, 1, 1, 1, 2, nil, nil, 2]
    let taps = path.map { t.update($0) }
    #expect(taps == [false, true, false, false, true, false, false, true])
    #expect(t.current == 2)
}

@Test func snapTransitionEnteredIsStateless() {
    #expect(SnapTransition<Int>.entered(from: nil, to: 4))
    #expect(SnapTransition<Int>.entered(from: 3, to: 4))
    #expect(!SnapTransition<Int>.entered(from: 4, to: 4))
    #expect(!SnapTransition<Int>.entered(from: 4, to: nil))
    #expect(!SnapTransition<Int>.entered(from: nil, to: nil))
}

/// A release counts as a snap only when an edge moved past the snapper's own rounding.
@Test func snapReleaseIgnoresRounding() {
    let drawn = CGRect(x: 10.4, y: 20.5, width: 99.7, height: 50.2)
    // What the snapper returns with no edge nearby: each edge rounded (or the rect unchanged).
    let rounded = CGRect(x: 10, y: 21, width: 100, height: 50)
    #expect(!SnapRelease.moved(drawn: drawn, snapped: rounded))
    #expect(!SnapRelease.moved(drawn: drawn, snapped: drawn))
    // One edge pulled 3 px onto a line in the image.
    #expect(SnapRelease.moved(drawn: drawn, snapped: CGRect(x: 7, y: 21, width: 103, height: 50)))
    // A rect drawn right to left is the same rect.
    #expect(!SnapRelease.moved(drawn: CGRect(x: 110, y: 70, width: -100, height: -50), snapped: CGRect(x: 10, y: 20, width: 100, height: 50)))
}

@Test @MainActor func hapticsFollowTheSetting() {
    let (perform, enabled) = (SLHaptics.perform, SLHaptics.isEnabled)
    defer { SLHaptics.perform = perform; SLHaptics.isEnabled = enabled }
    var taps = 0
    SLHaptics.perform = { taps += 1 }
    SLHaptics.isEnabled = true
    SLHaptics.snap()
    #expect(taps == 1)
    SLHaptics.isEnabled = false
    SLHaptics.snap()
    #expect(taps == 1)
}
