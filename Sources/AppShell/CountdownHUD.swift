import AppKit
import SnaplineUI

/// A self-timer's count: from `seconds` down to 1, then finished; or cancelled on the way.
struct CountdownTimer: Equatable {
    enum State: Equatable { case counting(Int), finished, cancelled }
    private(set) var state: State

    init(seconds: Int) { state = seconds > 0 ? .counting(seconds) : .finished }

    /// The number showing, while counting.
    var remaining: Int? { if case .counting(let n) = state { n } else { nil } }

    /// A second has passed.
    mutating func tick() {
        guard case .counting(let n) = state else { return }
        state = n > 1 ? .counting(n - 1) : .finished
    }

    /// Esc: only a count still running can be cancelled.
    mutating func cancel() {
        if case .counting = state { state = .cancelled }
    }
}

/// The self-timer's countdown: a large number on the toast's floating surface in the middle of the
/// screen, a ring that empties over the whole count, a soft tick each second, and Esc to cancel.
/// One-shot sleeps; nothing is left running.
@MainActor
enum CountdownHUD {
    static let side: CGFloat = 132

    /// Counts down on the screen with the pointer (or `screen`). Returns true when the count ran
    /// out (capture now), false when Esc cancelled it. Esc is held as a hot key while it counts.
    @discardableResult
    static func run(seconds: Int, hotkeys: HotkeyCenter? = nil, on screen: NSScreen? = nil, sound: Bool = true) async -> Bool {
        let run = Run(seconds: seconds)
        guard run.timer.remaining != nil else { return true }
        let hud = CountdownView(total: seconds)
        let panel = makePanel(hud)
        let s = screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let f = s?.frame ?? .zero
        panel.setFrameOrigin(NSPoint(x: (f.midX - panel.frame.width / 2).rounded(), y: (f.midY - panel.frame.height / 2).rounded()))
        let esc = hotkeys?.registerTemporary(keyCode: 53) {
            run.timer.cancel()
            run.sleeper?.cancel()
        }
        let tick = sound ? NSSound(named: "Tink")?.copy() as? NSSound : nil
        tick?.volume = 0.18
        hud.start(motion: !SLCaptureSurface.reduceMotion)
        panel.orderFrontRegardless()
        while let n = run.timer.remaining {
            hud.show(n, motion: !SLCaptureSurface.reduceMotion)
            tick?.stop()
            tick?.play()
            let t = Task { _ = try? await Task.sleep(for: .seconds(1)) }
            run.sleeper = t
            await t.value
            run.timer.tick()
        }
        if let esc { hotkeys?.unregisterTemporary(esc) }
        guard run.timer.state == .finished else {
            // Cancelled: it leaves as the toast does. (Counted out, it goes at once: the screen is next.)
            hud.disappear(motion: !SLCaptureSurface.reduceMotion) { panel.orderOut(nil) }
            return false
        }
        panel.orderOut(nil)
        // Let the window server remove the HUD before the screen is captured.
        try? await Task.sleep(for: .milliseconds(80))
        return true
    }

    /// One count's state, shared with its Esc key.
    private final class Run {
        var timer: CountdownTimer
        var sleeper: Task<Void, Never>?
        init(seconds: Int) { timer = CountdownTimer(seconds: seconds) }
    }

    static func makePanel(_ content: NSView) -> NSPanel {
        let margin = CountdownView.shadowMargin
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side + 2 * margin, height: side + 2 * margin),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // the surface draws the toast's own two shadows
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        content.frame = NSRect(origin: .zero, size: panel.frame.size)
        panel.contentView = content
        return panel
    }

    #if SNAPLINE_SELFTEST
    /// Self-test (`make uxshots`): the HUD showing `n` of `total`, the ring that far through, in its
    /// own panel, in the light or dark appearance. Never counts, sounds or holds Esc.
    static func mockPanel(showing n: Int, of total: Int, dark: Bool) -> NSPanel {
        let hud = CountdownView(total: total)
        let panel = makePanel(hud)
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        hud.showStill(n)
        return panel
    }
    #endif
}

/// The countdown's content: the surface, the number, and the ring.
final class CountdownView: NSView {
    static let shadowMargin: CGFloat = 28
    private let surface = SLCaptureSurfaceLayer(cornerRadius: 30)
    private let ring = CAShapeLayer(), track = CAShapeLayer()
    private var number = CATextLayer()
    private let caption = CATextLayer()
    private let total: Int
    /// The number's colour in the current appearance (an attributed string ignores the layer's own).
    private var numberColor = NSColor.labelColor.cgColor

    init(total: Int) {
        self.total = total
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(surface.layer)
        for l in [track, ring] {
            l.fillColor = nil
            l.lineWidth = 3
            l.lineCap = .round
            surface.body.addSublayer(l)
        }
        caption.string = "esc to cancel"
        caption.alignmentMode = .center
        caption.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        caption.fontSize = 10.5
        surface.body.addSublayer(caption)
        number.alignmentMode = .center
        surface.body.addSublayer(number)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static var numberFont: NSFont {
        let base = NSFont.systemFont(ofSize: 58, weight: .semibold)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 58) } ?? base
    }

    override func layout() {
        super.layout()
        let m = Self.shadowMargin, side = CountdownHUD.side
        surface.setFrame(CGRect(x: m, y: m, width: side, height: side))
        let ringRect = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 12, dy: 12)
        // Starts at the top and runs clockwise as it empties.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: ringRect.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for l in [track, ring] { l.frame = CGRect(x: 0, y: 0, width: side, height: side); l.path = path }
        number.frame = CGRect(x: 0, y: (side - 70) / 2 + 6, width: side, height: 70)
        caption.frame = CGRect(x: 0, y: 26, width: side, height: 14)
        applyColors()
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func applyColors() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.apply(dark: dark, scale: scale)
        track.strokeColor = SLTheme.cgColor(SLTheme.toolSelected, in: self)   // visible on the light surface too
        ring.strokeColor = SLTheme.cgColor(SLTheme.accentInk, in: self)
        caption.foregroundColor = SLTheme.cgColor(SLTheme.info, in: self)
        numberColor = SLTheme.cgColor(SLTheme.label, in: self)
        if let n = (number.string as? NSAttributedString)?.string { number.string = Self.numberText(n, color: numberColor) }
        for l in [caption, number] { l.contentsScale = scale }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() { applyColors() }
    override func viewDidChangeBackingProperties() { applyColors() }

    /// The surface comes in as the toast does, and the ring starts emptying over the whole count.
    func start(motion: Bool) {
        layoutSubtreeIfNeeded()
        surface.appear(motion: motion)
        let drain = CABasicAnimation(keyPath: "strokeEnd")
        drain.fromValue = 1
        drain.toValue = 0
        drain.duration = CFTimeInterval(total)
        drain.timingFunction = CAMediaTimingFunction(name: .linear)
        ring.strokeEnd = 0
        ring.add(drain, forKey: "drain")
    }

    func disappear(motion: Bool, done: @escaping @MainActor () -> Void) { surface.disappear(motion: motion, done: done) }

    /// The next second's number: the old one fades as the new one pops in (a fade alone under Reduce Motion).
    func show(_ n: Int, motion: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let old = number
        let new = CATextLayer()
        new.alignmentMode = .center
        new.frame = old.frame
        new.contentsScale = scale
        new.string = Self.numberText("\(n)", color: numberColor)
        surface.body.addSublayer(new)
        number = new
        if old.string != nil {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.12
            old.opacity = 0
            old.add(fade, forKey: "fade")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { old.removeFromSuperlayer() }
        } else {
            old.removeFromSuperlayer()
        }
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.duration = 0.16
        new.add(appear, forKey: "appear")
        if motion {
            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.82
            pop.duration = 0.3
            pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)   // the toast's mark pop
            new.add(pop, forKey: "pop")
        }
        CATransaction.commit()
    }

    private static func numberText(_ s: String, color: CGColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: numberFont, .foregroundColor: NSColor(cgColor: color) ?? NSColor.labelColor])
    }

    /// For screenshots: `n` showing, the ring as it is with `n` seconds to go.
    func showStill(_ n: Int) {
        layoutSubtreeIfNeeded()
        show(n, motion: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        number.removeAllAnimations()
        ring.strokeEnd = CGFloat(n) / CGFloat(max(total, 1)) - 0.5 / CGFloat(max(total, 1))
        CATransaction.commit()
    }
}
