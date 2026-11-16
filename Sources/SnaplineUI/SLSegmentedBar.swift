import AppKit

/// A row of icon segments: either one rounded group (options bar) or Shottr's flat toolbar
/// look, where only the selected tool gets a rounded backing and buttons may be divided. A
/// grouped bar whose items have titles can show those instead of the icons (`showsTitles`),
/// each segment as wide as its title, like Shottr's Blur | Blur Text | Erase.
public final class SLSegmentedBar: SLControl {
    public enum Look: Sendable {
        /// Segments share one rounded track; the selection is a raised chip.
        case grouped
        /// Flat icons on the bar (Shottr's top toolbar).
        case toolbar
    }

    public struct Item: Sendable, Equatable {
        public var icon: SLIcon
        public var toolTip: String
        /// A small chevron beside the icon: the segment stands in for a menu's chosen entry
        /// (a toolbar's "…" showing the active overflow tool).
        public var showsChevron: Bool
        /// Shown in place of the icon while the bar `showsTitles`.
        public var title: String?
        public init(icon: SLIcon, toolTip: String, showsChevron: Bool = false, title: String? = nil) {
            self.icon = icon
            self.toolTip = toolTip
            self.showsChevron = showsChevron
            self.title = title
        }
    }

    public enum Mode: Sendable {
        /// One segment stays selected (tools).
        case selectOne
        /// Segments act as buttons (actions).
        case momentary
    }

    /// Replacing the items (e.g. a toolbar moving tools into an overflow) resizes the bar.
    public var items: [Item] {
        didSet {
            hoverIndex = nil
            pressedIndex = nil
            invalidateIntrinsicContentSize()
            rebuildToolTips()
            needsDisplay = true
        }
    }
    public let mode: Mode
    public let look: Look
    /// Thin vertical lines between segments (Shottr's Copy | Save | Pin).
    public var showsDividers = false { didSet { needsDisplay = true } }
    /// Each segment's width; a toolbar may tighten its pitch in a narrow window.
    public var itemWidth: CGFloat {
        didSet {
            guard itemWidth != oldValue else { return }
            invalidateIntrinsicContentSize()
            rebuildToolTips()
            needsDisplay = true
        }
    }
    /// Titles instead of icons, when every item has one (the bar widens to fit them).
    public var showsTitles = false {
        didSet {
            guard showsTitles != oldValue else { return }
            invalidateIntrinsicContentSize()
            rebuildToolTips()
            needsDisplay = true
        }
    }
    private var titled: Bool { showsTitles && items.allSatisfy { $0.title != nil } }
    static let titlePadding: CGFloat = 10
    static var titleAttributes: [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: 12)] }
    private let iconSide: CGFloat
    public var selectedIndex: Int? { didSet { needsDisplay = true } }
    public var onChange: ((Int) -> Void)?

    private var hoverIndex: Int?
    private var pressedIndex: Int?
    private var hoverTracking: NSTrackingArea?

    public init(items: [Item], mode: Mode, look: Look = .grouped) {
        self.items = items
        self.mode = mode
        self.look = look
        itemWidth = look == .toolbar ? SLTheme.toolbarItemWidth : SLTheme.segmentWidth
        iconSide = look == .toolbar ? SLTheme.toolbarIconSize : SLTheme.iconSize
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: CGFloat(items.count) * itemWidth, height: SLTheme.controlHeight)))
        if mode == .selectOne, !items.isEmpty { selectedIndex = 0 }
        rebuildToolTips()
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: width(titled: titled), height: look == .toolbar ? SLTheme.toolbarChipSide : SLTheme.controlHeight)
    }

    /// The bar's width with titles (if every item has one) or with icons.
    public func width(titled: Bool) -> CGFloat { segmentWidths(titled: titled).reduce(0, +) }

    private func segmentWidths(titled: Bool) -> [CGFloat] {
        guard titled, items.allSatisfy({ $0.title != nil }) else { return Array(repeating: itemWidth, count: items.count) }
        return items.map { ceil(($0.title! as NSString).size(withAttributes: Self.titleAttributes).width) + 2 * Self.titlePadding }
    }

    public func index(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.y >= 0, point.y <= max(bounds.height, SLTheme.controlHeight) else { return nil }
        return items.indices.first { rect(forItem: $0).maxX > point.x }
    }

    /// Activates a segment as if clicked.
    public func press(at index: Int) {
        guard items.indices.contains(index), isEnabled else { return }
        if mode == .selectOne { selectedIndex = index }
        onChange?(index)
    }

    /// Segment `i`'s rect in this view (e.g. to anchor a popover to one item).
    public func rect(forItem i: Int) -> CGRect {
        guard titled else { return CGRect(x: CGFloat(i) * itemWidth, y: 0, width: itemWidth, height: bounds.height) }
        let widths = segmentWidths(titled: true)
        return CGRect(x: widths[..<i].reduce(0, +), y: 0, width: widths[i], height: bounds.height)
    }

    private func rebuildToolTips() {
        removeAllToolTips()
        for (i, item) in items.enumerated() { addToolTip(rect(forItem: i), owner: item.toolTip as NSString, userData: nil) }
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
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if look == .grouped {
            let r = SLTheme.cornerRadius
            SLTheme.controlFill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        }
        // The toolbar chip stays square, a point clear of each neighbour at a tight pitch.
        let enabled = isEnabled, chipSide = min(SLTheme.toolbarChipSide, itemWidth - 2)
        for i in items.indices {
            let rect = rect(forItem: i)
            let selected = mode == .selectOne && selectedIndex == i
            if let fill = backing(selected: selected, pressed: enabled && pressedIndex == i, hovered: enabled && hoverIndex == i) {
                let chip = look == .toolbar
                    ? CGRect(x: rect.midX - chipSide / 2, y: rect.midY - chipSide / 2, width: chipSide, height: chipSide)
                    : rect.insetBy(dx: selected ? 2 : 1, dy: selected ? 2 : 1)
                let radius = look == .toolbar ? 7 : SLTheme.cornerRadius - (selected ? 2 : 1)
                ctx.saveGState()
                if selected, look == .grouped {
                    ctx.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 1.5, color: SLTheme.selectionShadow.cgColor)
                }
                fill.setFill()
                NSBezierPath(roundedRect: chip, xRadius: radius, yRadius: radius).fill()
                ctx.restoreGState()
            }
            if showsDividers, i > 0 {
                SLTheme.toolbarDivider.setFill()
                NSRect(x: rect.minX - 0.5, y: rect.midY - 8, width: 1, height: 16).fill()
            }
            let color = SLTheme.label.withAlphaComponent(enabled ? 1 : 0.3)
            if titled, let title = items[i].title {
                var attributes = Self.titleAttributes
                attributes[.foregroundColor] = color
                let text = NSAttributedString(string: title, attributes: attributes)
                let size = text.size()
                text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
                continue
            }
            guard items[i].showsChevron else {
                let iconRect = CGRect(x: rect.midX - iconSide / 2, y: rect.midY - iconSide / 2, width: iconSide, height: iconSide)
                items[i].icon.draw(in: iconRect, color: color, context: ctx)
                continue
            }
            // A slightly smaller icon, nudged left, with the chevron in the chip's lower right.
            let side = iconSide - 2
            items[i].icon.draw(in: CGRect(x: rect.midX - side / 2 - 3, y: rect.midY - side / 2 + 1, width: side, height: side),
                               color: color, context: ctx)
            let c = CGPoint(x: rect.midX + 9, y: rect.midY - 7)
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addLines(between: [CGPoint(x: c.x - 2.5, y: c.y + 1.3), CGPoint(x: c.x, y: c.y - 1.2), CGPoint(x: c.x + 2.5, y: c.y + 1.3)])
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    private func backing(selected: Bool, pressed: Bool, hovered: Bool) -> NSColor? {
        if selected { return look == .toolbar ? SLTheme.toolSelected : SLTheme.selectionFill }
        if pressed { return SLTheme.controlPressed }
        if hovered { return SLTheme.controlHover }
        return nil
    }
}
