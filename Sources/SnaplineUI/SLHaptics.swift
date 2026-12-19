import AppKit

/// Trackpad haptics: one light `.alignment` tap at the moment something snaps into place (the
/// overlay's highlight jumping onto a window, a crop or a shape landing on an edge in the image, a
/// permission turning green). Settings ▸ General ▸ Haptic feedback turns them off; the app keeps
/// `isEnabled` in step with it. A Mac without a Force Touch trackpad, or a hand not on it, feels
/// nothing, and nothing else happens.
@MainActor
public enum SLHaptics {
    /// Settings ▸ General ▸ Haptic feedback.
    public static var isEnabled = true
    /// Performs the tap (tests count taps instead).
    public static var perform: @MainActor () -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// The snap tap, if haptics are on.
    public static func snap() {
        guard isEnabled else { return }
        perform()
    }
}

/// Decides when a snap's haptic fires: only on the move into a snap target, never again while
/// the same target holds (the pointer moving inside one window, say), and not on leaving it.
/// Moving straight from one target to another is a new snap.
public struct SnapTransition<Target: Equatable>: Equatable {
    /// What's snapped to now; nil when nothing is.
    public private(set) var current: Target?

    public init(_ current: Target? = nil) {
        self.current = current
    }

    /// Records `next` as what's snapped to now. True when that's a snap into a new target.
    public mutating func update(_ next: Target?) -> Bool {
        defer { current = next }
        return Self.entered(from: current, to: next)
    }

    /// True when going from `old` to `new` snaps into something: there's a target, and it's another one.
    public static func entered(from old: Target?, to new: Target?) -> Bool {
        guard let new else { return false }
        return new != old
    }
}

/// Snaps applied once, when a drag ends (a crop or a shape moved onto edges in the image).
public enum SnapRelease {
    /// True when `snapped` moved at least one edge of `drawn` onto something: the edge differs from
    /// where `drawn` would land anyway, rounded to whole pixels (the snapper's own rounding is no
    /// snap). A snapped edge sits a whole pixel or more from that; an unsnapped one at most half.
    public static func moved(drawn: CGRect, snapped: CGRect) -> Bool {
        let d = drawn.standardized, s = snapped.standardized
        let pairs: [(CGFloat, CGFloat)] = [(d.minX, s.minX), (d.maxX, s.maxX), (d.minY, s.minY), (d.maxY, s.maxY)]
        return pairs.contains { abs($0.0.rounded() - $0.1) > 0.75 }
    }
}
