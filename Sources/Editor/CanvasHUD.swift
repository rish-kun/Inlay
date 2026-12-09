import AppKit
import SnaplineUI

/// A brief pill low over the canvas, in the toast's look (`SLFloatingSurface`): the new zoom after
/// ⌘+ / ⌘− / a pinch, the canvas's size while a drag extends it. It changes its text in place
/// (the pill morphing to the new width) and goes a moment after the last change. Clicks pass
/// through it. Nothing runs while it's away.
@MainActor
final class CanvasHUD: NSView {
    static let height: CGFloat = 26
    static let horizontalPadding: CGFloat = 12
    /// How long the pill stays after its last change.
    nonisolated(unsafe) static var linger: TimeInterval = 0.9
    /// From the canvas's bottom edge.
    static let bottomInset: CGFloat = 18

    private let surface = SLFloatingSurface(cornerRadius: CanvasHUD.height / 2)
    private let text = CATextLayer()
    private var hideWork: DispatchWorkItem?
    private(set) var shownText: String?
    /// The pill showing, in the superview.
    private var pill = CGRect.null
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(surface.stage)
        text.font = Self.font
        text.fontSize = Self.font.pointSize
        text.alignmentMode = .center
        text.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "foregroundColor": NSNull()]
        surface.content.addSublayer(text)
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `message` over `canvas` (its frame in this view's superview), or updates the pill showing.
    func show(_ message: String, over canvas: CGRect) {
        let width = ceil((message as NSString).size(withAttributes: [.font: Self.font]).width) + 2 * Self.horizontalPadding
        let margin = SLFloatingSurface.shadowMargin
        let rect = CGRect(x: (canvas.midX - width / 2).rounded(), y: canvas.minY + Self.bottomInset, width: width, height: Self.height)
        let wasShown = !isHidden && shownText != nil
        frame = rect.insetBy(dx: -margin - 40, dy: -margin)   // room for the shadows, and for a wider text
        let local = CGRect(x: margin + 40, y: margin, width: width, height: Self.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.applyColors(for: self)
        let motion = !SLFloatingSurface.reduceMotion()
        // The pill showing, in the new frame's coordinates: it morphs from there.
        let old = pill.offsetBy(dx: -frame.minX, dy: -frame.minY)
        surface.setFrame(local, in: bounds, morphingFrom: wasShown && motion && old != local ? old : nil)
        text.string = message
        text.foregroundColor = SLTheme.cgColor(SLTheme.label, in: self)
        text.contentsScale = window?.backingScaleFactor ?? 2
        let lineHeight = ceil(Self.font.ascender - Self.font.descender)
        text.frame = CGRect(x: 0, y: ((Self.height - lineHeight) / 2).rounded(), width: width, height: lineHeight)
        CATransaction.commit()
        pill = rect
        shownText = message
        if !wasShown {
            isHidden = false
            surface.appear(motion: motion)
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger, execute: work)
    }

    /// Goes now.
    func dismiss() {
        hideWork?.cancel()
        hideWork = nil
        guard !isHidden, shownText != nil else { return }
        shownText = nil
        surface.disappear(motion: !SLFloatingSurface.reduceMotion()) { [weak self] in
            guard let self, self.shownText == nil else { return }
            self.isHidden = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        surface.applyColors(for: self)
        text.foregroundColor = SLTheme.cgColor(SLTheme.label, in: self)
    }
}
