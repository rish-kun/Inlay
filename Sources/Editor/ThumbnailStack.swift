import CoreGraphics
import Foundation

/// How long a post-capture card stays before it closes by itself (Settings ▸ General). Hovering
/// any card in the stack pauses every card's countdown.
public enum ThumbnailAutoClose: Int, Sendable, CaseIterable {
    case never = 0, fiveSeconds = 5, tenSeconds = 10, thirtySeconds = 30, oneMinute = 60

    public var delay: Duration? { self == .never ? nil : .seconds(rawValue) }

    public var title: String {
        switch self {
        case .never: "Never"
        case .fiveSeconds: "5 seconds"
        case .tenSeconds: "10 seconds"
        case .thirtySeconds: "30 seconds"
        case .oneMinute: "1 minute"
        }
    }
}

/// A card's auto-close countdown: it runs until it has used up `total`, and pauses (keeping what
/// is left) while the pointer is over the stack or the stack is hidden for a capture.
struct AutoCloseCountdown: Equatable {
    let total: Duration
    private(set) var remaining: Duration
    /// When the running stretch began; nil while paused.
    private(set) var runningSince: ContinuousClock.Instant?

    init(total: Duration) {
        self.total = total
        remaining = total
    }

    var isRunning: Bool { runningSince != nil }

    /// Starts (or restarts) the clock at `now`; returns the delay to schedule the close after.
    mutating func resume(at now: ContinuousClock.Instant) -> Duration {
        if runningSince == nil { runningSince = now }
        return remaining
    }

    /// Stops the clock at `now`, keeping what is left.
    mutating func pause(at now: ContinuousClock.Instant) {
        guard let since = runningSince else { return }
        remaining = max(.zero, remaining - (now - since))
        runningSince = nil
    }
}

/// Where the cards of a stack go. The newest card (index 0) is in front where it appeared; older
/// ones sit behind it, smaller, each peeking out a little past its far edge (above it, or below a
/// card near the top of the screen). Hovering the peeks fans the stack out into a column, every
/// card whole and usable; it folds back once the pointer leaves.
enum ThumbnailStackLayout {
    /// The most cards on screen; a new one past this closes the oldest.
    static let cap = 5
    /// How much each older card shows past the one in front of it, collapsed.
    static let peek: CGFloat = 7
    /// How much smaller each step back is.
    static let depthScale: CGFloat = 0.06
    /// Older cards past this many are tucked out of sight behind the last peek.
    static let visiblePeeks = 2
    /// Between cards fanned out into a column.
    static let gap: CGFloat = 10
    /// Kept clear inside the visible frame.
    static let margin: CGFloat = 8

    enum Direction: Equatable { case up, down }

    /// Where a card goes: its unscaled rect on screen, the scale it's drawn at (about its edge
    /// nearest the front card), how opaque it is, and how much of it shows past the front card's
    /// far edge (nil: all of it).
    struct Slot: Equatable {
        var frame: CGRect
        var scale: CGFloat = 1
        var alpha: CGFloat = 1
    }

    /// Older cards go up from a card in the lower part of the screen, down from one near the top.
    static func direction(front: CGRect, visibleFrame vf: CGRect) -> Direction {
        vf.maxY - front.maxY >= front.minY - vf.minY ? .up : .down
    }

    /// The front card's rect for a card of `size` taking over the stack's place from `base` (the
    /// front card it replaces): the same near edge (bottom when the stack grows up), centred on it.
    static func front(size: CGSize, base: CGRect, direction: Direction, visibleFrame vf: CGRect) -> CGRect {
        let area = vf.insetBy(dx: margin, dy: margin)
        var y = direction == .up ? base.minY : base.maxY - size.height
        y = max(area.minY, min(y, area.maxY - size.height))
        let x = max(area.minX, min((base.midX - size.width / 2).rounded(), area.maxX - size.width))
        return CGRect(origin: CGPoint(x: x, y: y.rounded()), size: size)
    }

    /// Collapsed: `sizes` newest first, the first being `front`'s.
    static func collapsed(sizes: [CGSize], front: CGRect, direction: Direction) -> [Slot] {
        sizes.enumerated().map { k, size in
            guard k > 0 else { return Slot(frame: front) }
            let depth = CGFloat(min(k, visiblePeeks))
            let x = (front.midX - size.width / 2).rounded()
            // Scaled about its far edge, which sits `peek` past the card in front's.
            let y = direction == .up ? front.maxY + peek * depth - size.height : front.minY - peek * depth
            return Slot(frame: CGRect(x: x, y: y, width: size.width, height: size.height), scale: 1 - depthScale * depth,
                        alpha: k > visiblePeeks ? 0 : 1)
        }
    }

    /// Fanned out: a column from `front` away from it, `gap` apart, closing up (cards overlapping
    /// evenly, older behind newer) when the screen hasn't room for all of them.
    static func expanded(sizes: [CGSize], front: CGRect, direction: Direction, visibleFrame vf: CGRect) -> [Slot] {
        let area = vf.insetBy(dx: margin, dy: margin)
        let room = direction == .up ? area.maxY - front.maxY : front.minY - area.minY
        let older = sizes.dropFirst()
        let needed = older.reduce(0) { $0 + $1.height + gap }
        // Each older card's step from the last one, squeezed together when there's no room.
        let squeeze = needed > room && needed > 0 ? max(0, room) / needed : 1
        var edge = direction == .up ? front.maxY : front.minY
        return sizes.enumerated().map { k, size in
            guard k > 0 else { return Slot(frame: front) }
            let step = (size.height + gap) * squeeze
            let x = (front.midX - size.width / 2).rounded()
            let frame: CGRect
            if direction == .up {
                edge += step
                frame = CGRect(x: x, y: (edge - size.height).rounded(), width: size.width, height: size.height)
            } else {
                edge -= step
                frame = CGRect(x: x, y: edge.rounded(), width: size.width, height: size.height)
            }
            return Slot(frame: frame)
        }
    }
}

/// Swiping a card away: a two-finger swipe or a drag on its frame, sideways. Released far enough
/// along, or flicked, it flies off the way it was going; otherwise it springs back.
enum ThumbnailSwipe {
    /// Released past this share of the card's width, it goes.
    static let distanceShare: CGFloat = 0.35
    /// A flick at least this fast (points per second) the way it's moved sends it too.
    static let flickSpeed: CGFloat = 450
    /// A flick needs at least this much travel, so a twitch doesn't count.
    static let flickMinDistance: CGFloat = 12
    /// Sideways travel before a drag on the frame counts as a swipe.
    static let startDistance: CGFloat = 6

    enum Outcome: Equatable {
        /// Away to the left (-1) or right (+1).
        case dismiss(direction: CGFloat)
        case restore
    }

    static func outcome(offset: CGFloat, velocity: CGFloat, width: CGFloat) -> Outcome {
        let direction: CGFloat = offset < 0 ? -1 : 1
        let flung = abs(velocity) >= flickSpeed && (velocity < 0) == (offset < 0) && abs(offset) >= flickMinDistance
        let thrownBack = abs(velocity) >= flickSpeed && (velocity < 0) != (offset < 0)
        if flung || (abs(offset) >= width * distanceShare && !thrownBack) { return .dismiss(direction: direction) }
        return .restore
    }

    /// How long the card takes to fly `distance` points on from `velocity`: it keeps its speed,
    /// within bounds so it neither crawls nor vanishes.
    static func flyDuration(distance: CGFloat, velocity: CGFloat) -> CFTimeInterval {
        let speed = max(abs(velocity), 900)
        return min(0.3, max(0.14, Double(distance / speed)))
    }

    /// How faded a card dragged `offset` points (of `width`) is.
    static func alpha(offset: CGFloat, width: CGFloat) -> CGFloat {
        max(0.35, 1 - abs(offset) / max(width * 1.6, 1))
    }
}

/// The pointer's speed along x from its last few positions.
struct SwipeVelocity {
    private var samples: [(t: TimeInterval, x: CGFloat)] = []
    /// Only this recent a movement counts.
    static let window: TimeInterval = 0.1

    mutating func add(x: CGFloat, at t: TimeInterval) {
        samples.append((t, x))
        samples.removeAll { t - $0.t > Self.window }
    }

    mutating func reset() { samples = [] }

    /// Points per second; 0 with too little to go on.
    var perSecond: CGFloat {
        guard let first = samples.first, let last = samples.last, last.t - first.t > 0.004 else { return 0 }
        return (last.x - first.x) / CGFloat(last.t - first.t)
    }
}
