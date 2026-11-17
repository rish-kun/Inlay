import AppKit

/// A checkbox with a label: a rounded square filled with the system accent when on.
public final class SLCheckbox: SLControl {
    public var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var isOn = false { didSet { needsDisplay = true } }
    public var onChange: ((Bool) -> Void)?

    nonisolated static let box: CGFloat = 16

    public init(title: String, isOn: Bool = false) {
        self.title = title
        self.isOn = isOn
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var accessibilityKind: NSAccessibility.Role? { .checkBox }
    public override func accessibilityLabel() -> String? { title }
    public override func accessibilityValue() -> Any? { isOn ? 1 : 0 }

    private var attrs: [NSAttributedString.Key: Any] { SLToggleDrawing.titleAttributes(enabled: isEnabled) }

    public override var intrinsicContentSize: NSSize { SLToggleDrawing.size(title: title, attrs: attrs) }

    public override func performPress() {
        guard isEnabled else { return }
        isOn.toggle()
        onChange?(isOn)
        onPress?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        let b = Self.box
        let r = CGRect(x: 0, y: ((bounds.height - b) / 2).rounded(), width: b, height: b)
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        if isOn {
            SLTheme.controlAccent.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            path.fill()
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                let check = CGMutablePath()
                check.move(to: CGPoint(x: r.minX + 4, y: r.midY + 0.2))
                check.addLine(to: CGPoint(x: r.minX + 6.8, y: r.minY + 4.2))
                check.addLine(to: CGPoint(x: r.maxX - 3.8, y: r.maxY - 4))
                ctx.addPath(check)
                ctx.setLineWidth(2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.strokePath()
                ctx.restoreGState()
            }
        } else {
            SLToggleDrawing.offFill(self).setFill()
            path.fill()
            SLToggleDrawing.strokeOff(path)
        }
        SLToggleDrawing.drawTitle(title, attrs: attrs, x: b + 7, in: bounds)
    }
}

/// Shared drawing for checkboxes and radio buttons.
enum SLToggleDrawing {
    static func titleAttributes(enabled: Bool) -> [NSAttributedString.Key: Any] {
        [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label.withAlphaComponent(enabled ? 1 : 0.4)]
    }

    static func size(title: String, attrs: [NSAttributedString.Key: Any]) -> NSSize {
        let s = (title as NSString).size(withAttributes: attrs)
        return NSSize(width: SLCheckbox.box + 7 + ceil(s.width), height: max(20, ceil(s.height)))
    }

    @MainActor static func offFill(_ control: SLControl) -> NSColor {
        control.isPressed ? SLTheme.controlPressed : SLTheme.toggleOff
    }

    /// Light mode draws a hairline around unchecked boxes; dark mode relies on the fill.
    @MainActor static func strokeOff(_ path: NSBezierPath) {
        guard NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .aqua else { return }
        NSColor(white: 0, alpha: 0.22).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    static func drawTitle(_ title: String, attrs: [NSAttributedString.Key: Any], x: CGFloat, in bounds: CGRect) {
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - s.height) / 2), withAttributes: attrs)
    }
}
