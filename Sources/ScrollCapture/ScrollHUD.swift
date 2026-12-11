import AppKit
import SnaplineUI

/// What a scrolling capture without Accessibility says, and how it lets the user fix that: the
/// HUD shows "Autoscroll needs Accessibility" with Open Settings every time it falls back to
/// manual scrolling, and says so once the permission is on (the next capture then scrolls).
public struct ScrollAccessibilityHelp: Sendable {
    /// Opens System Settings ▸ Privacy & Security ▸ Accessibility.
    public var openSettings: @MainActor @Sendable () -> Void
    /// Whether Inlay may post scroll events now (read again while the HUD shows).
    public var isTrusted: @MainActor @Sendable () -> Bool

    public init(openSettings: @escaping @MainActor @Sendable () -> Void, isTrusted: @escaping @MainActor @Sendable () -> Bool) {
        self.openSettings = openSettings
        self.isTrusted = isTrusted
    }
}

/// How a scrolling capture runs: an auto mode needs Accessibility to post scroll events, so
/// without it the user scrolls and the HUD says why. Asked afresh for every capture, so allowing
/// Accessibility takes effect at the next one, without relaunching.
public struct ScrollPlan: Equatable, Sendable {
    public var mode: ScrollMode
    /// The capture fell back to manual scrolling for want of Accessibility.
    public var needsAccessibility: Bool

    public static func make(_ requested: ScrollMode, trusted: () -> Bool) -> ScrollPlan {
        guard requested != .manual, !trusted() else { return ScrollPlan(mode: requested, needsAccessibility: false) }
        return ScrollPlan(mode: .manual, needsAccessibility: true)
    }
}

/// What a scrolling capture shows: a dashed frame just outside the region (click-through,
/// never in the frames) and a side panel with a live preview, the height so far, a hint, and
/// Stop (Done when the user scrolls) / Cancel. Neither panel takes focus from the page being scrolled.
@MainActor
final class ScrollHUD {
    private let frame: NSPanel
    private let side: NSPanel
    let card: ScrollHUDCard
    static let sideWidth: CGFloat = 180

    /// `region` in global AppKit points.
    init(region: CGRect, manual: Bool, status text: String, help: ScrollAccessibilityHelp? = nil,
         onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        frame = NSPanel(contentRect: region.insetBy(dx: -4, dy: -4), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        frame.isOpaque = false
        frame.backgroundColor = .clear
        frame.ignoresMouseEvents = true
        frame.level = .statusBar
        frame.hasShadow = false
        frame.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        frame.contentView = DashedFrame()

        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? region
        // Taller with the Accessibility notice, so the preview keeps a useful height.
        let h = min(max(region.height, help == nil ? 220 : 300), 420)
        // A gap as wide as the card's shadow margin, so the panel's edge stays off the region being scrolled.
        let gap = SurfaceCard.shadowMargin
        let x = region.maxX + gap + Self.sideWidth <= vf.maxX ? region.maxX + gap : max(vf.minX, region.minX - gap - Self.sideWidth)
        let y = min(max(region.maxY - h, vf.minY), vf.maxY - h)
        // The panel leaves room round the card for the toast's shadows, which the card draws itself.
        let m = SurfaceCard.shadowMargin
        side = NSPanel(contentRect: CGRect(x: x, y: y, width: Self.sideWidth, height: h).insetBy(dx: -m, dy: -m),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        side.isOpaque = false
        side.backgroundColor = .clear
        side.level = .statusBar
        side.hasShadow = false
        side.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        card = ScrollHUDCard(manual: manual, status: text, help: help, onDone: onDone, onCancel: onCancel)
        side.contentView = card
        frame.orderFrontRegardless()
        side.orderFrontRegardless()
        card.appear()
    }

    var windowNumbers: [Int] { [frame.windowNumber, side.windowNumber] }

    func setStatus(_ text: String) { card.status.text = text }

    func update(height: Int, strip: CGImage?, direction: ScrollDirection) { card.update(height: height, strip: strip, direction: direction) }

    func close() {
        frame.orderOut(nil)
        side.orderOut(nil)
        card.close()
    }
}

/// The side panel's card: the height so far, the hint, the Accessibility notice when Inlay can't
/// scroll, the preview, and the buttons. A view of its own, so it can be drawn without the panels.
@MainActor
final class ScrollHUDCard: SurfaceCard {
    let status = SLLabel("", style: .small)
    let heightLabel = SLLabel("", style: .title)
    fileprivate let preview = PreviewStack()
    /// Shown when the capture fell back to manual scrolling for want of Accessibility.
    let notice: AccessibilityNotice?
    private var trustTimer: Timer?

    init(manual: Bool, status text: String, help: ScrollAccessibilityHelp?, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        notice = help.map { AccessibilityNotice(help: $0) }
        super.init(frame: CGRect(x: 0, y: 0, width: ScrollHUD.sideWidth + 2 * Self.shadowMargin, height: 300))
        let m = Self.shadowMargin
        status.text = text
        status.color = SLTheme.info
        status.maxWidth = ScrollHUD.sideWidth - 24
        heightLabel.color = SLTheme.label
        let done = SLButton(title: manual ? "Done" : "Stop", style: .primary)
        done.onPress = onDone
        let cancel = SLButton(title: "Cancel")
        cancel.onPress = onCancel
        let buttons = NSStackView(views: [cancel, done])
        buttons.spacing = 8
        let column = NSStackView(views: [heightLabel, status] + (notice.map { [$0] } ?? []) + [preview, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.edgeInsets = NSEdgeInsets(top: 12 + m, left: 12 + m, bottom: 12 + m, right: 12 + m)
        column.translatesAutoresizingMaskIntoConstraints = false
        // The preview gives way first when the panel is short.
        preview.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
            preview.widthAnchor.constraint(equalToConstant: ScrollHUD.sideWidth - 24),
        ])
        if let notice {
            notice.widthAnchor.constraint(equalToConstant: ScrollHUD.sideWidth - 24).isActive = true
            // Allowed while the capture runs: the notice says the next capture will scroll.
            if let help, !help.isTrusted() {
                trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, help.isTrusted() else { return }
                        self.notice?.granted = true
                        self.trustTimer?.invalidate()
                        self.trustTimer = nil
                    }
                }
            }
        }
        update(height: 0, strip: nil, direction: .down)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(height: Int, strip: CGImage?, direction: ScrollDirection) {
        heightLabel.text = height > 0 ? "\(height.formatted()) px" : "Starting…"
        if let strip { preview.add(strip, atTop: direction == .up) }
    }

    func close() {
        trustTimer?.invalidate()
        trustTimer = nil
        preview.clear()
    }
}

/// "Autoscroll needs Accessibility" and Open Settings, in a quiet well under the hint: why Inlay
/// isn't scrolling, every time it falls back to manual scrolling, and the way to let it. Once
/// allowed, it says the next capture scrolls by itself.
@MainActor
final class AccessibilityNotice: NSView {
    let title = SLLabel("Autoscroll needs Accessibility", style: .small)
    let open = SLButton(title: "Open Settings")
    private let icon = NSImageView()

    /// Accessibility was allowed while the capture ran.
    var granted = false {
        didSet {
            guard granted != oldValue else { return }
            title.text = granted ? "Accessibility is on. The next capture scrolls by itself." : "Autoscroll needs Accessibility"
            title.color = granted ? SLTheme.info : SLTheme.label
            open.isHidden = granted
            icon.image = Self.iconImage(granted: granted)
            NSAccessibility.post(element: title, notification: .announcementRequested,
                                 userInfo: [.announcement: title.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    init(help: ScrollAccessibilityHelp) {
        super.init(frame: CGRect(x: 0, y: 0, width: ScrollHUD.sideWidth - 24, height: 64))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        title.color = SLTheme.label
        title.maxWidth = ScrollHUD.sideWidth - 24 - 16 - 22
        open.onPress = { help.openSettings() }
        open.toolTip = "Open Privacy & Security ▸ Accessibility in System Settings, then turn on Inlay"
        icon.image = Self.iconImage(granted: false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        let line = NSStackView(views: [icon, title])
        line.alignment = .top
        line.spacing = 6
        let stack = NSStackView(views: [line, open])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Autoscroll needs Accessibility")
        updateWell()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() { updateWell() }

    private func updateWell() { layer?.backgroundColor = SLTheme.cgColor(SLTheme.controlFill, in: self) }

    private static func iconImage(granted: Bool) -> NSImage {
        (granted ? SLIcon.statusSuccess : SLIcon.statusInfo).image(pointSize: 16, color: SLTheme.accent)
    }
}

/// The capture so far, small: each new strip downsampled to the panel's width.
@MainActor
fileprivate final class PreviewStack: NSView {
    private var thumbs: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        updateWell()
    }

    override func viewDidChangeEffectiveAppearance() { updateWell() }

    private func updateWell() {
        layer?.backgroundColor = SLTheme.cgColor(SLTheme.controlFill, in: self)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 200) }

    func add(_ strip: CGImage, atTop: Bool) {
        let w = ScrollHUD.sideWidth - 24
        let h = max(1, w * CGFloat(strip.height) / CGFloat(max(strip.width, 1)))
        let scale = window?.backingScaleFactor ?? 2
        guard let small = downsample(strip, width: Int(w * scale), height: Int(h * scale)) else { return }
        let l = CALayer()
        l.contents = small
        l.frame = CGRect(x: 0, y: 0, width: w, height: h)
        l.actions = ["position": NSNull(), "bounds": NSNull()]
        if atTop { thumbs.insert(l, at: 0) } else { thumbs.append(l) }
        layer?.addSublayer(l)
        relayout(followTop: atTop)
    }

    func clear() {
        thumbs.forEach { $0.removeFromSuperlayer() }
        thumbs = []
    }

    /// Stacks the thumbnails top to bottom and keeps the newest end in view.
    private func relayout(followTop: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let total = thumbs.reduce(0) { $0 + $1.bounds.height }
        // y-up view: the first thumbnail is at the top.
        var y = followTop ? bounds.height : max(bounds.height, total)
        for t in thumbs {
            y -= t.bounds.height
            t.frame.origin = CGPoint(x: 0, y: y - (followTop ? 0 : max(0, total - bounds.height)))
        }
        CATransaction.commit()
    }

    private func downsample(_ img: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

/// The side panel's surface: the toast's floating surface (in the system's appearance), drawn by a
/// layer of its own behind the card's controls, `shadowMargin` in from the panel's edges.
@MainActor
class SurfaceCard: NSView {
    static let shadowMargin: CGFloat = 20
    private let back = SurfaceBack()

    override init(frame: NSRect) {
        super.init(frame: frame)
        back.autoresizingMask = [.width, .height]
        addSubview(back)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        back.frame = bounds
    }

    func appear() { back.surface.appear(motion: !SLCaptureSurface.reduceMotion) }
}

@MainActor
private final class SurfaceBack: NSView {
    let surface = SLCaptureSurfaceLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(surface.layer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        surface.setFrame(bounds.insetBy(dx: SurfaceCard.shadowMargin, dy: SurfaceCard.shadowMargin))
        restyle()
    }

    override func viewDidChangeEffectiveAppearance() { restyle() }
    override func viewDidChangeBackingProperties() { restyle() }

    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.apply(dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, scale: window?.backingScaleFactor ?? 2)
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A 2 pt dashed outline in the accent just outside the captured region.
private final class DashedFrame: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        SLTheme.accentOnImage.setStroke()
        path.stroke()
    }
}
