import Foundation

/// Recording time measured on the host clock, with pauses taken out. Frames and sound carry the
/// host time they were captured at; this turns that into the time they play at in the file, so a
/// paused stretch leaves no gap and nothing captured during it is kept. Pure, so it can be tested
/// without a screen.
public struct RecordingTimeline: Sendable, Equatable {
    struct Pause: Sendable, Equatable {
        var from: Double
        var to: Double?
    }

    /// Host time the recording began at; nil until it has.
    public private(set) var start: Double?
    private(set) var pauses: [Pause] = []

    public init() {}

    public var hasBegun: Bool { start != nil }
    public var isPaused: Bool { pauses.last.map { $0.to == nil } ?? false }

    public mutating func begin(at t: Double) {
        guard start == nil else { return }
        start = t
    }

    /// Ignored before the start and while already paused.
    public mutating func pause(at t: Double) {
        guard let start, !isPaused else { return }
        pauses.append(Pause(from: max(t, pauses.last?.to ?? start)))
    }

    /// Ignored unless paused.
    public mutating func resume(at t: Double) {
        guard isPaused else { return }
        pauses[pauses.count - 1].to = max(t, pauses[pauses.count - 1].from)
    }

    /// Where something captured at host time `t` plays in the file: nil before the start and for
    /// anything captured while paused.
    public func mediaTime(at t: Double) -> Double? {
        guard let start, t >= start else { return nil }
        var paused = 0.0
        for p in pauses {
            guard t >= p.from else { break }
            guard let to = p.to, t >= to else { return nil }
            paused += to - p.from
        }
        return t - start - paused
    }

    /// Seconds recorded by host time `t`: it stands still while paused.
    public func elapsed(at t: Double) -> Double {
        guard let start, t > start else { return 0 }
        var paused = 0.0
        for p in pauses {
            guard t >= p.from else { break }
            guard let to = p.to, t >= to else { return p.from - start - paused }
            paused += to - p.from
        }
        return t - start - paused
    }

    /// "0:07", "1:02:03": how the control pill and the menu bar show the time.
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(sec))" : "\(m):\(two(sec))"
    }
}
