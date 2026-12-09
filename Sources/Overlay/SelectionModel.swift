import CoreGraphics

public enum Handle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, body
}

/// Area-selection state for one display, in display-local points (bottom-left origin).
/// A selection never leaves the display it started on.
public struct SelectionModel: Sendable {
    public static let minimumDrag: CGFloat = 3

    public let bounds: CGRect
    public private(set) var rect: CGRect?

    private enum Drag {
        case creating(anchor: CGPoint)
        case editing(Handle, start: CGPoint, original: CGRect)
    }
    private var drag: Drag?
    /// Space held mid-drag: the last pointer position. The rect follows the pointer, size kept.
    private var moveFrom: CGPoint?

    /// A mouse button is down on this display.
    public var isDragging: Bool { drag != nil }
    /// Space is held mid-drag: the pointer moves the selection instead of resizing it.
    public var isMoving: Bool { moveFrom != nil }

    public init(bounds: CGRect) {
        self.bounds = bounds
    }

    public mutating func mouseDown(at p: CGPoint) {
        if let rect, let h = handle(at: p, tolerance: 6) {
            drag = .editing(h, start: p, original: rect)
        } else {
            drag = .creating(anchor: clamp(p))
        }
    }

    public mutating func mouseDragged(to p: CGPoint, shift: Bool) {
        if let from = moveFrom {
            move(by: p.x - from.x, p.y - from.y)
            moveFrom = p
            return
        }
        switch drag {
        case .creating(let anchor):
            rect = creatingRect(anchor: anchor, to: clamp(p), square: shift)
        case .editing(let h, let start, let original):
            rect = edited(original, handle: h, dx: p.x - start.x, dy: p.y - start.y)
        case nil:
            break
        }
    }

    public mutating func mouseUp(at p: CGPoint) {
        if case .creating = drag, let r = rect, r.width < Self.minimumDrag || r.height < Self.minimumDrag {
            // Too thin in either direction to be intentional (e.g. a jiggle): no selection.
            rect = nil
        }
        drag = nil
        moveFrom = nil
    }

    /// Space pressed while dragging, as in macOS's own screenshot tool: from here the pointer
    /// moves the selection. Does nothing without a drag.
    public mutating func beginMove(at p: CGPoint) {
        guard drag != nil else { return }
        moveFrom = p
    }

    /// Space released: back to resizing, from where the move left the selection.
    public mutating func endMove(at p: CGPoint) {
        guard moveFrom != nil else { return }
        moveFrom = nil
        if case .editing(let h, _, _) = drag, let rect { drag = .editing(h, start: p, original: rect) }
    }

    /// Moves the selection (or, before it's big enough to show, the drag's start) inside `bounds`.
    private mutating func move(by dx: CGFloat, _ dy: CGFloat) {
        guard case .creating(let anchor) = drag else {
            if let r = rect { rect = shiftedInside(r.offsetBy(dx: dx, dy: dy)) }
            return
        }
        guard let r = rect else { drag = .creating(anchor: clamp(CGPoint(x: anchor.x + dx, y: anchor.y + dy))); return }
        let moved = shiftedInside(r.offsetBy(dx: dx, dy: dy))
        rect = moved
        // The anchor is one of the rect's corners: it moves exactly as far as the rect did.
        drag = .creating(anchor: CGPoint(x: anchor.x + moved.minX - r.minX, y: anchor.y + moved.minY - r.minY))
    }

    /// Selects `r` (kept inside `bounds`), as if just drawn: the all-in-one bar's Previous.
    public mutating func select(_ r: CGRect) {
        let clipped = r.standardized.intersection(bounds)
        drag = nil
        moveFrom = nil
        rect = clipped.isNull || clipped.width < Self.minimumDrag || clipped.height < Self.minimumDrag ? nil : clipped
    }

    /// Arrow-key step: 1 pt, or 10 pt with ⌥ held. (Shift makes the arrows resize instead of move.)
    public static func nudgeStep(option: Bool) -> CGFloat { option ? 10 : 1 }

    /// Arrow-key nudge: moves the rect, or with `resize` grows/shrinks its size.
    public mutating func nudge(dx: CGFloat, dy: CGFloat, resize: Bool) {
        guard var r = rect else { return }
        if resize {
            r.size.width = max(1, min(r.width + dx, bounds.maxX - r.minX))
            r.size.height = max(1, min(r.height + dy, bounds.maxY - r.minY))
        } else {
            r = shiftedInside(r.offsetBy(dx: dx, dy: dy))
        }
        rect = r
    }

    public func handle(at p: CGPoint, tolerance t: CGFloat) -> Handle? {
        guard let r = rect else { return nil }
        let nearL = abs(p.x - r.minX) <= t, nearR = abs(p.x - r.maxX) <= t
        let nearB = abs(p.y - r.minY) <= t, nearT = abs(p.y - r.maxY) <= t
        let inX = p.x >= r.minX - t && p.x <= r.maxX + t
        let inY = p.y >= r.minY - t && p.y <= r.maxY + t
        switch (nearL, nearR, nearB, nearT) {
        case (true, _, _, true): return .topLeft
        case (_, true, _, true): return .topRight
        case (true, _, true, _): return .bottomLeft
        case (_, true, true, _): return .bottomRight
        default: break
        }
        if nearT && inX { return .top }
        if nearB && inX { return .bottom }
        if nearL && inY { return .left }
        if nearR && inY { return .right }
        return r.contains(p) ? .body : nil
    }

    // MARK: - Geometry

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    private func creatingRect(anchor a: CGPoint, to q: CGPoint, square: Bool) -> CGRect? {
        var dx = q.x - a.x, dy = q.y - a.y
        if abs(dx) < Self.minimumDrag && abs(dy) < Self.minimumDrag { return nil }
        if square {
            let roomX = dx >= 0 ? bounds.maxX - a.x : a.x - bounds.minX
            let roomY = dy >= 0 ? bounds.maxY - a.y : a.y - bounds.minY
            let side = min(max(abs(dx), abs(dy)), roomX, roomY)
            dx = dx >= 0 ? side : -side
            dy = dy >= 0 ? side : -side
        }
        return CGRect(x: a.x, y: a.y, width: dx, height: dy).standardized
    }

    private func edited(_ r: CGRect, handle h: Handle, dx: CGFloat, dy: CGFloat) -> CGRect {
        if h == .body { return shiftedInside(r.offsetBy(dx: dx, dy: dy)) }
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        switch h {
        case .left, .topLeft, .bottomLeft: minX += dx
        case .right, .topRight, .bottomRight: maxX += dx
        default: break
        }
        switch h {
        case .bottom, .bottomLeft, .bottomRight: minY += dy
        case .top, .topLeft, .topRight: maxY += dy
        default: break
        }
        let a = clamp(CGPoint(x: minX, y: minY)), b = clamp(CGPoint(x: maxX, y: maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
    }

    /// Keeps the size and shifts the rect back inside `bounds`.
    private func shiftedInside(_ r: CGRect) -> CGRect {
        var o = r.origin
        o.x = min(max(o.x, bounds.minX), bounds.maxX - r.width)
        o.y = min(max(o.y, bounds.minY), bounds.maxY - r.height)
        return CGRect(origin: o, size: r.size)
    }
}
