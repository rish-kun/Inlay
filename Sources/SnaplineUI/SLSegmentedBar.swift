import AppKit

/// A row of icon segments: either a group (the options panel's, Shottr's: the selected segment a
/// filled accent chip with white content, the others divided by thin lines) or Shottr's flat
/// toolbar look, where only the selected tool gets a rounded backing and buttons may be divided. A
/// grouped bar whose items have titles can show those instead of the icons (`showsTitles`),
/// each segment as wide as its title, like Shottr's Blur | Blur Text | Erase.
public final class SLSegmentedBar: SLControl {
    public enum Look: Sendable {
        /// Segments divided by thin lines; the selection is a filled accent chip.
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
    /// Titles' font and the room either side of each (Shottr's options panel sets them small).
    public var titleFont = NSFont.systemFont(ofSize: 12) { didSet { metricsChanged() } }
    public var titlePadding: CGFloat = 10 { didSet { metricsChanged() } }
    /// A grouped bar's height (a toolbar's is its chip's).
    public var barHeight = SLTheme.controlHeight { didSet { metricsChanged() } }
    private var titleAttributes: [NSAttributedString.Key: Any] { [.font: titleFont] }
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
        NSSize(width: width(titled: titled), height: look == .toolbar ? SLTheme.toolbarChipSide : barHeight)
    }

    private func metricsChanged() {
        invalidateIntrinsicContentSize()
        rebuildToolTips()
        needsDisplay = true
    }

    /// The bar's width with titles (if every item has one) or with icons.
    public func width(titled: Bool) -> CGFloat { segmentWidths(titled: titled).reduce(0, +) }

    private func segmentWidths(titled: Bool) -> [CGFloat] {
        guard titled, items.allSatisfy({ $0.title != nil }) else { return Array(repeating: itemWidth, count: items.count) }
        return items.map { ceil(($0.title! as NSString).size(withAttributes: titleAttributes).width) + 2 * titlePadding }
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
        // The toolbar chip stays square, a point clear of each neighbour at a tight pitch.
        let enabled = isEnabled, chipSide = min(SLTheme.toolbarChipSide, itemWidth - 2)
        for i in items.indices {
            let rect = rect(forItem: i)
            let selected = mode == .selectOne && selectedIndex == i
            if let fill = backing(selected: selected, pressed: enabled && pressedIndex == i, hovered: enabled && hoverIndex == i) {
                let chip = look == .toolbar
                    ? CGRect(x: rect.midX - chipSide / 2, y: rect.midY - chipSide / 2, width: chipSide, height: chipSide)
                    : rect.insetBy(dx: 1, dy: 1)
                let radius = look == .toolbar ? 7 : SLTheme.cornerRadius - 1
                // A disabled bar's chip dims with its content.
                (enabled ? fill : fill.withAlphaComponent(fill.alphaComponent * 0.4)).setFill()
                NSBezierPath(roundedRect: chip, xRadius: radius, yRadius: radius).fill()
            }
            // A grouped bar's lines stop short of the selected chip, as Shottr's do.
            let divided = look == .grouped ? !(mode == .selectOne && (selectedIndex == i || selectedIndex == i - 1)) : showsDividers
            if divided, i > 0 {
                SLTheme.toolbarDivider.setFill()
                let h: CGFloat = look == .grouped ? 12 : 16
                NSRect(x: rect.minX - 0.5, y: rect.midY - h / 2, width: 1, height: h).fill()
            }
            let onAccent = selected && look == .grouped
            let color = (onAccent ? NSColor.white : SLTheme.label).withAlphaComponent(enabled ? 1 : onAccent ? 0.6 : 0.3)
            if titled, let title = items[i].title {
                var attributes = titleAttributes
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

    // MARK: Accessibility

    /// VoiceOver: a radio group (one segment stays selected) or a group of buttons, one child per segment.
    public override var accessibilityKind: NSAccessibility.Role? { mode == .selectOne ? .radioGroup : .group }
    private var segmentElements: [SegmentElement] = []

    public override func accessibilityChildren() -> [Any]? {
        if segmentElements.count != items.count { segmentElements = items.indices.map { i in
            SegmentElement { [weak self] in
                guard let self, isEnabled, items.indices.contains(i) else { return false }
                press(at: i)
                return true
            }
        } }
        for (i, e) in segmentElements.enumerated() {
            e.setAccessibilityParent(self)
            e.setAccessibilityRole(mode == .selectOne ? .radioButton : .button)
            e.setAccessibilityLabel(items[i].title.map { showsTitles ? $0 : items[i].toolTip } ?? items[i].toolTip)
            e.setAccessibilityValue(mode == .selectOne ? NSNumber(value: selectedIndex == i) : nil)
            e.setAccessibilityEnabled(isEnabled)
            e.setAccessibilityFrameInParentSpace(rect(forItem: i))
        }
        return segmentElements
    }

    private func backing(selected: Bool, pressed: Bool, hovered: Bool) -> NSColor? {
        if selected { return look == .toolbar ? SLTheme.toolSelected : SLTheme.controlAccent }
        if pressed { return SLTheme.controlPressed }
        if hovered { return SLTheme.controlHover }
        return nil
    }
}

/// One segment for VoiceOver: pressing it presses the segment.
private final class SegmentElement: NSAccessibilityElement {
    private let pressSegment: @MainActor @Sendable () -> Bool

    init(press: @escaping @MainActor @Sendable () -> Bool) {
        pressSegment = press
        super.init()
    }

    // Accessibility calls come on the main thread.
    override func accessibilityPerformPress() -> Bool {
        let press = pressSegment
        return MainActor.assumeIsolated { press() }
    }
}
