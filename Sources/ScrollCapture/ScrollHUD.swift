import AppKit
import SnaplineUI

/// What a scrolling capture shows: a dashed frame just outside the region (click-through,
/// never in the frames) and a side panel with a live preview, the height so far, and
/// Done / Cancel. Neither panel takes focus from the page being scrolled.
@MainActor
final class ScrollHUD {
    private let frame: NSPanel
    private let side: NSPanel
    private let status = SLLabel("", style: .small)
    private let heightLabel = SLLabel("", style: .title)
    private let preview = PreviewStack()
    static let sideWidth: CGFloat = 180

    /// `region` in global AppKit points.
    init(region: CGRect, manual: Bool, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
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
        let x = region.maxX + 12 + Self.sideWidth <= vf.maxX ? region.maxX + 12 : max(vf.minX, region.minX - 12 - Self.sideWidth)
        let y = min(max(region.maxY - h, vf.minY), vf.maxY - h)
        side = NSPanel(contentRect: CGRect(x: x, y: y, width: Self.sideWidth, height: h), styleMask: [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
        side.isOpaque = false
        side.backgroundColor = .clear
        side.level = .statusBar
        side.hasShadow = true
        side.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = SLTheme.cardBackground.cgColor
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 1
        card.layer?.borderColor = SLTheme.cardBorder.cgColor
        status.text = manual ? "Scroll the page, then click Done" : "Scrolling… Esc to cancel"
        status.color = SLTheme.hudText.withAlphaComponent(0.8)
        status.maxWidth = Self.sideWidth - 24
        heightLabel.color = SLTheme.hudText
        let done = SLButton(title: "Done", style: .primary)
        done.onPress = onDone
        let cancel = SLButton(title: "Cancel")
        cancel.onPress = onCancel
        let buttons = NSStackView(views: [cancel, done])
        buttons.spacing = 8
        let column = NSStackView(views: [heightLabel, status, preview, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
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
    }

    var windowNumbers: [Int] { [frame.windowNumber, side.windowNumber] }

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
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.25).cgColor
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

/// A 2 pt dashed accent outline just outside the captured region.
private final class DashedFrame: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        SLTheme.accent.setStroke()
        path.stroke()
    }
}
