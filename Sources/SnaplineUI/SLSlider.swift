import AppKit

/// A continuous slider in Shottr's style: an accent-filled track up to a white knob.
/// `onChange` fires while dragging with `final` false, and once more on release with true.
public final class SLSlider: SLControl {
    public var range: ClosedRange<Double> { didSet { value = clamp(value); needsDisplay = true } }
    public var value: Double { didSet { needsDisplay = true } }
    public var onChange: ((Double, _ final: Bool) -> Void)?
    private let knob: CGFloat = 16

    public init(value: Double = 0, range: ClosedRange<Double> = 0...1) {
        self.range = range
        self.value = min(max(value, range.lowerBound), range.upperBound)
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: SLTheme.controlHeight))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 120, height: SLTheme.controlHeight) }

    // VoiceOver: a slider over `range`, stepped a tenth of it at a time.
    public override var accessibilityKind: NSAccessibility.Role? { .slider }
    public override func accessibilityValue() -> Any? { value }
    public override func accessibilityMinValue() -> Any? { range.lowerBound }
    public override func accessibilityMaxValue() -> Any? { range.upperBound }
    public override func accessibilityPerformIncrement() -> Bool { stepForAccessibility(1) }
    public override func accessibilityPerformDecrement() -> Bool { stepForAccessibility(-1) }

    private func stepForAccessibility(_ sign: Double) -> Bool {
        guard isEnabled else { return false }
        setValueFromUser(value + sign * (range.upperBound - range.lowerBound) / 10, final: true)
        return true
    }

    private func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }
    private var fraction: CGFloat {
        range.upperBound > range.lowerBound ? CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) : 0
    }
    private var travel: CGFloat { bounds.width - knob }

    /// The value at view x.
    public func value(at x: CGFloat) -> Double {
        let f = Double(min(max((x - knob / 2) / max(travel, 1), 0), 1))
        return range.lowerBound + f * (range.upperBound - range.lowerBound)
    }

    public func setValueFromUser(_ v: Double, final: Bool) {
        let c = clamp(v)
        let changed = c != value
        value = c
        if changed || final { onChange?(c, final) }
    }

    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard isEnabled else { return }
        setValueFromUser(value(at: convert(event.locationInWindow, from: nil).x), final: false)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        setValueFromUser(value(at: convert(event.locationInWindow, from: nil).x), final: false)
    }

    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard isEnabled else { return }
        setValueFromUser(value(at: convert(event.locationInWindow, from: nil).x), final: true)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let midY = bounds.midY
        let track = CGRect(x: knob / 2, y: midY - 2, width: travel, height: 4)
        SLTheme.sliderTrack.setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        let knobX = knob / 2 + fraction * travel
        (isEnabled ? SLTheme.accent : SLTheme.info).setFill()
        NSBezierPath(roundedRect: CGRect(x: track.minX, y: track.minY, width: knobX - track.minX, height: 4), xRadius: 2, yRadius: 2).fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 2, color: SLTheme.selectionShadow.cgColor)
        SLTheme.sliderKnob.setFill()
        let knobRect = CGRect(x: knobX - knob / 2, y: midY - knob / 2, width: knob, height: knob)
        NSBezierPath(ovalIn: knobRect).fill()
        ctx.restoreGState()
        SLSlider.strokeKnobEdge(knobRect)
        // In a view that moves the keyboard's focus by hand (a popover), the ring goes round the knob.
        drawKeyFocusRing(NSBezierPath(ovalIn: knobRect.insetBy(dx: -2, dy: -2)))
    }

    /// The knob's hairline edge (light mode's; see `SLTheme.sliderKnobEdge`).
    static func strokeKnobEdge(_ knob: CGRect) {
        let edge = NSBezierPath(ovalIn: knob.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        SLTheme.sliderKnobEdge.setStroke()
        edge.stroke()
    }
}
