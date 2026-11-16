import CoreGraphics

/// ⌘ held during a selection: the pointer moves at a quarter of the device's speed, for placing
/// an edge to the pixel. Only the device's deltas count while engaged (the overlay warps the
/// cursor onto the slowed point, so the event positions trail it).
struct PrecisionPointer {
    static let factor: CGFloat = 0.25
    /// The slowed pointer, display-local; nil when ⌘ isn't held.
    private(set) var point: CGPoint?
    var isEngaged: Bool { point != nil }

    mutating func engage(at p: CGPoint) { point = p }
    mutating func release() { point = nil }

    /// Where an event at `p` that moved the device by `delta` (y up) puts the pointer: `p` itself
    /// unless engaged, else the slowed point moved a quarter of `delta`, kept on the display.
    mutating func track(_ p: CGPoint, delta: CGVector, bounds b: CGRect) -> CGPoint {
        guard let e = point else { return p }
        let n = CGPoint(x: min(max(e.x + delta.dx * Self.factor, b.minX), b.maxX),
                        y: min(max(e.y + delta.dy * Self.factor, b.minY), b.maxY))
        point = n
        return n
    }
}
