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

    public override func draw(_ dirtyRect: NSRect) {
        SLTheme.hudBackground.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let s = (text as NSString).size(withAttributes: Self.attributes)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: Self.attributes)
    }
}

/// A key legend: a small keycap holding a drawn icon (↩) or a short word (esc), and optionally a
/// caption beside it, in quieter text, saying what the key does.
public final class SLKeycap: SLFadeView {
    public enum Label { case icon(SLIcon), text(String) }
    public let label: Label
    public let caption: String?
    /// The caption comes before the cap (a legend at a right-hand edge, cap outermost).
    public let captionLeads: Bool
    public static let height: CGFloat = 12
    private static let ink = SLTheme.hudText.withAlphaComponent(0.62)
    private static let textAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 7.5, weight: .semibold),
                                                                        .foregroundColor: ink]
    private static let captionAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .medium),
                                                                           .foregroundColor: SLTheme.hudText.withAlphaComponent(0.5)]
    private static let iconSide: CGFloat = 8
    private static let captionGap: CGFloat = 4
    /// The cap's own width, without the caption.
    private let capWidth: CGFloat

    public init(_ label: Label, caption: String? = nil, captionLeads: Bool = false) {
        self.label = label
        self.caption = caption
        self.captionLeads = captionLeads
        capWidth = switch label {
        case .icon: Self.height
        case .text(let t): ceil((t as NSString).size(withAttributes: Self.textAttributes).width) + 6
        }
        let captionWidth = caption.map { ceil(($0 as NSString).size(withAttributes: Self.captionAttributes).width) + Self.captionGap } ?? 0
        super.init(frame: NSRect(x: 0, y: 0, width: capWidth + captionWidth, height: Self.height))
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    /// Where the cap sits in the view.
    public var capFrame: CGRect {
        CGRect(x: captionLeads ? bounds.width - capWidth : 0, y: 0, width: capWidth, height: bounds.height)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let capRect = capFrame
        let cap = NSBezierPath(roundedRect: capRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        SLTheme.hudText.withAlphaComponent(0.07).setFill()
        cap.fill()
        SLTheme.hudText.withAlphaComponent(0.26).setStroke()
        cap.lineWidth = 1
        cap.stroke()
        switch label {
        case .icon(let icon):
            if let ctx = NSGraphicsContext.current?.cgContext {
                let side = Self.iconSide
                icon.draw(in: CGRect(x: capRect.midX - side / 2, y: capRect.midY - side / 2, width: side, height: side),
                          color: Self.ink, context: ctx)
            }
        case .text(let t):
            let s = (t as NSString).size(withAttributes: Self.textAttributes)
            (t as NSString).draw(at: NSPoint(x: capRect.midX - s.width / 2, y: (bounds.height - s.height) / 2 + 0.5),
                                 withAttributes: Self.textAttributes)
        }
        if let caption {
            let s = (caption as NSString).size(withAttributes: Self.captionAttributes)
            let x = captionLeads ? capRect.minX - Self.captionGap - s.width : capRect.maxX + Self.captionGap
            (caption as NSString).draw(at: NSPoint(x: x, y: (bounds.height - s.height) / 2), withAttributes: Self.captionAttributes)
        }
    }
}
