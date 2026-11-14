import AppKit

/// A row of icon segments in one rounded group (Shottr's Copy/Save/Pin and tool strip).
public final class SLSegmentedBar: SLControl {
    public struct Item: Sendable {
        public var icon: SLIcon
        public var toolTip: String
        public init(icon: SLIcon, toolTip: String) {
            self.icon = icon
            self.toolTip = toolTip
        }
    }

    public enum Mode: Sendable {
        /// One segment stays selected (tools).
        case selectOne
        /// Segments act as buttons (actions).
        case momentary
    }

    public let items: [Item]
    public let mode: Mode
    public var selectedIndex: Int? { didSet { needsDisplay = true } }
    public var onChange: ((Int) -> Void)?

    private var disabled = Set<Int>()
    private var hoverIndex: Int?
    private var pressedIndex: Int?
    private var hoverTracking: NSTrackingArea?

    public init(items: [Item], mode: Mode) {
        self.items = items
        self.mode = mode
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: CGFloat(items.count) * SLTheme.segmentWidth, height: SLTheme.controlHeight)))
        if mode == .selectOne, !items.isEmpty { selectedIndex = 0 }
        rebuildToolTips()
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(items.count) * SLTheme.segmentWidth, height: SLTheme.controlHeight)
    }

    public func setEnabled(_ enabled: Bool, at index: Int) {
        if enabled { disabled.remove(index) } else { disabled.insert(index) }
        needsDisplay = true
    }

    public func isEnabled(at index: Int) -> Bool { isEnabled && !disabled.contains(index) }

    public func index(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.y >= 0, point.y <= max(bounds.height, SLTheme.controlHeight) else { return nil }
        let i = Int(point.x / SLTheme.segmentWidth)
        return i < items.count ? i : nil
    }

    /// Activates a segment as if clicked.
    public func press(at index: Int) {
        guard items.indices.contains(index), isEnabled(at: index) else { return }
        if mode == .selectOne { selectedIndex = index }
        onChange?(index)
    }

    private func segmentRect(_ i: Int) -> CGRect {
        CGRect(x: CGFloat(i) * SLTheme.segmentWidth, y: 0, width: SLTheme.segmentWidth, height: bounds.height)
    }

    private func rebuildToolTips() {
        removeAllToolTips()
        for (i, item) in items.enumerated() { addToolTip(segmentRect(i), owner: item.toolTip as NSString, userData: nil) }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        rebuildToolTips()
    }

    // MARK: Mouse

    public override func updateTrackingAreas() {
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        hoverTracking = t
        super.updateTrackingAreas()
    }

    public override func mouseMoved(with event: NSEvent) { setHover(index(at: convert(event.locationInWindow, from: nil))) }
    public override func mouseEntered(with event: NSEvent) { setHover(index(at: convert(event.locationInWindow, from: nil))) }
    public override func mouseExited(with event: NSEvent) { setHover(nil) }

    private func setHover(_ i: Int?) {
        guard i != hoverIndex else { return }
        hoverIndex = i
        needsDisplay = true
    }

    public override func mouseDown(with event: NSEvent) {
        pressedIndex = index(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        defer { pressedIndex = nil; needsDisplay = true }
        guard let p = pressedIndex, p == index(at: convert(event.locationInWindow, from: nil)) else { return }
        press(at: p)
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        let r = SLTheme.cornerRadius
        SLTheme.controlFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for i in items.indices {
            let rect = segmentRect(i)
            let enabled = isEnabled(at: i)
            if mode == .selectOne, selectedIndex == i {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 1.5, color: SLTheme.selectionShadow.cgColor)
                SLTheme.selectionFill.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: r - 2, yRadius: r - 2).fill()
                ctx.restoreGState()
            } else if enabled, pressedIndex == i {
                SLTheme.controlPressed.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: r - 1, yRadius: r - 1).fill()
            } else if enabled, hoverIndex == i {
                SLTheme.controlHover.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: r - 1, yRadius: r - 1).fill()
            }
            let inset = (rect.width - SLTheme.iconSize) / 2
            let iconRect = CGRect(x: rect.minX + inset, y: rect.midY - SLTheme.iconSize / 2, width: SLTheme.iconSize, height: SLTheme.iconSize)
            items[i].icon.draw(in: iconRect, color: SLTheme.label.withAlphaComponent(enabled ? 1 : 0.3), context: ctx)
        }
    }
}
