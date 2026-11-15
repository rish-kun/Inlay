import AppKit

/// A single-line text input in Snapline's chrome. Editing uses AppKit's text system
/// (a borderless inner field); everything visible around it is drawn by the kit.
public final class SLTextField: NSView, NSTextFieldDelegate {
    public var onChange: ((String) -> Void)?
    /// Editing ended (Return, Tab or focus moved away).
    public var onCommit: ((String) -> Void)?
    private let field = NSTextField()

    public var alignment: NSTextAlignment {
        get { field.alignment }
        set { field.alignment = newValue }
    }
    private var isEditing = false { didSet { needsDisplay = true } }

    public var stringValue: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }

    public init(_ value: String = "", placeholder: String? = nil) {
        super.init(frame: .zero)
        field.stringValue = value
        field.placeholderString = placeholder
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = SLTheme.bodyFont
        field.textColor = SLTheme.label
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 200, height: 26) }

    public func controlTextDidBeginEditing(_ obj: Notification) { isEditing = true }
    public func controlTextDidEndEditing(_ obj: Notification) {
        isEditing = false
        onCommit?(field.stringValue)
    }

    /// Commits as if editing ended (tests).
    public func commitForTesting(_ text: String) {
        field.stringValue = text
        onCommit?(text)
    }
    public func controlTextDidChange(_ obj: Notification) { onChange?(field.stringValue) }

    public override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(field) }
    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius)
        SLTheme.fieldBackground.setFill()
        path.fill()
        if isEditing {
            SLTheme.controlAccent.withAlphaComponent(0.8).setStroke()
            path.lineWidth = 2
            path.stroke()
        } else {
            SLFieldDrawing.strokeLight(path)
        }
    }
}
