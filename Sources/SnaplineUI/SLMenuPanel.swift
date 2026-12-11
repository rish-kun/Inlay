import AppKit

/// A kit-drawn menu (menu-bar dropdown, the editor's overflow): rows with an optional
/// checkmark, icon and right-aligned shortcut, plus separators. Shown inside an `SLPopover`,
/// which hands it the arrow keys (move the highlight), Return and Space (choose), and typed keys:
/// a row's shortcut ("S", "⌘V") chooses that row, any other letter highlights the next row starting
/// with it. Those keys stop at the menu while it's open, even with nothing highlighted, so none
/// reaches the window underneath.
public final class SLMenuPanel: NSView, SLPopoverKeyHandling {
    public enum Row {
        case item(title: String, icon: SLIcon? = nil, shortcut: String?, checked: Bool?, action: @MainActor () -> Void)
        case separator
    }

    public static let rowHeight: CGFloat = 24
    static let separatorHeight: CGFloat = 9
    static let iconSide: CGFloat = 16
    public var onActivate: (() -> Void)?
    private let rows: [Row]
    /// The highlighted row, from the pointer or the arrow keys.
    public private(set) var highlightedRow: Int?
    private let width: CGFloat
    /// Where titles start: after the checkmark column, and the icon column when any row has an icon.
    private let titleX: CGFloat

    public init(rows: [Row]) {
        self.rows = rows
        let hasIcons = rows.contains { if case .item(_, .some, _, _, _) = $0 { true } else { false } }
        titleX = hasIcons ? 26 + Self.iconSide + 8 : 26
        var w: CGFloat = 160
        for r in rows {
            if case .item(let title, _, let shortcut, _, _) = r {
                let t = (title as NSString).size(withAttributes: [.font: SLTheme.bodyFont]).width
                let s = shortcut.map { ($0 as NSString).size(withAttributes: [.font: SLTheme.bodyFont]).width + 24 } ?? 0
                w = max(w, ceil(t + s) + titleX + 18)
            }
        }
        width = w
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private func height(of r: Row) -> CGFloat {
        if case .separator = r { return Self.separatorHeight }
        return Self.rowHeight
    }

    public override var fittingSize: NSSize { NSSize(width: width, height: rows.reduce(0) { $0 + height(of: $1) }) }
    public override var isFlipped: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Row frames, top to bottom, in this view's y-up coordinates.
    private func frames() -> [CGRect] {
        var y = bounds.height
        return rows.map { r in
            let h = height(of: r)
            y -= h
            return CGRect(x: 0, y: y, width: bounds.width, height: h)
        }
    }

    /// The selectable item under `p`; separators return nil.
    public func rowIndex(at p: CGPoint) -> Int? {
        for (i, f) in frames().enumerated() where f.contains(p) {
            if case .item = rows[i] { return i }
            return nil
        }
        return nil
    }

    /// Each row's title, nil for a separator (tests find rows by title, not position).
    var titles: [String?] {
        rows.map { if case .item(let title, _, _, _, _) = $0 { title } else { nil } }
    }

    /// The row titled `title`.
    func row(titled title: String) -> Int? { titles.firstIndex(of: title) }

    public func activate(row i: Int) {
        guard rows.indices.contains(i), case .item(_, _, _, _, let action) = rows[i] else { return }
        onActivate?()
        action()
    }

    /// Moves the highlight `step` items down (up when negative), skipping separators and
    /// stopping at the ends; with nothing highlighted, Down starts at the top and Up at the bottom.
    public func moveHighlight(_ step: Int) {
        let items = rows.indices.filter { if case .item = rows[$0] { true } else { false } }
        guard let first = items.first, let last = items.last else { return }
        guard let h = highlightedRow, let k = items.firstIndex(of: h) else { return setHighlight(step > 0 ? first : last) }
        setHighlight(items[min(max(k + step, 0), items.count - 1)])
    }

    public func popoverKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 125: moveHighlight(1)                       // ↓
        case 126: moveHighlight(-1)                      // ↑
        case 123, 124: break                             // ← →: no submenus, but not the window's either
        case 36, 76, 49:                                 // Return, Enter, Space: nothing to choose until a row is highlighted
            if let h = highlightedRow { activate(row: h) }
        default:
            guard let chord = Self.chord(event) else { return false }
            if let i = row(withShortcut: chord) { activate(row: i); return true }
            // Without ⌘ or ⌃, a letter or digit no row answers to highlights the next row whose
            // title starts with it, as a menu's type-select does; ⌘ chords go on to the menu bar.
            guard event.modifierFlags.isDisjoint(with: [.command, .control]), let c = chord.last,
                  c.isLetter || c.isNumber else { return false }
            highlightNext(startingWith: c)
        }
        return true
    }

    /// The key as a shortcut column shows it ("S", "⌘V", "⇧⌘O"); nil for a key with no character.
    static func chord(_ event: NSEvent) -> String? {
        guard let key = event.charactersIgnoringModifiers?.uppercased(), let c = key.first, !c.isWhitespace, !c.isNewline,
              c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let flags = event.modifierFlags
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + key
    }

    /// The row whose shortcut is `chord`; a shortcut like "1 or 2" answers to either key.
    func row(withShortcut chord: String) -> Int? {
        rows.indices.first { i in
            guard case .item(_, _, let shortcut?, _, _) = rows[i] else { return false }
            return shortcut.uppercased().components(separatedBy: " OR ").contains(chord)
        }
    }

    /// Type-select: the next row after the highlight whose title starts with `c`, wrapping round,
    /// so pressing a letter again steps through the rows that share it.
    func highlightNext(startingWith c: Character) {
        let key = String(c).lowercased(), start = highlightedRow ?? -1
        let order = rows.indices.map { (start + 1 + $0) % rows.count }
        let match = order.first { i in
            guard case .item(let title, _, _, _, _) = rows[i] else { return false }
            return title.lowercased().hasPrefix(key)
        }
        if let match { setHighlight(match) }
    }

    public override func mouseMoved(with e: NSEvent) { setHighlight(rowIndex(at: convert(e.locationInWindow, from: nil))) }
    public override func mouseExited(with e: NSEvent) { setHighlight(nil) }
    public override func mouseUp(with e: NSEvent) {
        if let i = rowIndex(at: convert(e.locationInWindow, from: nil)) { activate(row: i) }
    }

    private func setHighlight(_ i: Int?) {
        guard i != highlightedRow else { return }
        highlightedRow = i
        needsDisplay = true
        rowElements.announceHighlight(i, in: self)
    }

    // MARK: Accessibility

    /// VoiceOver: a menu of menu items (separators left out), each with its title and checkmark,
    /// pressed to choose it; the highlight is the selected item.
    private let rowElements = SLItemElements()
    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .menu }

    public override func accessibilityChildren() -> [Any]? {
        let frames = frames()
        let all = rowElements.children(of: self, count: rows.count, press: { [weak self] i in
            guard let self else { return false }
            activate(row: i)
            return true
        }) { i, e in
            guard case .item(let title, _, _, let checked, _) = rows[i] else { return e.setAccessibilityRole(.unknown) }
            SLItemElements.menuItem(e, title: title, checked: checked, selected: highlightedRow == i, frame: frames[i])
        }
        return all.indices.filter { if case .item = rows[$0] { true } else { false } }.map { all[$0] }
    }

    public override func accessibilitySelectedChildren() -> [Any]? {
        _ = accessibilityChildren()
        return highlightedRow.flatMap { rowElements.elements.indices.contains($0) ? [rowElements.elements[$0]] : nil } ?? []
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { NSAccessibility.post(element: self, notification: NSAccessibility.Notification(rawValue: "AXMenuOpened")) }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, f) in frames().enumerated() {
            switch rows[i] {
            case .separator:
                SLTheme.separator.setFill()
                CGRect(x: 8, y: f.midY, width: f.width - 16, height: 1).fill()
            case .item(let title, let icon, let shortcut, let checked, _):
                let highlighted = highlightedRow == i
                if highlighted {
                    SLTheme.accent.setFill()
                    NSBezierPath(roundedRect: f.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
                }
                let color: NSColor = highlighted ? SLTheme.onAccent : SLTheme.label
                if checked == true {
                    SLIcon.check.draw(in: CGRect(x: 8, y: f.midY - 6, width: 12, height: 12), color: color, context: ctx)
                }
                if let icon {
                    let side = Self.iconSide
                    icon.draw(in: CGRect(x: 26, y: f.midY - side / 2, width: side, height: side), color: color, context: ctx)
                }
                let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: color]
                let ts = (title as NSString).size(withAttributes: attrs)
                (title as NSString).draw(at: NSPoint(x: titleX, y: f.midY - ts.height / 2), withAttributes: attrs)
                if let shortcut {
                    let sAttrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: highlighted ? SLTheme.onAccent.withAlphaComponent(0.8) : SLTheme.info]
                    let ss = (shortcut as NSString).size(withAttributes: sAttrs)
                    (shortcut as NSString).draw(at: NSPoint(x: f.maxX - ss.width - 12, y: f.midY - ss.height / 2), withAttributes: sAttrs)
                }
            }
        }
    }
}
