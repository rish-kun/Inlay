import AppKit
import SnaplineUI

/// What a scrolling capture shows: a dashed frame just outside the region (click-through,
/// never in the frames) and a side panel with a live preview, the height so far, a hint, and
/// Stop (Done when the user scrolls) / Cancel. Neither panel takes focus from the page being scrolled.
@MainActor
final class ScrollHUD {
    private let frame: NSPanel
    private let side: NSPanel
    private let status = SLLabel("", style: .small)
    private let heightLabel = SLLabel("", style: .title)
    private let preview = PreviewStack()
    static let sideWidth: CGFloat = 180

    /// `region` in global AppKit points.
    init(region: CGRect, manual: Bool, status text: String, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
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
        let h = min(max(region.height, 220), 420)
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

        let card = SurfaceCard()
        status.text = text
        status.color = SLTheme.info
        status.maxWidth = Self.sideWidth - 24
        heightLabel.color = SLTheme.label
        let done = SLButton(title: manual ? "Done" : "Stop", style: .primary)
        done.onPress = onDone
        let cancel = SLButton(title: "Cancel")
        cancel.onPress = onCancel
        let buttons = NSStackView(views: [cancel, done])
        buttons.spacing = 8
        let column = NSStackView(views: [heightLabel, status, preview, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.edgeInsets = NSEdgeInsets(top: 12 + m, left: 12 + m, bottom: 12 + m, right: 12 + m)
        column.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor), column.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            column.topAnchor.constraint(equalTo: card.topAnchor), column.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            preview.widthAnchor.constraint(equalToConstant: Self.sideWidth - 24),
        ])
        side.contentView = card
        update(height: 0, strip: nil, direction: .down)
        frame.orderFrontRegardless()
        side.orderFrontRegardless()
        card.appear()
    }

    var windowNumbers: [Int] { [frame.windowNumber, side.windowNumber] }

    func setStatus(_ text: String) { status.text = text }

    func update(height: Int, strip: CGImage?, direction: ScrollDirection) {
        heightLabel.text = height > 0 ? "\(height.formatted()) px" : "Starting…"
        if let strip { preview.add(strip, atTop: direction == .up) }
    }

    func close() {
        frame.orderOut(nil)
        side.orderOut(nil)
        preview.clear()
    }
}

/// The capture so far, small: each new strip downsampled to the panel's width.
@MainActor
private final class PreviewStack: NSView {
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

/// The side panel's card: the toast's floating surface (in the system's appearance), drawn by a
/// layer of its own behind the card's controls, `shadowMargin` in from the panel's edges.
@MainActor
private final class SurfaceCard: NSView {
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
