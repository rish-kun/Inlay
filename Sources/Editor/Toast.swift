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

    /// One action at the pill's end, such as Undo: a word in the accent colour. A toast with one
    /// stays a little longer, takes the pointer even over the canvas (so the action can be
    /// clicked), and runs it on a click there; a click elsewhere on the pill still dismisses it.
    public struct Action {
        public var title: String
        /// Said after the message to VoiceOver users, who can't click the word: the keyboard route.
        public var spokenHint: String?
        public var perform: @MainActor () -> Void
        public init(_ title: String, spokenHint: String? = nil, perform: @escaping @MainActor () -> Void) {
            self.title = title
            self.spokenHint = spokenHint
            self.perform = perform
        }
    }

    private static var panel: NSPanel?
    /// The showing toast's action, if it has one.
    private static var action: Action?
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

    /// The window messages may belong over: the key one, while Inlay is the active app.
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
        action = nil
        guard let p = panel else { return false }
        let wasVisible = p.isVisible
        p.orderOut(nil)
        panel = nil   // release it; toasts are rare
        return wasVisible
    }

    /// Shows `text`. `kind` picks the mark (worked out from the wording when nil); `swatch` shows
    /// a colour in the mark's place, for a copied colour.
    /// Told of every message shown, with the `scope` of the task that showed it (tests: which
    /// toasts their own actions raised, among other tests' toasts). Several can listen at once,
    /// since suites run side by side: each adds its own and removes only that one.
    private static var observers: [UUID: (String, Kind, String?) -> Void] = [:]

    /// Starts listening; pass the returned token to `stopObserving` when done.
    public static func observe(_ observer: @escaping (String, Kind, String?) -> Void) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    public static func stopObserving(_ token: UUID) { observers[token] = nil }
    /// Set around work whose toasts a test wants to tell apart from everyone else's.
    @TaskLocal public static var scope: String?

    public static func show(_ text: String, kind: Kind? = nil, swatch: NSColor? = nil, action: Action? = nil) {
        let text = ToastLayout.displayText(text)
        self.action = action
        let kind = kind ?? .inferred(from: text)
        for observer in observers.values { observer(text, kind, scope) }
        hideWork?.cancel()
        epoch += 1

        let anchor = anchorView()
        let screen = anchor?.window?.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let metrics = ToastLayout.metrics(for: text, availableWidth: visible.width, action: action?.title)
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
        // An action must be clickable, wherever the pill is; the pill is small and low on the canvas.
        p.ignoresMouseEvents = overCanvas && action == nil
        view.show(ToastView.Content(text: text, kind: kind, swatch: swatch, action: action?.title), metrics: metrics,
                  pillFrame: pill.offsetBy(dx: -frame.minX, dy: -frame.minY), from: from,
                  pointerInside: !overCanvas && pill.contains(NSEvent.mouseLocation), motion: !reduceMotion())
        leaving = false
        p.orderFrontRegardless()
        announce([text, action?.spokenHint].compactMap { $0 }.joined(separator: ". "), kind)

        let duration = ToastLayout.duration(for: text, kind: kind, hasAction: action != nil)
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
        v.onAction = {
            let run = action
            dismiss()
            run?.perform()
        }
        p.contentView = v
        return p
    }
}

/// The toast's window content: an `SLFloatingSurface` (the pill, its hairline and its two
/// shadows, on a stage that the appear and disappear animations move as one) holding the mark and
/// the text.
final class ToastView: NSView {
    struct Content: Equatable {
        var text: String
        var kind: ToastKind
        var swatch: NSColor?
        /// The action's title, drawn at the pill's end.
        var action: String? = nil
    }

    private let surface = SLFloatingSurface(cornerRadius: ToastLayout.cornerRadius)
    private var stage: CALayer { surface.stage }
    private var pill: CALayer { surface.content }
    private var icon = CAShapeLayer()
    private var label = ToastTextLayer()
    /// The action's word, and the soft capsule behind it while the pointer is over it.
    private var actionLabel: ToastTextLayer?
    private var actionHover: CALayer?
    /// The action's area, in this view's coordinates (nil: no action).
    private(set) var actionFrame: CGRect?
    private(set) var content: Content?
    /// The pill, in this view's coordinates.
    private(set) var pillFrame = CGRect.zero
    private(set) var isHovered = false
    private var hoverArea: NSTrackingArea?
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onAction: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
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
        // In place (from the old pill, with motion): the pill takes its new size about the same foot.
        surface.setFrame(new, in: bounds, morphingFrom: motion && !same ? old : nil)

        if same {
            // The same message again: the pill stays as it is, with a nudge to acknowledge it.
            if motion { surface.nudge() }
        } else {
            // The mark and the text sit in the pill, measured from its left end, so they keep to
            // that end while the pill changes width.
            let oldIcon = icon, oldLabel = label, oldAction = [actionHover, actionLabel].compactMap { $0 as CALayer? }
            icon = makeIcon(content, frame: metrics.iconFrame, motion: motion)
            label = ToastTextLayer()
            label.frame = metrics.textFrame
            label.contentsScale = scale
            pill.addSublayer(icon)
            pill.addSublayer(label)
            makeAction(content, metrics: metrics)
            if old != nil {
                // The old mark and text fade out as the new ones fade in, and the mark pops.
                for (was, now) in [(oldIcon as CALayer, icon as CALayer), (oldLabel, label)] {
                    was.removeAllAnimations()
                    Self.animate(was, "opacity", from: was.opacity, 0.1)
                    was.opacity = 0
                    Self.animate(now, "opacity", from: 0, 0.18, after: 0.05)   // the two texts barely overlap
                }
                for was in oldAction {
                    Self.animate(was, "opacity", from: was.opacity, 0.1)
                    was.opacity = 0
                }
                if let actionLabel { Self.animate(actionLabel, "opacity", from: 0, 0.18, after: 0.05) }
                if motion { Self.animate(icon, "transform.scale", from: 0.5, 0.3, SLFloatingSurface.pop) }
                if fadeFrom < 1 { Self.animate(stage, "opacity", from: fadeFrom, 0.12) }   // it was on its way out
            } else {
                for l in pill.sublayers ?? [] where !isShowing(l) { l.removeFromSuperlayer() }
                surface.appear(motion: motion)
            }
        }
        applyColors()
        CATransaction.commit()
    }

    /// The marks and texts on the pill: the showing ones, and any still fading out.
    var pillContentCount: Int { pill.sublayers?.count ?? 0 }

    /// Takes the marks and texts that have finished fading out off the pill.
    private func removeFaded() {
        for l in pill.sublayers ?? [] where !isShowing(l) && l.animation(forKey: "opacity") == nil {
            l.removeFromSuperlayer()
        }
    }

    /// One of the layers of the message showing (not one fading out).
    private func isShowing(_ l: CALayer) -> Bool {
        l === icon || l === label || l === actionLabel || l === actionHover
    }

    /// The action's word and its hover capsule, for `content` (none without an action).
    private func makeAction(_ content: Content, metrics: ToastLayout.Metrics) {
        actionLabel = nil
        actionHover = nil
        actionFrame = nil
        guard content.action != nil, let capsule = metrics.actionFrame, let text = metrics.actionTextFrame else { return }
        let hover = CALayer()
        hover.frame = capsule
        hover.cornerRadius = capsule.height / 2
        hover.opacity = 0
        let l = ToastTextLayer()
        l.frame = text
        l.contentsScale = scale
        pill.addSublayer(hover)
        pill.addSublayer(l)
        actionHover = hover
        actionLabel = l
        actionFrame = capsule.offsetBy(dx: pillFrame.minX, dy: pillFrame.minY)
    }

    /// Fades the pill out (sinking a little, with `motion`), then calls `done`.
    func disappear(motion: Bool, done: @escaping @MainActor () -> Void) {
        surface.disappear(motion: motion, done: done)
    }

    private static func animate(_ layer: CALayer, _ key: String, from: Any?, _ duration: CFTimeInterval,
                                _ timing: CAMediaTimingFunction = SLFloatingSurface.easeOut, after delay: CFTimeInterval = 0) {
        SLFloatingSurface.animate(layer, key, from: from, duration, timing, after: delay)
    }

    private func makeIcon(_ content: Content, frame: CGRect, motion: Bool) -> CAShapeLayer {
        guard content.swatch != nil else { return SLFloatingSurface.mark(content.kind.mark, frame: frame, scale: scale, motion: motion) }
        let l = CAShapeLayer()
        l.frame = frame
        l.contentsScale = scale
        l.path = CGPath(ellipseIn: l.bounds.insetBy(dx: 2.5, dy: 2.5), transform: nil)
        l.lineWidth = 1
        return l
    }

    /// Colours as they are in this view's appearance.
    private func applyColors() {
        surface.applyColors(for: self)
        guard let content else { return }
        icon.fillColor = content.swatch?.cgColor ?? SLTheme.cgColor(content.kind.mark.tint, in: self)
        icon.strokeColor = content.swatch == nil ? nil : SLTheme.cgColor(SLTheme.toolbarDivider, in: self)
        let ink = NSColor(cgColor: SLTheme.cgColor(SLTheme.label, in: self)) ?? .labelColor
        label.text = NSAttributedString(string: content.text, attributes: ToastLayout.attributes(color: ink))
        label.setNeedsDisplay()
        if let actionLabel, let title = content.action {
            let tint = NSColor(cgColor: SLTheme.cgColor(SLTheme.accentInk, in: self)) ?? .controlAccentColor
            var attributes = ToastLayout.attributes(color: tint)
            attributes[.font] = ToastLayout.actionFont
            actionLabel.text = NSAttributedString(string: title, attributes: attributes)
            actionLabel.setNeedsDisplay()
            actionHover?.backgroundColor = SLTheme.cgColor(SLTheme.controlHover, in: self)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyColors()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        for l in [icon, label, actionLabel].compactMap({ $0 as CALayer? }) { l.contentsScale = scale }
        actionLabel?.setNeedsDisplay()
        pill.borderWidth = SLFloatingSurface.hairline(for: self)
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

    override func mouseEntered(with event: NSEvent) { setHovered(true); trackAction(event) }
    override func mouseMoved(with event: NSEvent) { setHovered(true); trackAction(event) }
    override func mouseExited(with event: NSEvent) { setHovered(false); showActionHover(false) }

    /// The action's capsule shows while the pointer is over it: it's the one part of the pill that does something.
    private func trackAction(_ event: NSEvent) {
        showActionHover(actionFrame?.contains(convert(event.locationInWindow, from: nil)) ?? false)
    }

    private func showActionHover(_ on: Bool) {
        guard let actionHover, (actionHover.opacity == 1) != on else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        actionHover.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    /// Only the pill takes clicks; the room left around it for the shadow doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        pillFrame.contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if actionFrame?.contains(convert(event.locationInWindow, from: nil)) == true { onAction?() } else { onClick?() }
    }

    /// The action's area (for tests and self-tests).
    var actionFrameForTesting: CGRect? { actionFrame }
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
