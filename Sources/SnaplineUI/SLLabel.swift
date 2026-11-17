import AppKit

/// Static text drawn directly (no NSTextField).
public final class SLLabel: NSView {
    public enum Style: Sendable { case body, info, title, small, hud, display }

    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var style: Style { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var color: NSColor? { didSet { needsDisplay = true } }
    public var alignment: NSTextAlignment = .left { didSet { needsDisplay = true } }
    /// When set, text wraps to this width.
    public var maxWidth: CGFloat? { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }

    public init(_ text: String, style: Style = .body) {
        self.text = text
        self.style = style
        super.init(frame: .zero)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    // VoiceOver reads the text (an empty label stays out of the way).
    public override func isAccessibilityElement() -> Bool { !text.isEmpty }
    public override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    public override func accessibilityValue() -> Any? { text }

    private var attributes: [NSAttributedString.Key: Any] {
        let font: NSFont, defaultColor: NSColor
        switch style {
        case .body: font = SLTheme.bodyFont; defaultColor = SLTheme.label
        case .info: font = SLTheme.infoFont; defaultColor = SLTheme.info
        case .title: font = SLTheme.titleFont; defaultColor = SLTheme.label
        case .small: font = SLTheme.smallFont; defaultColor = SLTheme.info
        case .hud: font = SLTheme.bodyFont; defaultColor = SLTheme.hudText
        case .display: font = .systemFont(ofSize: 56, weight: .semibold); defaultColor = SLTheme.hudText
        }
        return [.font: font, .foregroundColor: color ?? defaultColor]
    }

    private var paragraphAttributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        p.lineBreakMode = .byWordWrapping
        var a = attributes
        a[.paragraphStyle] = p
        return a
    }

    public override var intrinsicContentSize: NSSize {
        if let maxWidth {
            let r = (text as NSString).boundingRect(with: NSSize(width: maxWidth, height: 10_000),
                                                    options: [.usesLineFragmentOrigin], attributes: paragraphAttributes)
            return NSSize(width: min(maxWidth, ceil(r.width) + 1), height: ceil(r.height))
        }
        let s = (text as NSString).size(withAttributes: attributes)
        return NSSize(width: ceil(s.width) + 1, height: ceil(s.height))
    }

    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        if maxWidth != nil {
            (text as NSString).draw(with: bounds, options: [.usesLineFragmentOrigin], attributes: paragraphAttributes)
            return
        }
        let size = (text as NSString).size(withAttributes: attributes)
        let x: CGFloat = switch alignment {
        case .center: (bounds.width - size.width) / 2
        case .right: bounds.width - size.width
        default: 0
        }
        (text as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
}
