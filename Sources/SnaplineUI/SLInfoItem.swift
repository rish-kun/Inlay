import AppKit

/// A two-line readout in the editor toolbar: a value over a grey caption
/// ("#1E1E1E" / "Tab to copy", "3164×1888px" / "Image size", "80%" / "Zoom").
public final class SLInfoItem: NSView {
    public var value: String { didSet { if value != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    public var caption: String { didSet { if caption != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }

    public init(value: String = "", caption: String) {
        self.value = value
        self.caption = caption
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private var valueAttrs: [NSAttributedString.Key: Any] { [.font: SLTheme.valueFont, .foregroundColor: SLTheme.label] }
    private var captionAttrs: [NSAttributedString.Key: Any] { [.font: SLTheme.smallFont, .foregroundColor: SLTheme.info] }

    public override var intrinsicContentSize: NSSize {
        let v = (value as NSString).size(withAttributes: valueAttrs)
        let c = (caption as NSString).size(withAttributes: captionAttrs)
        return NSSize(width: ceil(max(v.width, c.width)) + 1, height: 30)
    }

    public override var mouseDownCanMoveWindow: Bool { true }
    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        (value as NSString).draw(at: NSPoint(x: 0, y: bounds.midY), withAttributes: valueAttrs)
        let c = (caption as NSString).size(withAttributes: captionAttrs)
        (caption as NSString).draw(at: NSPoint(x: 0, y: bounds.midY - c.height - 0.5), withAttributes: captionAttrs)
    }
}
