/// When the post-capture card holds Return, keypad Enter and Esc, and what it watches to know when
/// to stop. Pure: events in, actions out; `ThumbnailPanel` carries the actions out with Carbon hot
/// keys, event monitors and a timer.
///
/// - Right after the capture the keys are the card's (the short claim) until the first of: a click
///   outside the card (in any app, Snapline's own windows included), a switch to another app, a
///   keystroke in Snapline's own windows, a keystroke in another app (seen only with Accessibility
///   access), or `shortClaim` passing. With Accessibility access there's no time limit, since
///   typing elsewhere ends the claim reliably.
/// - While the pointer is over the card the keys are the card's too.
/// - Once the short claim is over, a card that hides only by hand watches nothing at all, so a card
///   left sitting on screen never wakes the app.
/// - In a stack, only the newest card makes the short claim: a new card ends the one before's
///   (`demote`). The card that takes the front when one closed by its key gets a fresh short claim
///   (`reclaim`), so Esc closes the stack card by card. Cards hidden for a capture come back settled
///   (`resume`).
struct ThumbnailKeyClaim: Equatable {
    enum Watch: CaseIterable, Hashable {
        /// Clicks in other apps (global monitor).
        case outsideClicks
        /// Clicks in Snapline's own windows other than the card (local monitor).
        case ownClicks
        /// Another app becoming active.
        case appSwitch
        /// Keystrokes in Snapline's own windows (local monitor).
        case ownTyping
        /// Keystrokes in other apps (global monitor; only with Accessibility access).
        case otherTyping
    }

    enum Event: Equatable {
        /// The card is on screen; `pointerInside` when the pointer already rests over it.
        case show(pointerInside: Bool)
        /// Accessibility access turned out to be granted (checked once the card's first frame is out).
        case accessibilityGranted
        case timeout
        case hover(Bool)
        case outsideClick
        case ownKeyDown
        case otherAppKeyDown
        case appSwitch
        case tearDown
        /// A newer card arrived in front of this one.
        case demote
        /// This card is in front again after the one before it closed by its key.
        case reclaim(pointerInside: Bool)
        /// The card is back on screen after a capture, with no claim.
        case resume(pointerInside: Bool)
    }

    enum Action: Equatable {
        case grabKeys, releaseKeys
        case startTimer(Duration), cancelTimer
        case watch(Watch), unwatch(Watch)
        /// Close the card (an outside click with auto-hide).
        case dismiss
    }

    static let shortClaim: Duration = .milliseconds(1200)

    private enum Phase { case hidden, claimed, settled, gone }

    let hide: ThumbnailHide
    private var phase = Phase.hidden
    private(set) var hovered = false
    private(set) var accessibility = false
    private var timerFired = false

    init(hide: ThumbnailHide) { self.hide = hide }

    /// Return, Enter and Esc belong to the card.
    var wantsKeys: Bool { phase == .claimed || (phase == .settled && hovered) }
    /// The short claim is still on.
    var isClaimed: Bool { phase == .claimed }

    private var wantsTimer: Bool { phase == .claimed && !accessibility && !timerFired }

    var watches: Set<Watch> {
        switch phase {
        case .hidden, .gone: []
        case .claimed: accessibility ? Set(Watch.allCases) : [.outsideClicks, .ownClicks, .appSwitch, .ownTyping]
        case .settled: hide == .auto ? [.outsideClicks, .ownClicks] : []
        }
    }

    mutating func handle(_ event: Event) -> [Action] {
        if event == .timeout {
            guard wantsTimer else { return [] }   // a stale timer
            timerFired = true
        }
        let keys = wantsKeys, timer = wantsTimer, watched = watches
        var dismiss = false
        switch event {
        case .show(let inside):
            guard phase == .hidden else { return [] }
            phase = .claimed
            hovered = inside
        case .accessibilityGranted:
            accessibility = true
        case .hover(let inside):
            hovered = inside
        case .outsideClick:
            guard phase == .claimed || phase == .settled else { return [] }
            if hide == .auto { phase = .gone; dismiss = true } else { endClaim() }
        case .timeout, .ownKeyDown, .otherAppKeyDown, .appSwitch, .demote:
            endClaim()
        case .reclaim(let inside):
            guard phase == .settled else { return [] }
            phase = .claimed
            hovered = inside
            timerFired = false
        case .resume(let inside):
            guard phase == .hidden else { return [] }
            phase = .settled
            hovered = inside
        case .tearDown:
            phase = .gone
        }
        var out: [Action] = []
        if keys != wantsKeys { out.append(wantsKeys ? .grabKeys : .releaseKeys) }
        if timer != wantsTimer { out.append(wantsTimer ? .startTimer(Self.shortClaim) : .cancelTimer) }
        let now = watches
        for w in Watch.allCases {
            if now.contains(w), !watched.contains(w) { out.append(.watch(w)) }
            if watched.contains(w), !now.contains(w) { out.append(.unwatch(w)) }
        }
        if dismiss { out.append(.dismiss) }
        return out
    }

    private mutating func endClaim() {
        if phase == .claimed { phase = .settled }
    }
}
