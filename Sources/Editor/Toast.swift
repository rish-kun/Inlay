import AppKit
import SnaplineUI

/// A window whose messages belong over part of it: the editor, over its canvas.
@MainActor
protocol ToastAnchoring {
    var toastAnchorView: NSView? { get }
}

/// A brief message in a small pill: a mark for its kind, then the text. It sits low on the
/// centre of the editor's canvas while an editor is the key window (that is where the user is
/// looking, and on a large display the screen's edge can be far from it), and otherwise low on
/// the centre of the screen with the pointer. A new message replaces the one showing, in place.
/// It never takes focus. Over an editor's canvas the pointer passes through it, so a stroke can
/// start under it; elsewhere hovering holds it and a click dismisses it. Nothing runs once it has gone.
@MainActor
public enum Toast {
    public typealias Kind = ToastKind

    private static var panel: NSPanel?
    private static var view: ToastView? { panel?.contentView as? ToastView }
    private static var hideWork: DispatchWorkItem?
    /// When the message showing is due to leave; hovering puts that off.
    private static var deadline = Date.distantPast
    /// Counts shows and hides, so a fade that has finished can tell whether it was overtaken.
    private static var epoch = 0
    private static var leaving = false

    /// Replaceable in tests.
    static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Speaks the message through VoiceOver; a failure interrupts what is being read.
    static var announce: (String, Kind) -> Void = { text, kind in
        guard let app = NSApp else { return }
        let priority: NSAccessibilityPriorityLevel = kind == .error ? .high : .medium
        NSAccessibility.post(element: app.mainWindow ?? app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }

    /// The window messages may belong over: the key one, while Snapline is the active app.
    static var anchorWindow = keyWindowWhileActive
    private static let keyWindowWhileActive: () -> NSWindow? = { NSApp.flatMap { $0.isActive ? $0.keyWindow : nil } }

    public static var isVisible: Bool { panel?.isVisible ?? false }
    /// What is showing, and where its pill is on screen (for tests).
    static var window: NSWindow? { panel }
    static var content: ToastView.Content? { isVisible ? view?.content : nil }
    static var pillFrame: CGRect? { panel.flatMap { p in view.map { $0.pillFrame.offsetBy(dx: p.frame.minX, dy: p.frame.minY) } } }
    /// The pointer passes through the toast (it is over an editor's canvas).
    static var passesPointer: Bool { panel?.ignoresMouseEvents ?? false }

    #if SNAPLINE_SELFTEST
    /// Self-test: the toast's window, its pill's frame on screen, an appearance to show it in, and
    /// a window to take for the key one (the self-test app is never the active app).
    public static var windowForSelfTest: NSWindow? { window }
    public static var pillFrameForSelfTest: CGRect? { pillFrame }
    public static var appearanceForSelfTest: NSAppearance?
    public static func anchorForSelfTest(_ window: NSWindow?) { anchorWindow = window.map { w in { w } } ?? keyWindowWhileActive }
    #endif

    /// Hides any toast immediately. Returns true if one was showing.
    @discardableResult
    public static func hideNow() -> Bool {
        hideWork?.cancel()
        hideWork = nil
        epoch += 1
        leaving = false
        guard let p = panel else { return false }
        let wasVisible = p.isVisible
        p.orderOut(nil)
        panel = nil   // release it; toasts are rare
        return wasVisible
    }

    /// Shows `text`. `kind` picks the mark (worked out from the wording when nil); `swatch` shows
    /// a colour in the mark's place, for a copied colour.
    public static func show(_ text: String, kind: Kind? = nil, swatch: NSColor? = nil) {
        let text = ToastLayout.displayText(text)
        let kind = kind ?? .inferred(from: text)
        hideWork?.cancel()
        epoch += 1

        let anchor = anchorView()
        let screen = anchor?.window?.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let metrics = ToastLayout.metrics(for: text, availableWidth: visible.width)
        let anchorRect = anchor.flatMap { v in v.window?.convertToScreen(v.convert(v.bounds, to: nil)) }
        let pill = CGRect(origin: ToastLayout.origin(size: metrics.size, anchor: anchorRect, visible: visible), size: metrics.size)
        let margin = ToastLayout.shadowMargin
        var frame = pill.insetBy(dx: -margin, dy: -margin)

        let p = panel ?? makePanel()
        panel = p
        guard let view else { return }
        // Replaced where it stands when the new pill has the same foot; the window covers both
        // pills while one turns into the other.
        var from: CGRect?
        if p.isVisible, let old = pillFrame, abs(old.midX - pill.midX) < 2, abs(old.minY - pill.minY) < 2 {
            frame = frame.union(old.insetBy(dx: -margin, dy: -margin))
            from = old.offsetBy(dx: -frame.minX, dy: -frame.minY)
        }
        p.appearance = anchor?.window?.appearance
        #if SNAPLINE_SELFTEST
        if let forced = appearanceForSelfTest { p.appearance = forced }
        #endif
        p.setFrame(frame, display: false)
        // Over the canvas, clicks and drags belong to the image under it: no hover hold there.
        let overCanvas = anchorRect != nil
        p.ignoresMouseEvents = overCanvas
        view.show(ToastView.Content(text: text, kind: kind, swatch: swatch), metrics: metrics,
                  pillFrame: pill.offsetBy(dx: -frame.minX, dy: -frame.minY), from: from,
                  pointerInside: !overCanvas && pill.contains(NSEvent.mouseLocation), motion: !reduceMotion())
        leaving = false
        p.orderFrontRegardless()
        announce(text, kind)

        let duration = ToastLayout.duration(for: text, kind: kind)
        deadline = Date(timeIntervalSinceNow: duration)
        if !view.isHovered { scheduleHide(after: duration) }
    }

    /// The part of `anchorWindow` to show over, when it is on screen and has one.
    private static func anchorView() -> NSView? {
        guard let window = anchorWindow(), window.isVisible, !window.isMiniaturized else { return nil }
        return (window.delegate as? ToastAnchoring)?.toastAnchorView
    }

    /// One-shot work item, no repeating timer.
    private static func scheduleHide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { dismiss() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Fades the toast out, then releases it.
    private static func dismiss() {
        hideWork?.cancel()
        hideWork = nil
        guard let view, !leaving else { return }
        leaving = true
        epoch += 1
        let mine = epoch
        view.disappear(motion: !reduceMotion()) {
            if epoch == mine { hideNow() }
        }
    }

    private static func hoverChanged(_ inside: Bool) {
        guard !leaving else { return }
        if inside {
            hideWork?.cancel()
        } else {
            scheduleHide(after: max(ToastLayout.lingerAfterHover, deadline.timeIntervalSinceNow))
        }
    }

    private static func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = false   // the pill draws its own, which moves with it
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let v = ToastView(frame: .zero)
        v.onHover = { hoverChanged($0) }
        v.onClick = { dismiss() }
        p.contentView = v
        return p
    }
}

/// The toast's window content: the pill (its surface and hairline, clipping the mark and the
/// text inside it) over two shadows, all plain layers on a stage that the appear and disappear
/// animations move as one.
final class ToastView: NSView {
    struct Content: Equatable {
        var text: String
        var kind: ToastKind
        var swatch: NSColor?
    }

    private let stage = CALayer()
    /// The soft shadow around the pill and the tight one under it.
    private let ambient = CALayer(), contact = CALayer()
    private let pill = CALayer()
    private var icon = CAShapeLayer()
    private var label = ToastTextLayer()
    private(set) var content: Content?
    /// The pill, in this view's coordinates.
    private(set) var pillFrame = CGRect.zero
    private(set) var isHovered = false
    private var hoverArea: NSTrackingArea?
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    private static let easeOut = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
    /// Overshoots a little: the mark's pop.
    private static let pop = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ambient.shadowRadius = 14
        ambient.shadowOffset = CGSize(width: 0, height: -5)
        contact.shadowRadius = 1.5
        contact.shadowOffset = CGSize(width: 0, height: -1)
        pill.cornerRadius = ToastLayout.cornerRadius
        pill.cornerCurve = .continuous
        pill.masksToBounds = true
        for l in [ambient, contact, pill] { stage.addSublayer(l) }
        layer?.addSublayer(stage)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    // MARK: Showing

    /// Shows `content` in a pill at `new`. `old` is the pill being replaced, in the same
    /// coordinates (nil: none, so this one appears); `pointerInside`: the pointer is over the new
    /// pill. Without `motion` only opacity changes.
    func show(_ content: Content, metrics: ToastLayout.Metrics, pillFrame new: CGRect, from old: CGRect?, pointerInside: Bool, motion: Bool) {
        let same = old != nil && content == self.content
        let fadeFrom = stage.presentation()?.opacity ?? 1
        self.content = content
        pillFrame = new
        setAccessibilityValue(content.text)
        updateHoverArea(pointerInside: pointerInside)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if old != nil, !same {
            // Set before the animations are added: it waits for those added after it.
            CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.removeFaded() } }
        }
        stage.removeAllAnimations()
        stage.transform = CATransform3DIdentity
        stage.opacity = 1
        // The stage scales about the pill's centre.
        stage.anchorPoint = bounds.isEmpty ? CGPoint(x: 0.5, y: 0.5) : CGPoint(x: new.midX / bounds.width, y: new.midY / bounds.height)
        stage.frame = bounds
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: new.size), cornerWidth: ToastLayout.cornerRadius,
                          cornerHeight: ToastLayout.cornerRadius, transform: nil)
        for l in [ambient, contact, pill] {
            if let old, motion, !same {
                // In place: the pill takes its new size about the same foot.
                Self.animate(l, "bounds", from: l.bounds, 0.24)
                Self.animate(l, "position", from: CGPoint(x: old.midX, y: old.midY), 0.24)
                if l !== pill { Self.animate(l, "shadowPath", from: l.shadowPath, 0.24) }
            }
            l.frame = new
            if l !== pill { l.shadowPath = path }
        }
        pill.borderWidth = 1 / scale

        if same {
            // The same message again: the pill stays as it is, with a nudge to acknowledge it.
            if motion {
                let nudge = CAKeyframeAnimation(keyPath: "transform.scale")
                nudge.values = [1, 1.04, 1]
                nudge.duration = 0.22
                nudge.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                stage.add(nudge, forKey: "nudge")
            }
        } else {
            // The mark and the text sit in the pill, measured from its left end, so they keep to
            // that end while the pill changes width.
            let oldIcon = icon, oldLabel = label
            icon = makeIcon(content, frame: metrics.iconFrame, motion: motion)
            label = ToastTextLayer()
            label.frame = metrics.textFrame
            label.contentsScale = scale
            pill.addSublayer(icon)
            pill.addSublayer(label)
            if old != nil {
                // The old mark and text fade out as the new ones fade in, and the mark pops.
                for (was, now) in [(oldIcon as CALayer, icon as CALayer), (oldLabel, label)] {
                    was.removeAllAnimations()
                    Self.animate(was, "opacity", from: was.opacity, 0.1)
                    was.opacity = 0
                    Self.animate(now, "opacity", from: 0, 0.18, after: 0.05)   // the two texts barely overlap
                }
                if motion { Self.animate(icon, "transform.scale", from: 0.5, 0.3, Self.pop) }
                if fadeFrom < 1 { Self.animate(stage, "opacity", from: fadeFrom, 0.12) }   // it was on its way out
            } else {
                for l in pill.sublayers ?? [] where l !== icon && l !== label { l.removeFromSuperlayer() }
                Self.animate(stage, "opacity", from: 0, 0.16)
                if motion {
                    let low = CATransform3DScale(CATransform3DMakeTranslation(0, -8, 0), 0.94, 0.94, 1)
                    Self.animate(stage, "transform", from: low, 0.26)
                }
            }
        }
        applyColors()
        CATransaction.commit()
    }

    /// The marks and texts on the pill: the showing ones, and any still fading out.
    var pillContentCount: Int { pill.sublayers?.count ?? 0 }

    /// Takes the marks and texts that have finished fading out off the pill.
    private func removeFaded() {
        for l in pill.sublayers ?? [] where l !== icon && l !== label && l.animation(forKey: "opacity") == nil {
            l.removeFromSuperlayer()
        }
    }

    /// Fades the pill out (sinking a little, with `motion`), then calls `done`.
    func disappear(motion: Bool, done: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        let timing = CAMediaTimingFunction(name: .easeIn)
        Self.animate(stage, "opacity", from: stage.presentation()?.opacity ?? 1, 0.18, timing)
        stage.opacity = 0
        if motion {
            Self.animate(stage, "transform", from: CATransform3DIdentity, 0.18, timing)
            stage.transform = CATransform3DScale(CATransform3DMakeTranslation(0, -4, 0), 0.97, 0.97, 1)
        }
        CATransaction.commit()
    }

    /// Animates `key` of `layer` from `from` to the value it is given next, holding `from` for `delay` first.
    private static func animate(_ layer: CALayer, _ key: String, from: Any?, _ duration: CFTimeInterval,
                                _ timing: CAMediaTimingFunction = easeOut, after delay: CFTimeInterval = 0) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.duration = duration
        a.timingFunction = timing
        if delay > 0 {
            a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .backwards
        }
        layer.add(a, forKey: key)
    }

    private func makeIcon(_ content: Content, frame: CGRect, motion: Bool) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.frame = frame
        l.contentsScale = scale
        if content.swatch != nil {
            l.path = CGPath(ellipseIn: l.bounds.insetBy(dx: 2.5, dy: 2.5), transform: nil)
            l.lineWidth = 1
        } else {
            l.path = content.kind.icon.path(in: l.bounds)
        }
        guard content.kind == .progress, content.swatch == nil else { return l }
        // The spinner turns only while it shows; under Reduce Motion it pulses instead.
        let still = !motion
        let spin = CABasicAnimation(keyPath: still ? "opacity" : "transform.rotation.z")
        spin.fromValue = still ? 1 : 0
        spin.toValue = still ? 0.35 : -2 * CGFloat.pi
        spin.duration = still ? 0.7 : 0.8
        spin.autoreverses = still
        spin.repeatCount = .infinity
        spin.timingFunction = CAMediaTimingFunction(name: still ? .easeInEaseOut : .linear)
        l.add(spin, forKey: "spin")
        return l
    }

    /// Colours as they are in this view's appearance.
    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        pill.backgroundColor = SLTheme.cgColor(SLTheme.toastBackground, in: self)
        pill.borderColor = SLTheme.cgColor(SLTheme.toastBorder, in: self)
        contact.shadowOpacity = dark ? 0.4 : 0.12
        ambient.shadowOpacity = dark ? 0.5 : 0.2
        guard let content else { return }
        icon.fillColor = content.swatch?.cgColor ?? SLTheme.cgColor(content.kind.tint, in: self)
        icon.strokeColor = content.swatch == nil ? nil : SLTheme.cgColor(SLTheme.toolbarDivider, in: self)
        let ink = NSColor(cgColor: SLTheme.cgColor(SLTheme.label, in: self)) ?? .labelColor
        label.text = NSAttributedString(string: content.text, attributes: ToastLayout.attributes(color: ink))
        label.setNeedsDisplay()
    }

    override func viewDidChangeEffectiveAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyColors()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        for l in [icon, label] as [CALayer] { l.contentsScale = scale }
        pill.borderWidth = 1 / scale
        label.setNeedsDisplay()
    }

    // MARK: Pointer

    /// A pointer that moves onto the pill, or moves while over it, holds it; one merely resting
    /// where the pill appears doesn't.
    private func updateHoverArea(pointerInside: Bool) {
        if let hoverArea { removeTrackingArea(hoverArea) }
        isHovered = isHovered && pointerInside
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways]
        if pointerInside { options.insert(.assumeInside) }
        let area = NSTrackingArea(rect: pillFrame, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    private func setHovered(_ on: Bool) {
        guard on != isHovered else { return }
        isHovered = on
        onHover?(on)
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseMoved(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    /// Only the pill takes clicks; the room left around it for the shadow doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        pillFrame.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// Text drawn into a layer: wrapped, and cut with "…" where its frame ends.
private final class ToastTextLayer: CALayer {
    var text = NSAttributedString()

    override init() { super.init() }

    override init(layer: Any) {
        super.init(layer: layer)
        text = (layer as? ToastTextLayer)?.text ?? text
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(in ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        text.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }
}
