import AppKit

/// Shared look for field-like controls.
enum SLFieldDrawing {
    /// Light mode outlines fields with a hairline; dark mode relies on the fill.
    @MainActor static func strokeLight(_ path: NSBezierPath) {
        guard NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .aqua else { return }
        NSColor(white: 0, alpha: 0.14).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// A clickable field showing a file path, truncated at the tail (Shottr's "Screenshots folder").
public final class SLPathField: SLControl {
    public var text: String { didSet { needsDisplay = true; toolTip = text } }

    public init(_ text: String = "") {
        self.text = text
        super.init(frame: .zero)
        toolTip = text
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 216, height: 26) }

    /// VoiceOver: a button whose value is the path; its label is the tooltip unless that's only
    /// the path again.
    public override var accessibilityKind: NSAccessibility.Role? { .button }
    public override func accessibilityValue() -> Any? { text }
    public override func accessibilityLabel() -> String? { super.accessibilityLabel().flatMap { $0 == text ? nil : $0 } }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius)
        SLTheme.fieldBackground.setFill()
        path.fill()
        if let state = stateFill() { state.setFill(); path.fill() }
        SLFieldDrawing.strokeLight(path)
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: SLTheme.label, .paragraphStyle: p]
        let h = (text as NSString).size(withAttributes: attrs).height
        (text as NSString).draw(with: CGRect(x: 10, y: (bounds.height - h) / 2, width: bounds.width - 20, height: h),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }
}
