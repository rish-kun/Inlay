import AppKit

/// A pop-up choice: a kit-drawn button that opens an `SLPopover` list.
public final class SLDropdown: SLControl {
    public private(set) var options: [String]
    public private(set) var selectedIndex: Int = 0
    public var onChange: ((Int) -> Void)?
    public var title: String { options.indices.contains(selectedIndex) ? options[selectedIndex] : "" }

    /// Internal for tests.
    let popover = SLPopover()

    public init(options: [String], selected: Int = 0) {
        self.options = options
        self.selectedIndex = selected
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var accessibilityKind: NSAccessibility.Role? { .popUpButton }
    public override func accessibilityValue() -> Any? { title }

    public func select(_ index: Int, fromUser: Bool) {
        guard options.indices.contains(index) else { return }
        let changed = index != selectedIndex
        selectedIndex = index
        invalidateIntrinsicContentSize()
        needsDisplay = true
        if fromUser && changed { onChange?(index) }
    }

    private var attrs: [NSAttributedString.Key: Any] { [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label] }

    public override var intrinsicContentSize: NSSize {
        let widest = options.map { ($0 as NSString).size(withAttributes: attrs).width }.max() ?? 0
        return NSSize(width: ceil(widest) + 44, height: 26)
    }

    public override func performPress() {
        guard isEnabled else { return }
        if popover.isShown { popover.close(); return }
        let list = SLMenuList(options: options, selected: selectedIndex, width: max(bounds.width, intrinsicContentSize.width))
        list.onPick = { [weak self] i in
            self?.popover.close()
            self?.select(i, fromUser: true)
        }
        popover.show(content: list, relativeTo: self, edge: .below)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius)
        SLTheme.fieldBackground.setFill()
        path.fill()
        if let state = stateFill() { state.setFill(); path.fill() }
        SLFieldDrawing.strokeLight(path)
        let size = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: 11, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        if let ctx = NSGraphicsContext.current?.cgContext {
            SLIcon.chevronUpDown.draw(in: CGRect(x: bounds.width - 24, y: bounds.midY - 7, width: 14, height: 14),
                                      color: SLTheme.label, context: ctx)
        }
    }
}

/// The list shown by `SLDropdown`. It opens with the checked row highlighted. Its popover hands it
/// the arrow keys (move the highlight), Return and Space (pick the highlighted row, or keep the
/// choice when the pointer has cleared the highlight) and letters (highlight the next row starting
/// with it); Esc closes the popover, as in `SLMenuPanel`. No key without ⌘ gets past the popover
/// while it's open, so none reaches the window underneath.
final class SLMenuList: NSView, SLPopoverKeyHandling {
    var onPick: ((Int) -> Void)?
    private let options: [String]
    private let selected: Int
    private let rowHeight: CGFloat = 22
    /// The highlighted row, from the pointer or the arrow keys.
    private(set) var highlighted: Int?
    private let width: CGFloat

    init(options: [String], selected: Int, width: CGFloat) {
        self.options = options
        self.selected = selected
        self.width = width
        highlighted = options.indices.contains(selected) ? selected : (options.isEmpty ? nil : 0)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(options.count) * 22))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var fittingSize: NSSize { NSSize(width: width, height: CGFloat(options.count) * rowHeight) }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func row(at p: CGPoint) -> Int? {
        let i = Int(p.y / rowHeight)
        return options.indices.contains(i) && p.x >= 0 && p.x <= bounds.width ? i : nil
    }

    override func mouseMoved(with e: NSEvent) { setHighlight(row(at: convert(e.locationInWindow, from: nil))) }
    override func mouseExited(with e: NSEvent) { setHighlight(nil) }
    override func mouseUp(with e: NSEvent) { if let i = row(at: convert(e.locationInWindow, from: nil)) { onPick?(i) } }

    /// Moves the highlight `step` rows down (up when negative), stopping at the ends; with nothing
    /// highlighted (the pointer left the list), the first press lands on the checked row.
    func moveHighlight(_ step: Int) {
        guard !options.isEmpty else { return }
        setHighlight(highlighted.map { min(max($0 + step, 0), options.count - 1) } ?? checkedOrFirst)
    }

    private var checkedOrFirst: Int { options.indices.contains(selected) ? selected : 0 }

    func popoverKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 125: moveHighlight(1)                       // ↓
        case 126: moveHighlight(-1)                      // ↑
        case 123, 124: break                             // ← →: nothing to move to, but not the window's either
        case 36, 76, 49:                                 // Return, Enter, Space
            if !options.isEmpty { onPick?(highlighted ?? checkedOrFirst) }
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control]), let c = event.charactersIgnoringModifiers?.first,
                  c.isLetter || c.isNumber else { return false }
            highlightNext(startingWith: c)
        }
        return true
    }

    /// Type-to-select: the next row after the highlight whose title starts with `c`, wrapping
    /// round, so pressing a letter again steps through the rows that share it.
    func highlightNext(startingWith c: Character) {
        let key = String(c).lowercased(), start = highlighted ?? -1
        let order = options.indices.map { (start + 1 + $0) % options.count }
        if let i = order.first(where: { options[$0].lowercased().hasPrefix(key) }) { setHighlight(i) }
    }

    private func setHighlight(_ i: Int?) {
        guard i != highlighted else { return }
        highlighted = i
        needsDisplay = true
        rowElements.announceHighlight(i, in: self)
    }

    // MARK: Accessibility

    /// VoiceOver: a menu of the options, the chosen one checked, the highlight selected; pressing
    /// one picks it.
    private let rowElements = SLItemElements()
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .menu }

    override func accessibilityChildren() -> [Any]? {
        rowElements.children(of: self, count: options.count, press: { [weak self] i in
            guard let self, options.indices.contains(i) else { return false }
            onPick?(i)
            return true
        }) { i, e in
            // The parent space is bottom-up even though the list is flipped: row 0 is the top one.
            let r = CGRect(x: 0, y: bounds.height - CGFloat(i + 1) * rowHeight, width: bounds.width, height: rowHeight)
            SLItemElements.menuItem(e, title: options[i], checked: i == selected, selected: highlighted == i, frame: r)
        }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        _ = accessibilityChildren()
        return highlighted.map { [rowElements.elements[$0]] } ?? []
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { NSAccessibility.post(element: self, notification: NSAccessibility.Notification(rawValue: "AXMenuOpened")) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label]
        for (i, o) in options.enumerated() {
            let r = CGRect(x: 0, y: CGFloat(i) * rowHeight, width: bounds.width, height: rowHeight)
            if highlighted == i {
                SLTheme.controlHover.setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            }
            if i == selected, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: r.minY * 2 + rowHeight)
                ctx.scaleBy(x: 1, y: -1)
                SLIcon.check.draw(in: CGRect(x: 5, y: r.minY + 5, width: 12, height: 12), color: SLTheme.label, context: ctx)
                ctx.restoreGState()
            }
            let s = (o as NSString).size(withAttributes: attrs)
            (o as NSString).draw(at: NSPoint(x: 22, y: r.minY + (rowHeight - s.height) / 2), withAttributes: attrs)
        }
    }
}
