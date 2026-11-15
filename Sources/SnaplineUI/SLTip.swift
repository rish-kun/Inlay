import AppKit

/// A small dark pill of text. Used for tooltips on windows that never become key (AppKit shows
/// its own tooltips only while the app is active) and for quiet hints such as "↩ Edit · esc".
public final class SLTip: NSView {
    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public var textColor: NSColor { didSet { needsDisplay = true } }
    public static let height: CGFloat = 18

    public init(_ text: String, textColor: NSColor = SLTheme.hudText) {
        self.text = text
        self.textColor = textColor
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setFrameSize(intrinsicContentSize)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: textColor]
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: ceil((text as NSString).size(withAttributes: attributes).width) + 14, height: Self.height)
    }

    /// Resizes to fit the text.
    public func sizeToFit() { setFrameSize(intrinsicContentSize) }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.72).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let s = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: attributes)
    }

    /// Whether the tip is (or is fading towards) shown.
    public private(set) var isShown = true

    /// Shows or hides the tip, fading when `animated`.
    public func setShown(_ on: Bool, animated: Bool) {
        guard on != isShown else { return }
        isShown = on
        guard animated else {
            alphaValue = on ? 1 : 0
            isHidden = !on
            return
        }
        if on { isHidden = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = on ? 0.12 : 0.25
            animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        })
    }
}
