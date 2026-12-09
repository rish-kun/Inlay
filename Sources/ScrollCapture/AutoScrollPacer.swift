import CoreGraphics

/// How an automatic scrolling capture paces itself: how far each step scrolls, how long it waits
/// for the page to show the step, and when it stops. Pure, so the rules can be tested on their own.
///
/// - Steps start at the Settings speed's share of the region's height. A match that only just
///   passed shrinks the next step (more overlap to match against); confident matches grow it back.
///   A step that lost track is undone and retried at half the size.
/// - After a step that showed nothing new, the page gets a grace period to load more (longer each
///   time; the session watches it meanwhile) before the next step probes it again. Three still
///   steps in a row mean the end, so the end is always declared by a probe made after the longest grace.
/// - Five lost steps in a row give up, keeping what was stitched; so does reaching the max height.
public struct AutoScrollPacer: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The page moved; `error` is the match's mean row difference (0 is exact).
        case moved(error: Double)
        /// Nothing moved (no new frame, or the same picture).
        case still
        /// No confident match.
        case lost
    }

    public enum Action: Equatable, Sendable {
        /// Scroll the next step.
        case scroll
        /// Scroll the last step back, then try a smaller one.
        case undoAndRetry
        case stop(ScrollProgress.StopReason)
    }

    /// The step's share of the region's height, by Settings speed 0…3.
    public static let speedShares: [CGFloat] = [0.3, 0.45, 0.6, 0.75]
    /// Above this match error (of `ScrollMatcher.maxError`'s 6) a step counts as uncertain.
    public static let uncertainError = 3.0
    public static let stillLimit = 3
    public static let lostLimit = 5

    /// Points: the Settings speed's step, and the smallest the pacer goes.
    public let baseStep: CGFloat
    public let minStep: CGFloat
    /// The next step, in points.
    public private(set) var step: CGFloat
    public private(set) var stillCount = 0
    public private(set) var lostCount = 0
    public let maxHeight: Int

    public init(regionHeight: CGFloat, speed: Int, maxHeight: Int) {
        baseStep = regionHeight * Self.speedShares[min(max(speed, 0), 3)]
        minStep = regionHeight * 0.15
        step = baseStep
        self.maxHeight = maxHeight
    }

    /// How long to wait for the page's next frame after a step.
    public let settleTimeout: Duration = .milliseconds(700)

    /// How long to watch the page before the next step: nothing after a step that moved; after
    /// still ones, time for content that loads as the page nears its end (below the view, it only
    /// shows once the next step probes for it).
    public var graceBeforeStep: Duration {
        .milliseconds([0, 500, 1200][min(stillCount, 2)])
    }

    /// Records one step's outcome and the stitched height so far; says what to do next.
    public mutating func record(_ outcome: Outcome, height: Int) -> Action {
        if height >= maxHeight { return .stop(.maxHeight) }
        switch outcome {
        case .moved(let error):
            stillCount = 0
            lostCount = 0
            step = error > Self.uncertainError ? max(minStep, step * 0.7) : min(baseStep, step * 1.25)
            return .scroll
        case .still:
            stillCount += 1
            return stillCount >= Self.stillLimit ? .stop(.reachedEnd) : .scroll
        case .lost:
            lostCount += 1
            if lostCount >= Self.lostLimit { return .stop(.lostTrack) }
            step = max(minStep, step / 2)
            return .undoAndRetry
        }
    }
}
