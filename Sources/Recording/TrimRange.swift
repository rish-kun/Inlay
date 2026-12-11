import CoreGraphics

/// The part of a recording to export: an in and an out point within its duration, never closer
/// together than `minimumLength`. Pure, so the trim window's handles and the timeline's mapping
/// between positions and times can be tested on their own.
public struct TrimRange: Sendable, Equatable {
    public private(set) var start: Double
    public private(set) var end: Double
    public let duration: Double

    /// The shortest clip the handles allow.
    public static let minimumLength = 0.1

    /// The whole recording.
    public init(duration: Double) {
        self.duration = max(0, duration)
        start = 0
        end = self.duration
    }

    public init(duration: Double, start: Double, end: Double) {
        self.init(duration: duration)
        setEnd(end)
        setStart(start)
        setEnd(end)
    }

    public var length: Double { end - start }
    public var isWhole: Bool { start <= 0.0005 && end >= duration - 0.0005 }

    /// Moves the in point, kept between the start of the recording and just before the out point.
    public mutating func setStart(_ t: Double) {
        let room = min(Self.minimumLength, duration)
        start = min(max(0, t.isFinite ? t : 0), max(0, end - room))
    }

    /// Moves the out point, kept between just after the in point and the end of the recording.
    public mutating func setEnd(_ t: Double) {
        let room = min(Self.minimumLength, duration)
        end = max(min(duration, t.isFinite ? t : duration), min(duration, start + room))
    }

    /// Both points on whole frames at `fps`, so an export starts and ends where a frame does.
    public func snapped(fps: Int) -> TrimRange {
        guard fps > 0 else { return self }
        let f = Double(fps)
        return TrimRange(duration: duration, start: (start * f).rounded() / f, end: min(duration, (end * f).rounded() / f))
    }

    /// The time at `x` along a timeline `width` points wide showing the whole recording.
    public static func time(atX x: CGFloat, width: CGFloat, duration: Double) -> Double {
        guard width > 0, duration > 0 else { return 0 }
        return min(max(0, Double(x / width)), 1) * duration
    }

    /// Where `t` sits along a timeline `width` points wide.
    public static func x(forTime t: Double, width: CGFloat, duration: Double) -> CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(0, t / duration), 1)) * width
    }
}
