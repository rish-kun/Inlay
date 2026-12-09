import CoreGraphics
import Testing
import TestSupport
@testable import ScrollCapture

@Test func pacerStartsAtTheSettingsSpeed() {
    for (speed, share) in zip(0...3, AutoScrollPacer.speedShares) {
        #expect(AutoScrollPacer(regionHeight: 400, speed: speed, maxHeight: 20_000).step == 400 * share)
    }
    // Out-of-range speeds are clamped.
    #expect(AutoScrollPacer(regionHeight: 400, speed: 9, maxHeight: 20_000).step == 300)
}

@Test func threeStillStepsInARowAreTheEnd() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 20_000)
    #expect(p.record(.moved(error: 1), height: 1000) == .scroll)
    #expect(p.record(.still, height: 1000) == .scroll)
    #expect(p.record(.still, height: 1000) == .scroll)
    #expect(p.record(.still, height: 1000) == .stop(.reachedEnd))
}

@Test func contentThatLoadsLateResetsTheEndCount() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 20_000)
    _ = p.record(.still, height: 1000)
    _ = p.record(.still, height: 1000)
    // More content arrived: the page moves again, and it takes three more still steps to stop.
    #expect(p.record(.moved(error: 1), height: 1400) == .scroll)
    #expect(p.record(.still, height: 1400) == .scroll)
    #expect(p.record(.still, height: 1400) == .scroll)
    #expect(p.record(.still, height: 1400) == .stop(.reachedEnd))
}

@Test func givesThePageLongerToLoadAfterStepsThatShowedNothingNew() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 20_000)
    #expect(p.graceBeforeStep == .zero)
    _ = p.record(.still, height: 1000)
    #expect(p.graceBeforeStep == .milliseconds(500))
    _ = p.record(.still, height: 1000)
    #expect(p.graceBeforeStep == .milliseconds(1200))
    // Content that arrived in the grace counts as movement: no grace before the next step.
    _ = p.record(.moved(error: 0), height: 1300)
    #expect(p.graceBeforeStep == .zero)
    #expect(p.settleTimeout == .milliseconds(700))
}

/// The end is never declared during a wait: after the longest grace the pacer asks for one more
/// step (a probe for content loaded below the view), and only that step coming back still ends it.
@Test func theEndIsDeclaredByAProbeAfterTheLongestGrace() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 20_000)
    #expect(p.record(.still, height: 1000) == .scroll)
    #expect(p.record(.still, height: 1000) == .scroll)
    #expect(p.graceBeforeStep == .milliseconds(1200))   // the longest grace, then the probe:
    #expect(p.record(.moved(error: 0.5), height: 1500) == .scroll)   // it found more
    #expect(p.record(.still, height: 1500) == .scroll)
    #expect(p.record(.still, height: 1500) == .scroll)
    #expect(p.record(.still, height: 1500) == .stop(.reachedEnd))   // this probe found nothing
}

@Test func uncertainMatchesSlowDownAndConfidentOnesRecover() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 3, maxHeight: 20_000)
    #expect(p.step == 300)
    _ = p.record(.moved(error: 4.5), height: 1000)
    #expect(p.step == 210)
    _ = p.record(.moved(error: 5), height: 1100)
    #expect(abs(p.step - 147) < 1e-9)
    // Never below 15% of the region.
    for _ in 0..<5 { _ = p.record(.moved(error: 5.5), height: 1200) }
    #expect(p.step == 60)
    // Confident matches grow it back, up to the Settings speed's step.
    for _ in 0..<10 { _ = p.record(.moved(error: 0.5), height: 1300) }
    #expect(p.step == 300)
}

@Test func lostStepsAreUndoneAndHalvedThenGiveUp() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 20_000)
    #expect(p.record(.lost, height: 1000) == .undoAndRetry)
    #expect(p.step == 120)
    #expect(p.record(.lost, height: 1000) == .undoAndRetry)
    #expect(p.step == 60)
    // A match in between starts the count again.
    _ = p.record(.moved(error: 1), height: 1100)
    for _ in 0..<4 { #expect(p.record(.lost, height: 1100) == .undoAndRetry) }
    #expect(p.record(.lost, height: 1100) == .stop(.lostTrack))
}

@Test func maxHeightStopsWhateverHappened() {
    var p = AutoScrollPacer(regionHeight: 400, speed: 2, maxHeight: 5000)
    #expect(p.record(.moved(error: 0), height: 4999) == .scroll)
    #expect(p.record(.moved(error: 0), height: 5000) == .stop(.maxHeight))
    #expect(p.record(.lost, height: 6000) == .stop(.maxHeight))
}

/// The last step of a page usually moves less than it was asked to: outside the expected window,
/// so the session matches again over every shift rather than counting it as lost.
@Test func aShortLastStepMatchesOnlyWithoutTheExpectedShift() {
    let page = TestImages.page(width: 300, height: 1200)
    let frames = TestImages.frames(page: page, viewport: 600, offsets: [400, 480], stickyHeader: 0, stickyFooter: 0)
    let a = LumaProfile(image: frames[0]), b = LumaProfile(image: frames[1])
    #expect(ScrollMatcher.match(previous: a, current: b, direction: .down, expected: 300) == nil)
    #expect(ScrollMatcher.match(previous: a, current: b, direction: .down)?.shift == 80)
}
