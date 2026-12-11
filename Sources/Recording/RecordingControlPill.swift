import AppKit
import SnaplineUI

/// The small floating control shown while recording, in the toast's look (`SLFloatingSurface`: the
/// same surface, corners, hairline, shadows and motion): a recording dot, the time recorded, then
/// Pause or Resume, Stop and Cancel. It never takes focus, so the app being recorded keeps the
/// keyboard, and it can be dragged out of the way by its body. Inlay's windows are left out of
/// recordings, so it never appears in the video.
@MainActor
public final class RecordingControlPill {
    public struct Actions {
        public var pause: @MainActor () -> Void
        public var resume: @MainActor () -> Void
        public var stop: @MainActor () -> Void
        public var cancel: @MainActor () -> Void
        public init(pause: @escaping @MainActor () -> Void, resume: @escaping @MainActor () -> Void,
                    stop: @escaping @MainActor () -> Void, cancel: @escaping @MainActor () -> Void) {
            self.pause = pause
            self.resume = resume
            self.stop = stop
            self.cancel = cancel
        }
    }

    // The toast's one-line capsule: 36 pt tall with 18 pt corners; the buttons inside are circles
    // inset 4 pt, so their corners stay concentric with the pill's.
    static let height: CGFloat = 36
    static let cornerRadius: CGFloat = 18
    static let buttonSide: CGFloat = 28
    static let buttonPitch: CGFloat = 30
    static let iconSide: CGFloat = 16
    /// The status mark's slot and the text's start, as the toast's (`ToastLayout`).
    static let markX: CGFloat = 8
    static let markSide: CGFloat = 20
    static let textX: CGFloat = 32
    static let gapAfterText: CGFloat = 10
    static let inset: CGFloat = 4
    /// Above the bottom of the screen, as the toast sits.
    static let screenLift: CGFloat = 56
    static let regionGap: CGFloat = 12

    let panel: NSPanel
    let view: PillView
    private var timer: Timer?
    private let elapsed: @MainActor () -> Double

    public init(actions: Actions, elapsed: @escaping @MainActor () -> Double) {
        self.elapsed = elapsed
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "Recording"
        view = PillView(actions: actions)
        panel.contentView = view
    }

    public var window: NSWindow { panel }
    public var isVisible: Bool { panel.isVisible }

    /// The pill's size for the time it shows.
    static func size(timeWidth: CGFloat) -> CGSize {
        CGSize(width: (textX + timeWidth + gapAfterText + 1 + 6 + 2 * buttonPitch + buttonSide + inset).rounded(.up), height: height)
    }

    /// Where the pill goes (its origin, global AppKit points): just under the recorded area when
    /// there's room, else just above it, else low on the screen's centre (a whole-screen recording).
    /// Inside `visible` either way.
    public static func origin(size: CGSize, region: CGRect?, visible: CGRect) -> CGPoint {
        var x = visible.midX - size.width / 2, y = visible.minY + screenLift
        if let region, region.intersects(visible) {
            x = region.midX - size.width / 2
            let below = region.minY - regionGap - size.height, above = region.maxY + regionGap
            if below >= visible.minY + 8 { y = below } else if above + size.height <= visible.maxY - 8 { y = above }
        }
        x = min(max(x, visible.minX + 8), visible.maxX - 8 - size.width)
        y = min(max(y, visible.minY + 8), visible.maxY - 8 - size.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Shows the pill on `screen`, by `region` (the recorded area, global AppKit points) if any.
    public func show(on screen: NSScreen, region: CGRect?, appearance: NSAppearance? = nil) {
        let size = Self.size(timeWidth: view.timeWidth)
        let margin = SLFloatingSurface.shadowMargin
        let origin = Self.origin(size: size, region: region, visible: screen.visibleFrame)
        panel.appearance = appearance
        panel.setFrame(CGRect(origin: origin, size: size).insetBy(dx: -margin, dy: -margin), display: false)
        view.layoutPill(size: size)
        view.setTime(RecordingTimeline.clock(0))
        panel.orderFrontRegardless()
        view.appear(motion: !SLFloatingSurface.reduceMotion())
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        view.setTime(RecordingTimeline.clock(elapsed()))
    }

    public func setPaused(_ paused: Bool) {
        view.setPaused(paused)
        tick()
    }

    /// Fades out (sinking a little), then lets the window go. Nothing of it keeps running.
    public func close(animated: Bool = true) {
        timer?.invalidate()
        timer = nil
        guard panel.isVisible else { return }
        guard animated else { panel.orderOut(nil); return }
        view.disappear(motion: !SLFloatingSurface.reduceMotion()) { [panel] in panel.orderOut(nil) }
    }
}

/// The pill's content: the surface on a stage, the mark and time drawn on it, the buttons above.
final class PillView: NSView {
    private let surface = SLFloatingSurface(cornerRadius: RecordingControlPill.cornerRadius)
    private let dot = CAShapeLayer()
    private let pauseMark = CAShapeLayer()
    private let time = CATextLayer()
    private let divider = CALayer()
    let pauseButton: RecordingButton
    let stopButton: RecordingButton
    let cancelButton: RecordingButton
    private let actions: RecordingControlPill.Actions
    private(set) var paused = false
    private(set) var pillFrame = CGRect.zero

    static var font: NSFont { .monospacedDigitSystemFont(ofSize: 13, weight: .medium) }

    init(actions: RecordingControlPill.Actions) {
        self.actions = actions
        pauseButton = RecordingButton(.glyph(.pause), label: "Pause", side: RecordingControlPill.buttonSide, iconSide: RecordingControlPill.iconSide)
        stopButton = RecordingButton(.glyph(.stop), label: "Stop and keep the recording", side: RecordingControlPill.buttonSide,
                                     iconSide: RecordingControlPill.iconSide)
        cancelButton = RecordingButton(.kit(.close), label: "Cancel and discard the recording", side: RecordingControlPill.buttonSide,
                                       iconSide: 14)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(surface.stage)
        for l in [dot, pauseMark, time, divider] as [CALayer] { surface.content.addSublayer(l) }
        time.font = Self.font
        time.fontSize = Self.font.pointSize
        time.alignmentMode = .left
        pauseMark.isHidden = true
        for b in [pauseButton, stopButton, cancelButton] {
            b.cornerRadius = RecordingControlPill.buttonSide / 2
            addSubview(b)
        }
        pauseButton.onPress = { [weak self] in
            guard let self else { return }
            paused ? actions.resume() : actions.pause()
        }
        stopButton.onPress = { actions.stop() }
        cancelButton.onPress = { actions.cancel() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Recording")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Room for the time: as wide as "00:00", so the pill doesn't change width every second.
    var timeWidth: CGFloat {
        ceil(("00:00" as NSString).size(withAttributes: [.font: Self.font]).width)
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    func layoutPill(size: CGSize) {
        let m = SLFloatingSurface.shadowMargin
        pillFrame = CGRect(x: m, y: m, width: size.width, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.setFrame(pillFrame, in: bounds, morphingFrom: nil)
        let mid = size.height / 2
        let markSlot = CGRect(x: RecordingControlPill.markX, y: mid - RecordingControlPill.markSide / 2,
                              width: RecordingControlPill.markSide, height: RecordingControlPill.markSide)
        dot.frame = markSlot
        dot.path = CGPath(ellipseIn: CGRect(x: 5, y: 5, width: 10, height: 10), transform: nil)
        pauseMark.frame = markSlot
        pauseMark.path = RecordingGlyph.pause.path(in: CGRect(x: 3, y: 3, width: 14, height: 14))
        let lineHeight = ceil(Self.font.ascender - Self.font.descender)
        time.frame = CGRect(x: RecordingControlPill.textX, y: ((size.height - lineHeight) / 2).rounded() - 1, width: timeWidth + 8, height: lineHeight + 2)
        for l in [dot, pauseMark, time] as [CALayer] { l.contentsScale = scale }
        let dividerX = RecordingControlPill.textX + timeWidth + RecordingControlPill.gapAfterText
        divider.frame = CGRect(x: dividerX, y: mid - 8, width: 1 / scale, height: 16)
        var x = pillFrame.minX + dividerX + 1 + 6
        for b in [pauseButton, stopButton, cancelButton] {
            b.frame = CGRect(x: x, y: pillFrame.minY + (size.height - RecordingControlPill.buttonSide) / 2,
                             width: RecordingControlPill.buttonSide, height: RecordingControlPill.buttonSide)
            x += RecordingControlPill.buttonPitch
        }
        applyColors()
        CATransaction.commit()
        startPulse()
    }

    func setTime(_ text: String) {
        guard (time.string as? String) != text else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        time.string = text
        CATransaction.commit()
        setAccessibilityValue(paused ? "Paused at \(text)" : text)
    }

    /// Paused: the dot gives way to a pause mark and Pause becomes Resume.
    func setPaused(_ on: Bool) {
        guard on != paused else { return }
        paused = on
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.isHidden = on
        pauseMark.isHidden = !on
        CATransaction.commit()
        pauseButton.icon = .glyph(on ? .play : .pause)
        pauseButton.toolTip = on ? "Resume" : "Pause"
        pauseButton.setAccessibilityLabel(on ? "Resume" : "Pause")
        if on { dot.removeAnimation(forKey: "pulse") } else { startPulse() }
    }

    /// The dot breathes slowly while recording, the one thing that moves (it says the recording is
    /// live); with Reduce Motion it holds still.
    private func startPulse() {
        dot.removeAnimation(forKey: "pulse")
        guard !paused, !SLFloatingSurface.reduceMotion() else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.35
        a.duration = 0.9
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(a, forKey: "pulse")
    }

    func appear(motion: Bool) { surface.appear(motion: motion) }
    func disappear(motion: Bool, done: @escaping @MainActor () -> Void) {
        dot.removeAllAnimations()
        surface.disappear(motion: motion, done: done)
    }

    private func applyColors() {
        surface.applyColors(for: self)
        dot.fillColor = SLTheme.cgColor(SLTheme.statusError, in: self)
        pauseMark.fillColor = SLTheme.cgColor(SLTheme.info, in: self)
        time.foregroundColor = SLTheme.cgColor(SLTheme.label, in: self)
        divider.backgroundColor = SLTheme.cgColor(SLTheme.separator, in: self)
    }

    override func viewDidChangeEffectiveAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyColors()
        CATransaction.commit()
    }

    /// Only the pill takes the pointer; the room left round it for the shadow doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        pillFrame.contains(convert(point, from: superview)) ? super.hitTest(point) : nil
    }
}

/// A hairline round the area being recorded, so it's clear what's in the video. It's Inlay's own
/// window, so it's never in the recording itself; the pointer passes through it.
@MainActor
public final class RecordingRegionOutline {
    private let panel: NSPanel

    /// `region` in global AppKit points.
    public init(region: CGRect) {
        let pad: CGFloat = 3
        panel = NSPanel(contentRect: region.insetBy(dx: -pad, dy: -pad), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = OutlineView(pad: pad)
    }

    public func show() { panel.orderFrontRegardless() }
    public func close() { panel.orderOut(nil) }

    private final class OutlineView: NSView {
        let pad: CGFloat
        init(pad: CGFloat) {
            self.pad = pad
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func draw(_ dirtyRect: NSRect) {
            // Just outside the recorded pixels: a dark line under a light one, visible on any content.
            let r = bounds.insetBy(dx: pad - 1.5, dy: pad - 1.5)
            NSColor(white: 0, alpha: 0.35).setStroke()
            let outer = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
            outer.lineWidth = 1
            outer.stroke()
            SLTheme.accentOnImage.withAlphaComponent(0.9).setStroke()
            let inner = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
            inner.lineWidth = 1
            let dash: [CGFloat] = [5, 4]
            inner.setLineDash(dash, count: 2, phase: 0)
            inner.stroke()
        }
    }
}
