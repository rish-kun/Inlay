#if SNAPLINE_SELFTEST
import Foundation
import os

/// Self-test only: timestamped marks along the capture path (`--flow-selftest`).
public enum FlowTrace {
    nonisolated(unsafe) private static var start: ContinuousClock.Instant?
    nonisolated(unsafe) private static var lines: [String] = []
    private static let lock = NSLock()

    public static func begin() {
        lock.lock(); defer { lock.unlock() }
        start = .now
        lines = []
    }

    public static func mark(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        guard let start else { return }
        let d = ContinuousClock.now - start
        let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        lines.append(String(format: "%8.1f ms  %@", ms, name))
    }

    public static func dump() -> String {
        lock.lock(); defer { lock.unlock() }
        start = nil
        return lines.joined(separator: "\n")
    }
}
#endif
