import AppKit

/// Static text drawn directly (no NSTextField).
public final class SLLabel: NSView {
    public enum Style: Sendable { case body, info, title, small, hud }

    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var style: Style { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var color: NSColor? { didSet { needsDisplay = true } }
    public var alignment: NSTextAlignment = .left { didSet { needsDisplay = true } }

    public init(_ text: String, style: Style = .body) {
        self.text = text
        self.style = style
        super.init(frame: .zero)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private var attributes: [NSAttributedString.Key: Any] {
        let font: NSFont, defaultColor: NSColor
        switch style {
        case .body: font = SLTheme.bodyFont; defaultColor = SLTheme.label
        case .info: font = SLTheme.infoFont; defaultColor = SLTheme.info
        case .title: font = SLTheme.titleFont; defaultColor = SLTheme.label
        case .small: font = SLTheme.smallFont; defaultColor = SLTheme.info
        case .hud: font = SLTheme.bodyFont; defaultColor = SLTheme.hudText
        }
        return [.font: font, .foregroundColor: color ?? defaultColor]
    }

    public override var intrinsicContentSize: NSSize {
        let s = (text as NSString).size(withAttributes: attributes)
        return NSSize(width: ceil(s.width) + 1, height: ceil(s.height))
    }

    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        let size = (text as NSString).size(withAttributes: attributes)
        let x: CGFloat = switch alignment {
        case .center: (bounds.width - size.width) / 2
        case .right: bounds.width - size.width
        default: 0
        }
        (text as NSString).draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
}
