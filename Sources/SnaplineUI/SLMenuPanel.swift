import AppKit

/// A kit-drawn menu (used for the menu-bar dropdown): rows with optional checkmark and a
/// right-aligned shortcut, plus separators. Shown inside an `SLPopover`.
public final class SLMenuPanel: NSView {
    public enum Row {
        case item(title: String, shortcut: String?, checked: Bool?, action: @MainActor () -> Void)
        case separator
    }

    public static let rowHeight: CGFloat = 24
    static let separatorHeight: CGFloat = 9
    public var onActivate: (() -> Void)?
    private let rows: [Row]
    private var hover: Int?
    private let width: CGFloat

    public init(rows: [Row]) {
        self.rows = rows
        var w: CGFloat = 160
        for r in rows {
            if case .item(let title, let shortcut, _, _) = r {
                let t = (title as NSString).size(withAttributes: [.font: SLTheme.bodyFont]).width
                let s = shortcut.map { ($0 as NSString).size(withAttributes: [.font: SLTheme.bodyFont]).width + 24 } ?? 0
                w = max(w, ceil(t + s) + 44)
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

    public func activate(row i: Int) {
        guard rows.indices.contains(i), case .item(_, _, _, let action) = rows[i] else { return }
        onActivate?()
        action()
    }

    public override func mouseMoved(with e: NSEvent) { setHover(rowIndex(at: convert(e.locationInWindow, from: nil))) }
    public override func mouseExited(with e: NSEvent) { setHover(nil) }
    public override func mouseUp(with e: NSEvent) {
        if let i = rowIndex(at: convert(e.locationInWindow, from: nil)) { activate(row: i) }
    }

    private func setHover(_ i: Int?) {
        guard i != hover else { return }
        hover = i
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, f) in frames().enumerated() {
            switch rows[i] {
            case .separator:
                SLTheme.separator.setFill()
                CGRect(x: 8, y: f.midY, width: f.width - 16, height: 1).fill()
            case .item(let title, let shortcut, let checked, _):
                let highlighted = hover == i
                if highlighted {
                    SLTheme.accent.setFill()
                    NSBezierPath(roundedRect: f.insetBy(dx: 2, dy: 1), xRadius: 4, yRadius: 4).fill()
                }
                let color: NSColor = highlighted ? .white : SLTheme.label
                if checked == true {
                    SLIcon.check.draw(in: CGRect(x: 8, y: f.midY - 6, width: 12, height: 12), color: color, context: ctx)
                }
                let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: color]
                let ts = (title as NSString).size(withAttributes: attrs)
                (title as NSString).draw(at: NSPoint(x: 26, y: f.midY - ts.height / 2), withAttributes: attrs)
                if let shortcut {
                    let sAttrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: highlighted ? NSColor(white: 1, alpha: 0.8) : SLTheme.info]
                    let ss = (shortcut as NSString).size(withAttributes: sAttrs)
                    (shortcut as NSString).draw(at: NSPoint(x: f.maxX - ss.width - 12, y: f.midY - ss.height / 2), withAttributes: sAttrs)
                }
            }
        }
    }
}
