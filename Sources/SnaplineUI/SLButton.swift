import AppKit

/// A text button. `.primary` is a raised accent tile; `.secondary` is a field-coloured fill, edged
/// with a hairline in light mode as fields are.
public final class SLButton: SLControl {
    public enum Style: Sendable { case primary, secondary }
    public var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public let style: Style

    public init(title: String, style: Style = .secondary) {
        self.title = title
        self.style = style
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var accessibilityKind: NSAccessibility.Role? { .button }
    public override func accessibilityLabel() -> String? { title }

    private var attrs: [NSAttributedString.Key: Any] {
        let color: NSColor = style == .primary ? SLTheme.onAccent : SLTheme.label
        return [.font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: color.withAlphaComponent(isEnabled ? 1 : 0.45)]
    }

    public override var intrinsicContentSize: NSSize {
        let s = (title as NSString).size(withAttributes: attrs)
        return NSSize(width: ceil(s.width) + 28, height: 28)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius)
        if style == .primary {
            let pressed = isEnabled && isPressed
            let fill = pressed ? SLTheme.accentPressed : isEnabled && isHovered ? SLTheme.accentHover : SLTheme.accent
            // Half a point of room below the shape: the tile's shadow is halved; pressed, it sits down.
            SLTheme.drawRaisedTile(path, fill: fill.withAlphaComponent(isEnabled ? 1 : 0.4), compact: true, flat: pressed)
        } else {
            SLTheme.fieldBackground.setFill()
            path.fill()
            (stateFill() ?? .clear).setFill()
            path.fill()
        }
        if style == .secondary { SLFieldDrawing.strokeLight(path) }
        drawKeyFocusRing(path)
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: attrs)
    }
}
