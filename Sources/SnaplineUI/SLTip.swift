import AppKit

/// A small dark pill of text, optionally led by a drawn icon. Used for tooltips on windows that
/// never become key (AppKit shows its own tooltips only while the app is active) and for quiet
/// hints such as "↩ Edit · esc" (the ↩ drawn, as a font fallback for it costs 1 MB).
public final class SLTip: NSView {
    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public let icon: SLIcon?
    public var textColor: NSColor { didSet { needsDisplay = true } }
    public static let height: CGFloat = 18
    private static let iconSide: CGFloat = 11
    private static let iconGap: CGFloat = 3

    public init(_ text: String, icon: SLIcon? = nil, textColor: NSColor = SLTheme.hudText) {
        self.text = text
        self.icon = icon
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

    private var iconWidth: CGFloat { icon == nil ? 0 : Self.iconSide + Self.iconGap }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: ceil((text as NSString).size(withAttributes: attributes).width + iconWidth) + 14, height: Self.height)
    }

    /// Resizes to fit the text.
    public func sizeToFit() { setFrameSize(intrinsicContentSize) }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.72).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let s = (text as NSString).size(withAttributes: attributes)
        let x = (bounds.width - s.width - iconWidth) / 2
        if let icon, let ctx = NSGraphicsContext.current?.cgContext {
            let side = Self.iconSide
            icon.draw(in: CGRect(x: x, y: (bounds.height - side) / 2, width: side, height: side), color: textColor, context: ctx)
        }
        (text as NSString).draw(at: NSPoint(x: x + iconWidth, y: (bounds.height - s.height) / 2), withAttributes: attributes)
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
