import AppKit

/// Icon-over-label tabs for the Settings window (Shottr-style preferences tabs).
public final class SLTabBar: SLControl {
    public let items: [(icon: SLIcon, title: String)]
    public var selectedIndex = 0 { didSet { needsDisplay = true } }
    public var onChange: ((Int) -> Void)?
    private let itemWidth: CGFloat = 70
    private var pressed: Int?

    public init(items: [(icon: SLIcon, title: String)]) {
        self.items = items
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(items.count) * itemWidth, height: 50) }

    public func index(at p: CGPoint) -> Int? {
        let i = Int(p.x / itemWidth)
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

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.smallFont, .foregroundColor: SLTheme.label]
        for (i, item) in items.enumerated() {
            let r = CGRect(x: CGFloat(i) * itemWidth, y: 0, width: itemWidth, height: bounds.height).insetBy(dx: 3, dy: 2)
            if i == selectedIndex {
                SLTheme.controlPressed.setFill()
                NSBezierPath(roundedRect: r, xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius).fill()
            }
            let color = i == selectedIndex ? SLTheme.accent : SLTheme.label
            item.icon.draw(in: CGRect(x: r.midX - 10, y: r.maxY - 26, width: 20, height: 20), color: color, context: ctx)
            let s = (item.title as NSString).size(withAttributes: attrs)
            (item.title as NSString).draw(at: NSPoint(x: r.midX - s.width / 2, y: r.minY + 3), withAttributes: attrs)
        }
    }
}
