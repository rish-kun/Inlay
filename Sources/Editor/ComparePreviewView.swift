import AppKit
import Imaging
import Layouts
import SnaplineUI

/// The Compare window's picture. Side by side, stacked and the difference are drawn pictures;
/// Slider and Onion Skin are live layers, so the divider follows the pointer with nothing redrawn.
/// Clicking or dragging anywhere on a slider picture puts the divider there.
@MainActor
final class ComparePreviewView: NSView {
    var onPosition: ((Double, _ final: Bool) -> Void)?
    /// Shown while the first diff is being taken (Difference mode has nothing to draw until then).
    var isBusy = false { didSet { if isBusy != oldValue { spinnerLabel.isHidden = !isBusy } } }

    static let margin: CGFloat = 32
    private let picture = CALayer()
    private let beforeLayer = CALayer()
    /// Clips the after image to the right of the divider.
    private let afterClip = CALayer()
    private let afterLayer = CALayer()
    private let divider = CALayer()
    private let knob = CALayer()
    private let chevrons = CAShapeLayer()
    private let beforePill = ComparePill()
    private let afterPill = ComparePill()
    private let spinnerLabel = SLLabel("Comparing…", style: .small)

    private enum Shown { case none, rendered, overlay }
    private var shown = Shown.none
    /// The picture's size in points (full size): it's fitted inside the margin, never enlarged past it.
    private var points = CGSize.zero
    private var geometry: DiffGeometry?
    private var mode = CompareMode.slider
    private var position = 0.5
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [picture, beforeLayer, afterLayer] {
            l.contentsGravity = .resize
            l.minificationFilter = .trilinear
            l.magnificationFilter = .linear
        }
        afterClip.masksToBounds = true
        afterClip.addSublayer(afterLayer)
        divider.backgroundColor = .white
        divider.shadowColor = .black
        divider.shadowOpacity = 0.35
        divider.shadowRadius = 3
        divider.shadowOffset = .zero
        knob.backgroundColor = .white
        knob.shadowColor = .black
        knob.shadowOpacity = 0.3
        knob.shadowRadius = 4
        knob.shadowOffset = CGSize(width: 0, height: 1)
        chevrons.fillColor = nil
        chevrons.strokeColor = CGColor(gray: 0.38, alpha: 1)
        chevrons.lineWidth = 1.5
        chevrons.lineCap = .round
        chevrons.lineJoin = .round
        knob.addSublayer(chevrons)
        for l in [picture, beforeLayer, afterClip, divider, knob, beforePill, afterPill] { layer?.addSublayer(l) }
        spinnerLabel.isHidden = true
        addSubview(spinnerLabel)
        hideAll()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Comparison preview")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func hideAll() {
        for l in [picture, beforeLayer, afterClip, divider, knob, beforePill, afterPill] { l.isHidden = true }
    }

    // MARK: Showing

    /// A drawn picture (side by side, stacked, difference): `points` is its full size in points.
    func showRendered(_ image: CGImage?, points: CGSize, transparent: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hideAll()
        shown = .rendered
        self.points = points
        picture.contents = image
        picture.isHidden = image == nil
        picture.frame = fitted()
        CATransaction.commit()
        updateAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    /// Slider or Onion Skin, as live layers over the aligned canvas.
    func showOverlay(before: CGImage, after: CGImage, geometry g: DiffGeometry, scale: CGFloat, options o: CompareOptions) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hideAll()
        shown = .overlay
        geometry = g
        mode = o.mode
        position = o.position
        points = CGSize(width: g.canvas.width / max(scale, 0.25), height: g.canvas.height / max(scale, 0.25))
        beforeLayer.contents = before
        afterLayer.contents = after
        beforeLayer.isHidden = false
        afterClip.isHidden = false
        afterLayer.opacity = o.mode == .onion ? Float(o.opacity) : 1
        divider.isHidden = o.mode != .slider
        knob.isHidden = o.mode != .slider
        beforePill.isHidden = !o.labels
        afterPill.isHidden = !o.labels
        beforePill.set(text: o.beforeLabel, in: self)
        afterPill.set(text: o.mode == .onion ? "\(o.afterLabel) \(Int((o.opacity * 100).rounded()))%" : o.afterLabel, in: self)
        placeOverlay()
        CATransaction.commit()
        updateAccessibility()
        window?.invalidateCursorRects(for: self)
    }

    /// Moves the divider (Slider) without redrawing anything.
    func setPosition(_ p: Double) {
        position = p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeOverlay()
        CATransaction.commit()
        updateAccessibility()
    }

    /// The picture's rect: fitted inside the margin, never enlarged past its own size.
    private func fitted() -> CGRect {
        let area = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        guard points.width > 0, points.height > 0, area.width > 0, area.height > 0 else { return .zero }
        let k = min(1, area.width / points.width, area.height / points.height)
        let w = (points.width * k).rounded(), h = (points.height * k).rounded()
        return CGRect(x: (bounds.midX - w / 2).rounded(), y: (bounds.midY - h / 2).rounded(), width: w, height: h)
    }

    private func placeOverlay() {
        guard shown == .overlay, let g = geometry else { return }
        let r = fitted()
        let k = r.width / max(g.canvas.width, 1)
        func inView(_ rect: CGRect) -> CGRect {
            CGRect(x: r.minX + rect.minX * k, y: r.minY + rect.minY * k, width: rect.width * k, height: rect.height * k)
        }
        beforeLayer.frame = inView(g.before)
        let afterRect = inView(g.after)
        if mode == .slider {
            let x = (r.minX + r.width * CGFloat(position)).rounded()
            afterClip.frame = CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)
            divider.frame = CGRect(x: x - 1, y: r.minY, width: 2, height: r.height)
            let d: CGFloat = min(28, r.height * 0.6)
            knob.frame = CGRect(x: x - d / 2, y: r.midY - d / 2, width: d, height: d)
            knob.cornerRadius = d / 2
            let path = CGMutablePath(), c = CGPoint(x: d / 2, y: d / 2), a = d * 0.13, off = d * 0.15
            for dir in [-1.0, 1.0] as [CGFloat] {
                path.move(to: CGPoint(x: c.x + dir * off, y: c.y - a))
                path.addLine(to: CGPoint(x: c.x + dir * (off + a), y: c.y))
                path.addLine(to: CGPoint(x: c.x + dir * off, y: c.y + a))
            }
            chevrons.frame = knob.bounds
            chevrons.path = path
        } else {
            afterClip.frame = r
        }
        afterLayer.frame = afterRect.offsetBy(dx: -afterClip.frame.minX, dy: -afterClip.frame.minY)
        let inset: CGFloat = 10
        beforePill.frame.origin = CGPoint(x: r.minX + inset, y: r.minY + inset)
        afterPill.frame.origin = CGPoint(x: r.maxX - inset - afterPill.frame.width, y: r.minY + inset)
        // Two pills that would overlap on a narrow picture: the after one gives way.
        afterPill.isHidden = beforePill.isHidden || afterPill.frame.minX < beforePill.frame.maxX + 8
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shown == .rendered { picture.frame = fitted() } else { placeOverlay() }
        CATransaction.commit()
        let s = spinnerLabel.intrinsicContentSize
        spinnerLabel.frame = CGRect(x: (bounds.midX - s.width / 2).rounded(), y: (bounds.midY - s.height / 2).rounded(), width: s.width, height: s.height)
        window?.invalidateCursorRects(for: self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        beforePill.set(text: beforePill.text, in: self)
        afterPill.set(text: afterPill.text, in: self)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        SLTheme.canvasBackground.setFill()
        bounds.fill()
    }

    // MARK: Dragging the divider

    private var isSlider: Bool { shown == .overlay && mode == .slider }

    override func resetCursorRects() {
        if isSlider { addCursorRect(fitted(), cursor: .resizeLeftRight) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func position(at event: NSEvent) -> Double {
        let r = fitted(), x = convert(event.locationInWindow, from: nil).x
        return Double(min(max((x - r.minX) / max(r.width, 1), 0), 1))
    }

    override func mouseDown(with event: NSEvent) {
        guard isSlider, fitted().insetBy(dx: -12, dy: 0).contains(convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        dragging = true
        onPosition?(position(at: event), false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return super.mouseDragged(with: event) }
        onPosition?(position(at: event), false)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return super.mouseUp(with: event) }
        dragging = false
        onPosition?(position(at: event), true)
    }

    // MARK: Accessibility

    private func updateAccessibility() {
        if isSlider {
            setAccessibilityRole(.slider)
            setAccessibilityLabel("Divider between before and after")
            setAccessibilityValue("\(Int((position * 100).rounded()))% before")
        } else {
            setAccessibilityRole(.image)
            setAccessibilityLabel("Comparison preview")
            setAccessibilityValue(nil)
        }
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard isSlider else { return false }
        onPosition?(min(position + 0.05, 1), true)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard isSlider else { return false }
        onPosition?(max(position - 0.05, 0), true)
        return true
    }
}

/// "Before" or "After" on the picture: a small dark pill, the same in both appearances, since
/// it sits on the screenshot, not on the window.
final class ComparePill: CALayer {
    private let label = CATextLayer()
    private(set) var text = ""
    static var font: NSFont { .systemFont(ofSize: 11, weight: .medium) }

    override init() {
        super.init()
        backgroundColor = CGColor(gray: 0, alpha: 0.55)
        label.font = Self.font
        label.fontSize = Self.font.pointSize
        label.foregroundColor = CGColor(gray: 1, alpha: 1)
        label.alignmentMode = .center
        addSublayer(label)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    @MainActor func set(text: String, in view: NSView) {
        self.text = text
        let scale = view.window?.backingScaleFactor ?? 2
        contentsScale = scale
        label.contentsScale = scale
        label.string = text
        let w = ceil((text as NSString).size(withAttributes: [.font: Self.font]).width) + 16, h: CGFloat = 20
        bounds = CGRect(x: 0, y: 0, width: w, height: h)
        anchorPoint = .zero
        cornerRadius = h / 2
        let textH = ceil(Self.font.ascender - Self.font.descender)
        label.frame = CGRect(x: 0, y: ((h - textH) / 2).rounded(), width: w, height: textH)
    }
}
