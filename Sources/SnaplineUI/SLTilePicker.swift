import AppKit

/// A row of picture tiles with captions; the chosen tile gets an accent ring
/// (Shottr's "Window Screenshot Background" chooser).
public final class SLTilePicker: SLControl {
    public struct Tile {
        public var title: String
        /// Draws the tile's picture into the given rect (y-up).
        public var draw: @MainActor (CGContext, CGRect) -> Void
        public init(title: String, draw: @escaping @MainActor (CGContext, CGRect) -> Void) {
            self.title = title
            self.draw = draw
        }
    }

    public let tiles: [Tile]
    public private(set) var selectedIndex: Int
    public var onChange: ((Int) -> Void)?
    static let tileSize = NSSize(width: 86, height: 60)
    static let spacing: CGFloat = 20
    static let captionHeight: CGFloat = 26
    private var pressedIndex: Int?

    public init(tiles: [Tile], selected: Int = 0) {
        self.tiles = tiles
        self.selectedIndex = selected
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(tiles.count) * (Self.tileSize.width + Self.spacing) - Self.spacing + 6,
               height: Self.tileSize.height + Self.captionHeight + 6)
    }

    private func tileRect(_ i: Int) -> CGRect {
        CGRect(x: 3 + CGFloat(i) * (Self.tileSize.width + Self.spacing), y: Self.captionHeight + 3,
               width: Self.tileSize.width, height: Self.tileSize.height)
    }

    public func index(at p: CGPoint) -> Int? {
        tiles.indices.first { i in
            let r = tileRect(i)
            return p.x >= r.minX - Self.spacing / 2 && p.x <= r.maxX + Self.spacing / 2 && p.y >= 0 && p.y <= bounds.height
        }
    }

    public func select(_ i: Int, fromUser: Bool) {
        guard tiles.indices.contains(i) else { return }
        let changed = i != selectedIndex
        selectedIndex = i
        needsDisplay = true
        if changed { tileElements.announceChoice(i, in: self) }
        if fromUser && changed { onChange?(i) }
    }

    public override func mouseDown(with event: NSEvent) { pressedIndex = index(at: convert(event.locationInWindow, from: nil)) }
    public override func mouseUp(with event: NSEvent) {
        if let p = pressedIndex, p == index(at: convert(event.locationInWindow, from: nil)) { select(p, fromUser: true) }
        pressedIndex = nil
    }

    // MARK: Keyboard

    /// ← ↑ / → ↓ choose the tile before or after, stopping at the ends; the focus ring rings the
    /// chosen tile.
    public override var acceptsFirstResponder: Bool { takesKeyboardChoice }

    public override func keyDown(with event: NSEvent) {
        guard isEnabled, !tiles.isEmpty, let step = Self.arrowStep(event) else { return super.keyDown(with: event) }
        select(min(max(selectedIndex + step, 0), tiles.count - 1), fromUser: true)
        noteFocusRingMaskChanged()
    }

    public override var focusRingMaskBounds: NSRect { tiles.indices.contains(selectedIndex) ? tileRect(selectedIndex) : .zero }
    public override func drawFocusRingMask() {
        if tiles.indices.contains(selectedIndex) { NSBezierPath(roundedRect: tileRect(selectedIndex), xRadius: 6, yRadius: 6).fill() }
    }

    // MARK: Accessibility

    /// VoiceOver: a radio group, one radio button per tile (named by its caption); pressing one
    /// selects it.
    public override var accessibilityKind: NSAccessibility.Role? { .radioGroup }
    private let tileElements = SLItemElements()

    public override func accessibilityChildren() -> [Any]? {
        tileElements.children(of: self, count: tiles.count, press: { [weak self] i in
            guard let self, isEnabled else { return false }
            select(i, fromUser: true)
            return true
        }) { i, e in
            let r = tileRect(i)
            SLItemElements.choice(e, title: tiles[i].title, selected: i == selectedIndex, enabled: isEnabled,
                                  frame: CGRect(x: r.minX, y: 0, width: r.width, height: r.maxY))
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label]
        for (i, tile) in tiles.enumerated() {
            let r = tileRect(i)
            let clip = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            ctx.saveGState()
            clip.addClip()
            tile.draw(ctx, r)
            ctx.restoreGState()
            if i == selectedIndex {
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: -1.5, dy: -1.5), xRadius: 7.5, yRadius: 7.5)
                ring.lineWidth = 3
                SLTheme.controlAccent.setStroke()
                ring.stroke()
            } else {
                SLTheme.separator.setStroke()
                clip.lineWidth = 1
                clip.stroke()
            }
            let s = (tile.title as NSString).size(withAttributes: attrs)
            (tile.title as NSString).draw(at: NSPoint(x: r.midX - s.width / 2, y: 2), withAttributes: attrs)
        }
    }
}
