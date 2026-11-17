import AppKit

/// A discrete slider with visible ticks (Shottr's 8-step size control).
public final class SLStepSlider: SLControl {
    public let steps: Int
    /// Setting this programmatically doesn't call `onChange`.
    public var step: Int = 0 { didSet { needsDisplay = true } }
    public var onChange: ((Int) -> Void)?
    /// The slider's width (Shottr's blur strength is a short one).
    public var preferredWidth: CGFloat = 140 {
        didSet { if preferredWidth != oldValue { invalidateIntrinsicContentSize() } }
    }

    private let inset: CGFloat = 8

    public init(steps: Int) {
        self.steps = max(2, steps)
        super.init(frame: NSRect(x: 0, y: 0, width: 140, height: SLTheme.controlHeight))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: preferredWidth, height: SLTheme.controlHeight) }

    // VoiceOver: a slider from 1 to `steps`, stepped by its increment and decrement actions.
    public override var accessibilityKind: NSAccessibility.Role? { .slider }
    public override func accessibilityValue() -> Any? { step + 1 }
    public override func accessibilityMinValue() -> Any? { 1 }
    public override func accessibilityMaxValue() -> Any? { steps }
    public override func accessibilityPerformIncrement() -> Bool { stepForAccessibility(1) }
    public override func accessibilityPerformDecrement() -> Bool { stepForAccessibility(-1) }

    private func stepForAccessibility(_ by: Int) -> Bool {
        guard isEnabled else { return false }
        setStepFromUser(step + by)
        return true
    }

    private var spacing: CGFloat { (bounds.width - 2 * inset) / CGFloat(steps - 1) }

    public func tickX(_ i: Int) -> CGFloat { inset + CGFloat(i) * spacing }

    public func step(at x: CGFloat) -> Int {
        min(max(Int(((x - inset) / spacing).rounded()), 0), steps - 1)
    }

    public func setStepFromUser(_ s: Int) {
        let clamped = min(max(s, 0), steps - 1)
        guard clamped != step else { return }
        step = clamped
        onChange?(clamped)
    }

    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard isEnabled else { return }
        setStepFromUser(step(at: convert(event.locationInWindow, from: nil).x))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        setStepFromUser(step(at: convert(event.locationInWindow, from: nil).x))
    }

    public override func draw(_ dirtyRect: NSRect) {
        let midY = bounds.midY
        let track = NSBezierPath(roundedRect: CGRect(x: inset, y: midY - 1.5, width: bounds.width - 2 * inset, height: 3), xRadius: 1.5, yRadius: 1.5)
        SLTheme.controlPressed.setFill()
        track.fill()
        for i in 0..<steps {
            let x = tickX(i)
            (i <= step ? SLTheme.label : SLTheme.info).withAlphaComponent(0.55).setFill()
            NSBezierPath(ovalIn: CGRect(x: x - 1.5, y: midY - 1.5, width: 3, height: 3)).fill()
        }
        let knobSize = 6 + CGFloat(step) * 1.4      // the knob grows with the size it represents
        let knob = CGRect(x: tickX(step) - knobSize / 2, y: midY - knobSize / 2, width: knobSize, height: knobSize)
        (isEnabled ? SLTheme.label : SLTheme.info).setFill()
        NSBezierPath(ovalIn: knob).fill()
    }
}
