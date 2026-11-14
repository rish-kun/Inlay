import AppKit

/// A checkbox with a label, drawn in Snapline's style.
public final class SLCheckbox: SLControl {
    public var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var isOn = false { didSet { needsDisplay = true } }
    public var onChange: ((Bool) -> Void)?

    private let box: CGFloat = 14

    public init(title: String, isOn: Bool = false) {
        self.title = title
        self.isOn = isOn
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private var attrs: [NSAttributedString.Key: Any] {
        [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label.withAlphaComponent(isEnabled ? 1 : 0.4)]
    }

    public override var intrinsicContentSize: NSSize {
        let s = (title as NSString).size(withAttributes: attrs)
        return NSSize(width: box + 6 + ceil(s.width), height: max(18, ceil(s.height)))
    }

    public override func performPress() {
        guard isEnabled else { return }
        isOn.toggle()
        onChange?(isOn)
        onPress?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        let r = CGRect(x: 0.5, y: (bounds.height - box) / 2, width: box, height: box)
        let path = NSBezierPath(roundedRect: r, xRadius: 3.5, yRadius: 3.5)
        if isOn {
            SLTheme.accent.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            path.fill()
            if let ctx = NSGraphicsContext.current?.cgContext {
                SLIcon.check.draw(in: r.insetBy(dx: 1, dy: 1), color: .white, context: ctx)
            }
        } else {
            (stateFill(idle: SLTheme.fieldBackground) ?? SLTheme.fieldBackground).setFill()
            path.fill()
            SLTheme.separator.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        let size = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: box + 6, y: (bounds.height - size.height) / 2), withAttributes: attrs)
    }
}
