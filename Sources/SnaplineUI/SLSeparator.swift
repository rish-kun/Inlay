import AppKit

/// A 1-pixel hairline.
public final class SLSeparator: NSView {
    public enum Axis: Sendable { case horizontal, vertical }
    public let axis: Axis

    public init(_ axis: Axis = .horizontal) {
        self.axis = axis
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        axis == .horizontal ? NSSize(width: NSView.noIntrinsicMetric, height: 1) : NSSize(width: 1, height: NSView.noIntrinsicMetric)
    }

    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        SLTheme.separator.setFill()
        bounds.fill()
    }
}
