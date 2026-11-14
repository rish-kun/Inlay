import AppKit

/// A square icon button: transparent until hovered, like Shottr's toolbar buttons.
public final class SLIconButton: SLControl {
    public var icon: SLIcon { didSet { needsDisplay = true } }
    public var tint: NSColor? { didSet { needsDisplay = true } }
    public var side: CGFloat

    public init(icon: SLIcon, toolTip: String? = nil, side: CGFloat = SLTheme.controlHeight) {
        self.icon = icon
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        self.toolTip = toolTip
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    public override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = (tint ?? SLTheme.label).withAlphaComponent(isEnabled ? 1 : 0.35)
        let inset = (bounds.width - SLTheme.iconSize) / 2
        icon.draw(in: bounds.insetBy(dx: inset, dy: inset), color: color, context: ctx)
    }
}
