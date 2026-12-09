import AppKit
import SnaplineUI

/// What shows over the card's image while the pointer is on the card (CleanShot's quick-access
/// style): the image dims a little, Copy and Save sit in its middle as two large buttons, and the
/// capture's size in pixels sits in the top-right corner. The close badge (top left) and the row
/// under the image (Edit, Copy, Save, Recognize Text, Pin) are the card's own, so nothing is offered
/// twice in one corner. Built the first time the pointer arrives, never on the capture path.
///
/// Clicks anywhere but the two buttons go through to the image (click to edit, drag the file out),
/// and while hidden it takes none at all. The big buttons repeat the row's Copy and Save, so
/// VoiceOver hears those once, from the row; the size is in the card's own description.
@MainActor
final class ThumbnailHoverOverlay: NSView {
    let copyButton = ThumbnailPillButton(title: "Copy")
    let saveButton = ThumbnailPillButton(title: "Save")
    private let dim = CALayer()
    private let sizeChip = CATextLayer()
    private let sizeBack = CALayer()
    private(set) var isShown = false

    static let pillGap: CGFloat = 8
    static let chipInset: CGFloat = 6
    static let chipHeight: CGFloat = 16

    /// `pixelSize`: the capture's own size, shown in the corner.
    init(frame: NSRect, pixelSize: CGSize, cornerRadius: CGFloat, contrast: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        dim.frame = bounds
        // Over the image, so neutral black: a warm tint would shift the capture's colours.
        dim.backgroundColor = NSColor.black.withAlphaComponent(contrast ? 0.5 : 0.3).cgColor
        layer?.addSublayer(dim)

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let text = Self.sizeText(pixelSize)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 12
        sizeBack.frame = CGRect(x: bounds.maxX - Self.chipInset - width, y: bounds.maxY - Self.chipInset - Self.chipHeight,
                                width: width, height: Self.chipHeight)
        sizeBack.backgroundColor = NSColor.black.withAlphaComponent(contrast ? 0.85 : 0.55).cgColor
        sizeBack.cornerRadius = Self.chipHeight / 2
        sizeBack.cornerCurve = .continuous
        layer?.addSublayer(sizeBack)
        sizeChip.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: SLTheme.hudText.withAlphaComponent(0.92)])
        sizeChip.alignmentMode = .center
        sizeChip.contentsScale = scale
        sizeChip.frame = sizeBack.frame.insetBy(dx: 0, dy: 2).offsetBy(dx: 0, dy: -0.5)
        layer?.addSublayer(sizeChip)

        let pills = [copyButton, saveButton]
        let total = pills.reduce(-Self.pillGap) { $0 + $1.frame.width + Self.pillGap }
        var x = ((bounds.width - total) / 2).rounded()
        for p in pills {
            p.contrast = contrast
            p.setFrameOrigin(NSPoint(x: x, y: ((bounds.height - p.frame.height) / 2).rounded()))
            addSubview(p)
            x += p.frame.width + Self.pillGap
        }
        alphaValue = 0
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// "1686 × 970".
    static func sizeText(_ s: CGSize) -> String { "\(Int(s.width)) × \(Int(s.height))" }

    /// The corner chip's text (for tests).
    var sizeLabel: String { (sizeChip.string as? NSAttributedString)?.string ?? "" }

    /// Fades in or out (quicker in than out, as the card's hint does).
    func setShown(_ on: Bool, animated: Bool) {
        guard on != isShown else { return }
        isShown = on
        if on { isHidden = false }
        guard animated else {
            alphaValue = on ? 1 : 0
            isHidden = !on
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = on ? 0.12 : 0.2
            ctx.timingFunction = SLFloatingSurface.easeOut
            animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        })
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isShown else { return nil }
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}

/// One of the overlay's two large buttons: a white capsule with its word in near-black, readable
/// over any image.
@MainActor
final class ThumbnailPillButton: SLControl {
    let title: String
    var contrast = false { didSet { needsDisplay = true } }
    static let height: CGFloat = 24
    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    /// Near-black: the pill is white in both appearances.
    private static let ink = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)

    init(title: String) {
        self.title = title
        let w = ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 28
        super.init(frame: NSRect(x: 0, y: 0, width: max(w, 60), height: Self.height))
        shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.3)
            s.shadowBlurRadius = 3
            s.shadowOffset = NSSize(width: 0, height: -1)
            return s
        }()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let capsule = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        let alpha: CGFloat = isPressed ? 0.74 : isHovered ? 1 : 0.9
        NSColor.white.withAlphaComponent(contrast ? 1 : alpha).setFill()
        capsule.fill()
        if contrast {
            Self.ink.setStroke()
            capsule.lineWidth = 1
            capsule.stroke()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: Self.ink]
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: ((bounds.width - s.width) / 2).rounded(), y: ((bounds.height - s.height) / 2).rounded() + 0.5),
                                 withAttributes: attrs)
    }

    // The row under the image carries Copy and Save for VoiceOver.
    override var accessibilityKind: NSAccessibility.Role? { nil }
}
