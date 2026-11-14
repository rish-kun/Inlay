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

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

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
public final class SLPaletteView: NSView {
    public var onPick: ((Int) -> Void)?
    private var swatches: [SLSwatch] = []

    public init(colors: [NSColor], selected: Int?) {
        super.init(frame: .zero)
        swatches = colors.enumerated().map { i, c in
            let s = SLSwatch(color: c, side: 24)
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
}
