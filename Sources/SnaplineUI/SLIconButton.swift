import AppKit

/// A square icon button: transparent until hovered, like Shottr's toolbar buttons.
public final class SLIconButton: SLControl {
    public var icon: SLIcon { didSet { needsDisplay = true } }
    public var tint: NSColor? { didSet { needsDisplay = true } }
    public var side: CGFloat
    public var iconSide: CGFloat

    public init(icon: SLIcon, toolTip: String? = nil, side: CGFloat = SLTheme.controlHeight, iconSide: CGFloat = SLTheme.iconSize) {
        self.icon = icon
        self.side = side
        self.iconSide = iconSide
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        self.toolTip = toolTip
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }
    public override var accessibilityKind: NSAccessibility.Role? { .button }

    public override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = (tint ?? SLTheme.label).withAlphaComponent(isEnabled ? 1 : 0.35)
        icon.draw(in: CGRect(x: bounds.midX - iconSide / 2, y: bounds.midY - iconSide / 2, width: iconSide, height: iconSide),
                  color: color, context: ctx)
    }
}
