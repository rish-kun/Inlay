import CoreGraphics
import Foundation

public struct WindowCandidate: Sendable, Equatable {
    public var id: CGWindowID
    public var cgFrame: CGRect
    public var layer: Int
    public var ownerPID: pid_t
    public var alpha: Double

    public init(id: CGWindowID, cgFrame: CGRect, layer: Int, ownerPID: pid_t, alpha: Double) {
        self.id = id
        self.cgFrame = cgFrame
        self.layer = layer
        self.ownerPID = ownerPID
        self.alpha = alpha
    }
}

public enum WindowHitTester {
    /// On-screen windows, front to back, in global CoreGraphics points.
    public static func candidates() -> [WindowCandidate] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return info.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
            return WindowCandidate(id: id, cgFrame: frame,
                                   layer: w[kCGWindowLayer as String] as? Int ?? 0,
                                   ownerPID: w[kCGWindowOwnerPID as String] as? pid_t ?? 0,
                                   alpha: w[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The front-most normal window (layer 0, visible) under the point, ignoring our own windows.
    public static func window(at cgPoint: CGPoint, in list: [WindowCandidate], excludingPID: pid_t) -> WindowCandidate? {
        list.first { $0.layer == 0 && $0.alpha > 0 && $0.ownerPID != excludingPID && $0.cgFrame.contains(cgPoint) }
    }
}
