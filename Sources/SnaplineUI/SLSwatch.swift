import AppKit

/// A round colour swatch button; shows a ring when selected.
public final class SLSwatch: SLControl {
    public var color: NSColor { didSet { needsDisplay = true } }
    public var isSelected = false { didSet { needsDisplay = true } }
    public var side: CGFloat

    public init(color: NSColor, side: CGFloat = 20) {
        self.color = color
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    /// One of a palette's choices: a radio button for VoiceOver, on while selected; otherwise a button.
    public var isChoice = false

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }
    public override var accessibilityKind: NSAccessibility.Role? { isChoice ? .radioButton : .button }
    public override func accessibilityValue() -> Any? { isChoice ? NSNumber(value: isSelected) : nil }

    public override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = isSelected || isHovered ? 4 : 3
        if isSelected || isHovered {
            (isSelected ? SLTheme.label : SLTheme.controlPressed).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 1.5
            ring.stroke()
        }
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        color.setFill()
        dot.fill()
        SLTheme.separator.setStroke()
        dot.lineWidth = 0.5
        dot.stroke()
    }
}

/// A row of swatches for picking one colour from a palette.
/// Shown in an `SLPopover`, it takes the keyboard as a menu does: ← and → move the ring, Return
/// or Space picks the ringed colour, 1–9 pick a colour by its place; Esc (the popover's) closes.
/// VoiceOver reads it as a radio group of the colours, by `names` (else "Colour 1", "Colour 2", …).
public final class SLPaletteView: NSView, SLPopoverKeyHandling {
    public var onPick: ((Int) -> Void)?
    private var swatches: [SLSwatch] = []
    /// The ringed swatch: the current colour, moved by the arrow keys.
    public private(set) var highlighted: Int?

    public init(colors: [NSColor], selected: Int?, names: [String]? = nil) {
        highlighted = selected.flatMap { colors.indices.contains($0) ? $0 : nil }
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Colours")
        swatches = colors.enumerated().map { i, c in
            let s = SLSwatch(color: c, side: 24)
            s.isChoice = true
            s.setAccessibilityLabel(names.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? "Colour \(i + 1)")
            s.isSelected = i == selected
            s.onPress = { [weak self] in self?.onPick?(i) }
            return s
        }
        let stack = NSStackView(views: swatches)
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public func popoverKeyDown(_ event: NSEvent) -> Bool {
        guard !swatches.isEmpty else { return false }
        switch event.keyCode {
        case 123, 126: moveHighlight(-1)                 // ← ↑
        case 124, 125: moveHighlight(1)                  // → ↓
        case 36, 76, 49: onPick?(highlighted ?? 0)       // Return, Enter, Space
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  let n = event.charactersIgnoringModifiers?.first?.wholeNumberValue, swatches.indices.contains(n - 1) else { return false }
            onPick?(n - 1)
        }
        return true
    }

    /// Moves the ring `step` swatches along, stopping at the ends; from none, it starts at an end.
    private func moveHighlight(_ step: Int) {
        let i = highlighted.map { min(max($0 + step, 0), swatches.count - 1) } ?? (step > 0 ? 0 : swatches.count - 1)
        guard i != highlighted else { return }
        highlighted = i
        for (k, s) in swatches.enumerated() { s.isSelected = k == i }
        // VoiceOver follows the ring: the swatch it's on reads as the one chosen.
        SLItemElements.post(swatches[i], .valueChanged)
        SLItemElements.post(swatches[i], .focusedUIElementChanged)
        SLItemElements.post(self, .selectedChildrenChanged)
    }

    public override func accessibilitySelectedChildren() -> [Any]? { highlighted.map { [swatches[$0]] } ?? [] }
}
