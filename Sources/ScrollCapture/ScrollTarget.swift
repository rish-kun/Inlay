import CoreGraphics
import Foundation

/// Why a synthetic scroll can't be sent right now.
public enum ScrollHold: Equatable, Sendable {
    /// The capture was finished or cancelled.
    case stopped
    /// The pointer left the region: wheel events would reach some other window.
    case pointerAway
    /// The window under the pointer isn't the one that was being captured (closed, moved or resized,
    /// another window on top of it, a Space switched).
    case targetChanged

    /// Checked in this order, right before each scroll; `targetUnchanged` (a window-list read) only
    /// when the others pass.
    static func check(stopped: Bool, pointerOverRegion: Bool, targetUnchanged: @autoclosure () -> Bool) -> ScrollHold? {
        if stopped { return .stopped }
        if !pointerOverRegion { return .pointerAway }
        if !targetUnchanged() { return .targetChanged }
        return nil
    }
}

/// The window scroll events would reach: the frontmost on-screen window under the pointer.
struct ScrollTarget: Equatable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    /// Global CoreGraphics points.
    let bounds: CGRect

    /// The frontmost of `windows` (front to back) containing `point`, leaving out `ownPID`'s (the
    /// HUD's frame lies over the region but lets events through).
    static func topmost(at point: CGPoint, in windows: [ScrollTarget], excluding ownPID: pid_t) -> ScrollTarget? {
        windows.first { $0.pid != ownPID && $0.bounds.contains(point) }
    }

    /// Scrolling may go on: the window under the pointer is the one there when it started, where it
    /// was. Unknown at the start (no window list): nothing to compare, so it never holds.
    static func unchanged(start: ScrollTarget?, now: ScrollTarget?) -> Bool {
        guard let start else { return true }
        return now == start
    }

    /// The on-screen windows, front to back (visible ones only).
    static func onScreen() -> [ScrollTarget] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) else { return nil }
            return ScrollTarget(id: id, pid: pid, bounds: r)
        }
    }
}
