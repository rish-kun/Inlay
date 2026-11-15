import Testing
@testable import Editor

// The card's keyboard policy, event by event: what it grabs, times and watches.

private typealias Claim = ThumbnailKeyClaim
private let shortClaim = Claim.Action.startTimer(.milliseconds(1200))
private let claimWatches: [Claim.Action] = [.watch(.outsideClicks), .watch(.ownClicks), .watch(.appSwitch), .watch(.ownTyping)]
private let claimUnwatches: [Claim.Action] = [.unwatch(.outsideClicks), .unwatch(.ownClicks), .unwatch(.appSwitch), .unwatch(.ownTyping)]

private func shown(_ hide: ThumbnailHide = .manual, pointerInside: Bool = false) -> Claim {
    var c = Claim(hide: hide)
    _ = c.handle(.show(pointerInside: pointerInside))
    return c
}

@Test func showGrabsTheKeysStartsTheShortClaimAndWatches() {
    var c = Claim(hide: .manual)
    #expect(!c.wantsKeys && c.watches.isEmpty)
    #expect(c.handle(.show(pointerInside: false)) == [.grabKeys, shortClaim] + claimWatches)
    #expect(c.wantsKeys && c.isClaimed)
    #expect(Claim.shortClaim == .milliseconds(1200))
    // A second show is ignored.
    #expect(c.handle(.show(pointerInside: true)).isEmpty)
}

@Test func shortClaimTimesOutWithoutAccessibility() {
    var c = shown()
    // A manual-hide card then watches nothing at all: no wake-ups while it sits there.
    #expect(c.handle(.timeout) == [.releaseKeys] + claimUnwatches)
    #expect(!c.wantsKeys && c.watches.isEmpty)
    // An auto-hide card keeps watching clicks, to hide on the next one.
    var a = shown(.auto)
    #expect(a.handle(.timeout) == [.releaseKeys, .unwatch(.appSwitch), .unwatch(.ownTyping)])
    #expect(a.watches == [.outsideClicks, .ownClicks])
}

@Test func accessibilityDropsTheTimeLimitAndWatchesOtherAppsTyping() {
    var c = shown()
    #expect(c.handle(.accessibilityGranted) == [.cancelTimer, .watch(.otherTyping)])
    // A timer that fired anyway changes nothing: Enter keeps working until the user does something else.
    #expect(c.handle(.timeout).isEmpty)
    #expect(c.wantsKeys && c.isClaimed)
    // Typing in another app ends it.
    #expect(c.handle(.otherAppKeyDown) == [.releaseKeys] + claimUnwatches + [.unwatch(.otherTyping)])
    #expect(!c.wantsKeys && c.watches.isEmpty)
}

@Test func hoverClaimsTheKeysAfterTheShortClaim() {
    var c = shown()
    // During the short claim, hovering changes nothing.
    #expect(c.handle(.hover(true)).isEmpty)
    #expect(c.handle(.hover(false)).isEmpty)
    _ = c.handle(.timeout)
    #expect(c.handle(.hover(true)) == [.grabKeys])
    #expect(c.wantsKeys && !c.isClaimed && c.watches.isEmpty)
    #expect(c.handle(.hover(false)) == [.releaseKeys])
    #expect(!c.wantsKeys)
}

@Test func stationaryPointerUnderTheCardKeepsTheKeys() {
    var c = shown(pointerInside: true)
    #expect(c.hovered && c.wantsKeys)
    // The short claim runs out, but the pointer is still on the card.
    #expect(c.handle(.timeout) == claimUnwatches)
    #expect(c.wantsKeys)
    #expect(c.handle(.hover(false)) == [.releaseKeys])
}

@Test func outsideClickEndsTheClaimOrHidesTheCard() {
    var m = shown()
    #expect(m.handle(.outsideClick) == [.releaseKeys, .cancelTimer] + claimUnwatches)
    #expect(!m.wantsKeys && m.watches.isEmpty)
    // Nothing is watched any more, but a stray click changes nothing either.
    #expect(m.handle(.outsideClick).isEmpty)

    var a = shown(.auto)
    #expect(a.handle(.outsideClick) == [.releaseKeys, .cancelTimer] + claimUnwatches + [.dismiss])
    // After the short claim, the next click still hides an auto-hide card.
    var later = shown(.auto)
    _ = later.handle(.timeout)
    #expect(later.handle(.outsideClick) == [.unwatch(.outsideClicks), .unwatch(.ownClicks), .dismiss])
}

@Test func typingInSnaplinesOwnWindowsEndsTheClaim() {
    var c = shown()
    #expect(c.handle(.ownKeyDown) == [.releaseKeys, .cancelTimer] + claimUnwatches)
    #expect(!c.isClaimed)
    // Hovering still claims the keys afterwards.
    #expect(c.handle(.hover(true)) == [.grabKeys])
}

@Test func appSwitchEndsTheClaim() {
    var c = shown(.auto)
    #expect(c.handle(.appSwitch) == [.releaseKeys, .cancelTimer, .unwatch(.appSwitch), .unwatch(.ownTyping)])
    #expect(!c.wantsKeys && c.watches == [.outsideClicks, .ownClicks])
    // The timer it cancelled may still deliver; it's ignored.
    #expect(c.handle(.timeout).isEmpty)
}

@Test func tearDownReleasesEverything() {
    var c = shown(pointerInside: true)
    _ = c.handle(.accessibilityGranted)
    #expect(c.handle(.tearDown) == [.releaseKeys] + claimUnwatches + [.unwatch(.otherTyping)])
    #expect(!c.wantsKeys && c.watches.isEmpty)
    // Nothing comes back afterwards.
    for e: Claim.Event in [.hover(true), .timeout, .outsideClick, .appSwitch, .show(pointerInside: true), .tearDown] {
        #expect(c.handle(e).isEmpty)
    }
    // Torn down mid-claim without Accessibility, the timer is cancelled too.
    var d = shown(.auto)
    #expect(d.handle(.tearDown) == [.releaseKeys, .cancelTimer] + claimUnwatches)
}
