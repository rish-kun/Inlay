import AppKit

/// The edges of a pending crop the pointer is on: dragging them moves just those edges (a corner
/// moves two), so a long scrolling capture can be trimmed at the top, scrolled, and trimmed at the
/// bottom. Points are image pixels (y down).
struct CropEdges: OptionSet, Equatable {
    let rawValue: Int
    static let top = CropEdges(rawValue: 1)
    static let bottom = CropEdges(rawValue: 2)
    static let left = CropEdges(rawValue: 4)
    static let right = CropEdges(rawValue: 8)

    /// The smallest side a crop keeps while an edge is dragged.
    static let minimumSide: CGFloat = 2

    /// The edges of `rect` within `tolerance` of `p` (both sides of the edge, along its length);
    /// empty when none. On a rect too small to tell its edges apart, the nearer one wins.
    static func hit(_ rect: CGRect, at p: CGPoint, tolerance t: CGFloat) -> CropEdges {
        guard rect.width > 0, rect.height > 0, rect.insetBy(dx: -t, dy: -t).contains(p) else { return [] }
        var e: CropEdges = []
        let dTop = abs(p.y - rect.minY), dBottom = abs(p.y - rect.maxY)
        let dLeft = abs(p.x - rect.minX), dRight = abs(p.x - rect.maxX)
        if min(dTop, dBottom) <= t { e.insert(dTop <= dBottom ? .top : .bottom) }
        if min(dLeft, dRight) <= t { e.insert(dLeft <= dRight ? .left : .right) }
        return e
    }

    /// `rect` with these edges moved by (`dx`, `dy`), each kept at least `minimumSide` from the
    /// opposite edge (an edge never crosses over).
    func moved(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        let k = Self.minimumSide
        if contains(.left) { minX = min(minX + dx, maxX - k) }
        if contains(.right) { maxX = max(maxX + dx, minX + k) }
        if contains(.top) { minY = min(minY + dy, maxY - k) }
        if contains(.bottom) { maxY = max(maxY + dy, minY + k) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The resize pointer for these edges.
    @MainActor var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch self {
        case [.top, .left]: .topLeft
        case [.top, .right]: .topRight
        case [.bottom, .left]: .bottomLeft
        case [.bottom, .right]: .bottomRight
        case .top: .top
        case .bottom: .bottom
        case .left: .left
        default: .right
        }
        return NSCursor.frameResize(position: position, directions: .all)
    }
}
