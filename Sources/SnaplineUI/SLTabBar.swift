import AppKit

/// Icon-over-label tabs for the Settings window: the selected tab gets a rounded backing and
/// the system accent colour, as in Shottr's preferences.
public final class SLTabBar: SLControl {
    public let items: [(icon: SLIcon, title: String)]
    public var selectedIndex = 0 { didSet { needsDisplay = true } }
    public var onChange: ((Int) -> Void)?
    static let itemWidth: CGFloat = 62
    static let itemHeight: CGFloat = 56
    private var pressed: Int?

    public init(items: [(icon: SLIcon, title: String)]) {
        self.items = items
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(items.count) * Self.itemWidth, height: Self.itemHeight) }

    public func index(at p: CGPoint) -> Int? {
        let i = Int(p.x / Self.itemWidth)
        return p.x >= 0 && items.indices.contains(i) ? i : nil
    }

    public func select(_ i: Int, fromUser: Bool) {
        guard items.indices.contains(i) else { return }
        selectedIndex = i
        if fromUser { onChange?(i) }
    }

    public override func mouseDown(with event: NSEvent) { pressed = index(at: convert(event.locationInWindow, from: nil)) }
    public override func mouseUp(with event: NSEvent) {
        if let p = pressed, p == index(at: convert(event.locationInWindow, from: nil)) { select(p, fromUser: true) }
        pressed = nil
    }

    // MARK: Accessibility

    /// VoiceOver: a tab group, one tab (radio button) per item; pressing one selects it.
    public override var accessibilityKind: NSAccessibility.Role? { .tabGroup }
    private let tabElements = SLItemElements()

    public override func accessibilityChildren() -> [Any]? {
        tabElements.children(of: self, count: items.count, press: { [weak self] i in
            guard let self, isEnabled else { return false }
            select(i, fromUser: true)
            return true
        }) { i, e in
            SLItemElements.choice(e, title: items[i].title, selected: i == selectedIndex, enabled: isEnabled,
                                  frame: CGRect(x: CGFloat(i) * Self.itemWidth, y: 0, width: Self.itemWidth, height: bounds.height))
        }
    }

    public override func accessibilityTabs() -> [Any]? { accessibilityChildren() }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, item) in items.enumerated() {
            let r = CGRect(x: CGFloat(i) * Self.itemWidth, y: 0, width: Self.itemWidth, height: bounds.height).insetBy(dx: 2, dy: 0)
            let selected = i == selectedIndex
            if selected {
                SLTheme.tabSelected.setFill()
                NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            }
            // The icon carries the accent; the title stays in `label` so it reads on the dark backing too.
            let color = selected ? SLTheme.accentInk : SLTheme.tabInactive
            item.icon.draw(in: CGRect(x: r.midX - 13, y: r.maxY - 31, width: 26, height: 26), color: color, context: ctx)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: selected ? SLTheme.label : color]
            let s = (item.title as NSString).size(withAttributes: attrs)
            (item.title as NSString).draw(at: NSPoint(x: r.midX - s.width / 2, y: r.minY + 7), withAttributes: attrs)
        }
    }
}
