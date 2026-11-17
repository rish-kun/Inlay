import AppKit

/// A horizontal row of radio buttons (Shottr's "Thumbnail ◉ Editor" style choices).
public final class SLRadioGroup: SLControl {
    public let options: [String]
    public private(set) var selectedIndex: Int
    public var onChange: ((Int) -> Void)?
    private let spacing: CGFloat = 18
    private var pressedIndex: Int?

    public init(options: [String], selected: Int = 0) {
        self.options = options
        self.selectedIndex = selected
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private var attrs: [NSAttributedString.Key: Any] { SLToggleDrawing.titleAttributes(enabled: isEnabled) }

    private var widths: [CGFloat] { options.map { SLToggleDrawing.size(title: $0, attrs: attrs).width } }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: widths.reduce(0, +) + spacing * CGFloat(max(options.count - 1, 0)), height: 20)
    }

    /// The x range of each option, left to right.
    private func frames() -> [CGRect] {
        var x: CGFloat = 0
        return widths.map { w in
            defer { x += w + spacing }
            return CGRect(x: x, y: 0, width: w, height: bounds.height)
        }
    }

    public func index(at p: CGPoint) -> Int? {
        frames().firstIndex { $0.insetBy(dx: -spacing / 2, dy: 0).contains(CGPoint(x: p.x, y: min(max(p.y, 0), bounds.height - 0.1))) }
    }

    public func select(_ i: Int, fromUser: Bool) {
        guard options.indices.contains(i) else { return }
        let changed = i != selectedIndex
        selectedIndex = i
        needsDisplay = true
        if changed { optionElements.announceChoice(i, in: self) }
        if fromUser && changed { onChange?(i) }
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressedIndex = index(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        defer { pressedIndex = nil; needsDisplay = true }
        if let p = pressedIndex, p == index(at: convert(event.locationInWindow, from: nil)) { select(p, fromUser: true) }
    }

    // MARK: Keyboard

    /// ← ↑ / → ↓ choose the option before or after, stopping at the ends; the focus ring rings
    /// the chosen one's circle.
    public override var acceptsFirstResponder: Bool { takesKeyboardChoice }

    public override func keyDown(with event: NSEvent) {
        guard isEnabled, !options.isEmpty, let step = Self.arrowStep(event) else { return super.keyDown(with: event) }
        select(min(max(selectedIndex + step, 0), options.count - 1), fromUser: true)
        noteFocusRingMaskChanged()
    }

    private func circle(_ i: Int) -> CGRect {
        let b = SLCheckbox.box
        return CGRect(x: frames()[i].minX, y: ((bounds.height - b) / 2).rounded(), width: b, height: b)
    }

    public override var focusRingMaskBounds: NSRect { options.indices.contains(selectedIndex) ? circle(selectedIndex) : .zero }
    public override func drawFocusRingMask() {
        if options.indices.contains(selectedIndex) { NSBezierPath(ovalIn: circle(selectedIndex)).fill() }
    }

    // MARK: Accessibility

    /// VoiceOver: a radio group, one radio button per option; pressing one selects it.
    public override var accessibilityKind: NSAccessibility.Role? { .radioGroup }
    private let optionElements = SLItemElements()

    public override func accessibilityChildren() -> [Any]? {
        let frames = frames()
        return optionElements.children(of: self, count: options.count, press: { [weak self] i in
            guard let self, isEnabled else { return false }
            select(i, fromUser: true)
            return true
        }) { i, e in
            SLItemElements.choice(e, title: options[i], selected: i == selectedIndex, enabled: isEnabled, frame: frames[i])
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        let b = SLCheckbox.box
        for (i, f) in frames().enumerated() {
            let r = CGRect(x: f.minX, y: ((bounds.height - b) / 2).rounded(), width: b, height: b)
            let circle = NSBezierPath(ovalIn: r)
            if i == selectedIndex {
                SLTheme.controlAccent.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
                circle.fill()
                NSColor.white.setFill()
                NSBezierPath(ovalIn: r.insetBy(dx: 5, dy: 5)).fill()
            } else {
                (pressedIndex == i ? SLTheme.controlPressed : SLTheme.toggleOff).setFill()
                circle.fill()
                SLToggleDrawing.strokeOff(circle)
            }
            SLToggleDrawing.drawTitle(options[i], attrs: attrs, x: f.minX + b + 7, in: bounds)
        }
    }
}
