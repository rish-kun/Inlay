import AppKit

/// A view that shows and hides by fading, and ignores the pointer: tooltips and quiet hints.
open class SLFadeView: NSView {
    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    open override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether the view is (or is fading towards) shown.
    public private(set) var isShown = true

    /// Shows or hides the view, fading when `animated`.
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

/// A small dark pill of text: tooltips for windows that never become key (AppKit shows its own
/// tooltips only while the app is active).
public final class SLTip: SLFadeView {
    public var text: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    public static let height: CGFloat = 18
    private static let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                    .foregroundColor: SLTheme.hudText]

    public init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        setFrameSize(intrinsicContentSize)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: ceil((text as NSString).size(withAttributes: Self.attributes).width) + 14, height: Self.height)
    }

    /// Resizes to fit the text.
    public func sizeToFit() { setFrameSize(intrinsicContentSize) }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.72).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let s = (text as NSString).size(withAttributes: Self.attributes)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: Self.attributes)
    }
}

/// A key legend drawn as a small keycap: a drawn icon (↩) or a short word (esc).
public final class SLKeycap: SLFadeView {
    public enum Label { case icon(SLIcon), text(String) }
    public let label: Label
    public static let height: CGFloat = 14
    private static let textAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5, weight: .semibold),
                                                                        .foregroundColor: NSColor(white: 1, alpha: 0.62)]
    private static let iconSide: CGFloat = 9

    public init(_ label: Label) {
        self.label = label
        super.init(frame: .zero)
        let width: CGFloat = switch label {
        case .icon: Self.height
        case .text(let t): ceil((t as NSString).size(withAttributes: Self.textAttributes).width) + 8
        }
        setFrameSize(NSSize(width: width, height: Self.height))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override func draw(_ dirtyRect: NSRect) {
        let cap = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
        NSColor(white: 1, alpha: 0.07).setFill()
        cap.fill()
        NSColor(white: 1, alpha: 0.26).setStroke()
        cap.lineWidth = 1
        cap.stroke()
        switch label {
        case .icon(let icon):
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let side = Self.iconSide
            icon.draw(in: CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side),
                      color: NSColor(white: 1, alpha: 0.62), context: ctx)
        case .text(let t):
            let s = (t as NSString).size(withAttributes: Self.textAttributes)
            (t as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2 + 0.5),
                                 withAttributes: Self.textAttributes)
        }
    }
}
