import AppKit
import AVFoundation
import SnaplineUI

/// The card a finished recording leaves at the bottom right of the screen, made like the
/// screenshot card (`ThumbnailPanel`): the same width, charcoal surface, well, corners and button
/// row. The well shows the first frame and the length; a click plays it in place (another click
/// pauses), and it can be dragged out as a file. Below: Copy (the file), Save, Trim and Export,
/// and Show in Finder. It never takes focus. One card at a time; a new recording replaces it.
@MainActor
public final class RecordingResultCard {
    public struct Actions {
        public var copy: @MainActor () -> Void
        public var save: @MainActor () -> Void
        public var trim: @MainActor () -> Void
        public var reveal: @MainActor () -> Void
        /// The card went away (closed, or replaced).
        public var closed: @MainActor () -> Void
        public init(copy: @escaping @MainActor () -> Void, save: @escaping @MainActor () -> Void, trim: @escaping @MainActor () -> Void,
                    reveal: @escaping @MainActor () -> Void, closed: @escaping @MainActor () -> Void = {}) {
            self.copy = copy
            self.save = save
            self.trim = trim
            self.reveal = reveal
            self.closed = closed
        }
    }

    // The screenshot card's metrics (`ThumbnailView`).
    static let width: CGFloat = 202
    static let inset: CGFloat = 8
    static let buttonRow: CGFloat = 54
    static let radius: CGFloat = 12
    static let wellRadius: CGFloat = 6
    static let minWellHeight: CGFloat = 72
    static let maxWellHeight: CGFloat = 160
    static let buttonPitch: CGFloat = 32
    static let buttonSide: CGFloat = 26
    static let margin: CGFloat = 24
    static let cornerInset: CGFloat = 24

    private static var current: RecordingResultCard?
    public static var isShowing: Bool { current != nil }
    /// The card on screen (for snapshots and tests).
    public static var windowForSelfTest: NSWindow? { current?.panel }
    public static var viewForSelfTest: NSView? { current?.view }
    #if SNAPLINE_SELFTEST
    /// Self-test: the card as the pointer over it shows it.
    public static func hoverForSelfTest(_ on: Bool) { current?.view.setHovered(on) }
    #endif

    let panel: CardWindow
    let view: CardView
    private let actions: Actions
    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var endObserver: NSObjectProtocol?

    static func cardSize(video: CGSize) -> CGSize {
        let wellW = width - inset * 2
        let wellH = min(maxWellHeight, max(minWellHeight, (wellW * video.height / max(video.width, 1)).rounded()))
        return CGSize(width: width, height: inset + wellH + buttonRow)
    }

    /// Shows the card for the recording at `video`, replacing any card already up.
    public static func show(video: URL, poster: CGImage?, duration: Double, pixelSize: CGSize, on screen: NSScreen?,
                            actions: Actions, appearance: NSAppearance? = nil) {
        dismiss(animated: false)
        let card = RecordingResultCard(video: video, poster: poster, duration: duration, pixelSize: pixelSize, actions: actions)
        current = card
        let size = cardSize(video: pixelSize)
        let vf = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let home = CGRect(x: vf.maxX - cornerInset - size.width, y: vf.minY + cornerInset, width: size.width, height: size.height)
        card.panel.appearance = appearance
        card.panel.setFrame(home.insetBy(dx: -margin, dy: -margin), display: false)
        card.view.layoutCard(size: size)
        card.panel.orderFrontRegardless()
        card.view.appear(motion: !SLFloatingSurface.reduceMotion())
    }

    /// Takes the card away; nothing of it keeps running.
    public static func dismiss(animated: Bool = true) {
        guard let card = current else { return }
        current = nil
        card.stopPlaying()
        let closed = card.actions.closed
        if animated {
            card.view.disappear(motion: !SLFloatingSurface.reduceMotion()) { [panel = card.panel] in panel.orderOut(nil) }
        } else {
            card.panel.orderOut(nil)
        }
        closed()
    }

    private init(video: URL, poster: CGImage?, duration: Double, pixelSize: CGSize, actions: Actions) {
        self.actions = actions
        panel = CardWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        view = CardView(video: video, poster: poster, duration: duration)
        panel.contentView = view
        view.onAction = { [weak self] action in self?.perform(action) }
    }

    private func perform(_ action: CardView.Action) {
        switch action {
        case .copy: actions.copy()
        case .save: actions.save()
        case .trim:
            stopPlaying()
            actions.trim()
        case .reveal: actions.reveal()
        case .close: Self.dismiss()
        case .togglePlay: togglePlay()
        case .draggedOut: Self.dismiss()
        }
    }

    // MARK: Playing in the well

    private func togglePlay() {
        if let player {
            if player.timeControlStatus == .playing { player.pause() } else { player.play() }
            view.setPlaying(player.timeControlStatus != .paused || player.rate > 0)
            return
        }
        let p = AVPlayer(url: view.video)
        let l = AVPlayerLayer(player: p)
        l.videoGravity = .resizeAspect
        view.showPlayer(l)
        player = p
        playerLayer = l
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopPlaying() }
        }
        p.play()
        view.setPlaying(true)
    }

    /// Back to the first frame; the player is let go.
    private func stopPlaying() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        view.setPlaying(false)
    }
}

/// Never key: a key card would take typing meant for the app underneath.
final class CardWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The card: the surface on a stage, the well with the first frame and the length, the hover
/// marks (Play, Close), and the button row.
final class CardView: NSView, NSDraggingSource {
    enum Action { case copy, save, trim, reveal, close, togglePlay, draggedOut }

    let video: URL
    private let surface = SLFloatingSurface(cornerRadius: RecordingResultCard.radius, palette: .card)
    private let well = CALayer()
    private let poster = CALayer()
    private let lengthBadge = CATextLayer()
    private let lengthBack = CALayer()
    private let playDisc = CAShapeLayer()
    private let playMark = CAShapeLayer()
    private let shade = CALayer()
    private var buttons: [RecordingButton] = []
    private let closeBadge = RecordingButton(.kit(.close), label: "Close", side: 18, iconSide: 10)
    private var wellRect = CGRect.zero
    private(set) var cardFrame = CGRect.zero
    private var hovered = false
    private var playing = false
    private var downAt: NSPoint?
    var onAction: ((Action) -> Void)?

    init(video: URL, poster image: CGImage?, duration: Double) {
        self.video = video
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(surface.stage)
        well.masksToBounds = true
        well.cornerRadius = RecordingResultCard.wellRadius
        well.cornerCurve = .continuous
        well.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.3).cgColor   // the screenshot card's well
        poster.contents = image
        poster.contentsGravity = .resizeAspect
        poster.minificationFilter = .trilinear
        shade.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28).cgColor
        shade.opacity = 0
        lengthBack.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6).cgColor
        lengthBack.cornerCurve = .continuous
        lengthBadge.string = RecordingTimeline.clock(duration.rounded())
        lengthBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        lengthBadge.fontSize = 10.5
        lengthBadge.alignmentMode = .center
        lengthBadge.foregroundColor = SLTheme.hudText.cgColor
        playDisc.fillColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55).cgColor
        playDisc.strokeColor = SLTheme.cream(0.25).cgColor
        playDisc.lineWidth = 0.5
        playMark.fillColor = SLTheme.hudText.cgColor
        for l in [playDisc, playMark] { l.opacity = 0 }
        for l in [poster, shade, lengthBack, lengthBadge, playDisc, playMark] { well.addSublayer(l) }
        surface.content.addSublayer(well)

        let defs: [(RecordingButton.Icon, String, Action)] = [(.kit(.copy), "Copy", .copy), (.kit(.save), "Save", .save),
                                                               (.glyph(.trim), "Trim and Export", .trim), (.glyph(.reveal), "Show in Finder", .reveal)]
        for (icon, label, action) in defs {
            let b = RecordingButton(icon, label: label, side: RecordingResultCard.buttonSide, iconSide: 18)
            b.tint = SLTheme.hudText
            b.hoverFill = SLTheme.cream(0.12)
            b.pressFill = SLTheme.cream(0.22)
            b.onPress = { [weak self] in self?.onAction?(action) }
            addSubview(b)
            buttons.append(b)
        }
        closeBadge.tint = SLTheme.hudText
        closeBadge.cornerRadius = 9
        closeBadge.wantsLayer = true
        closeBadge.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6).cgColor
        closeBadge.layer?.cornerRadius = 9
        closeBadge.layer?.borderWidth = 0.5
        closeBadge.layer?.borderColor = SLTheme.cream(0.25).cgColor
        closeBadge.alphaValue = 0
        closeBadge.onPress = { [weak self] in self?.onAction?(.close) }
        addSubview(closeBadge)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Recording, \(lengthBadge.string as? String ?? "")")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    func layoutCard(size: CGSize) {
        let m = RecordingResultCard.margin
        cardFrame = CGRect(x: m, y: m, width: size.width, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.setFrame(cardFrame, in: bounds, morphingFrom: nil)
        surface.applyColors(for: self, shadowsFor: NSApp?.effectiveAppearance)
        let inset = RecordingResultCard.inset
        wellRect = CGRect(x: inset, y: RecordingResultCard.buttonRow, width: size.width - 2 * inset, height: size.height - RecordingResultCard.buttonRow - inset)
        well.frame = wellRect
        let local = CGRect(origin: .zero, size: wellRect.size)
        poster.frame = local
        shade.frame = local
        // The length sits in the well's bottom right, as far from both edges.
        let text = (lengthBadge.string as? String) ?? ""
        let textW = ceil((text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)]).width)
        let badge = CGRect(x: local.maxX - 6 - (textW + 10), y: 6, width: textW + 10, height: 16)
        lengthBack.frame = badge
        lengthBack.cornerRadius = badge.height / 2
        lengthBadge.frame = badge.offsetBy(dx: 0, dy: -1.5)
        let disc = CGRect(x: local.midX - 18, y: local.midY - 18, width: 36, height: 36)
        playDisc.frame = disc
        playDisc.path = CGPath(ellipseIn: CGRect(origin: .zero, size: disc.size), transform: nil)
        playMark.frame = disc
        playMark.path = RecordingGlyph.play.path(in: CGRect(x: 10.5, y: 9.5, width: 17, height: 17))
        for l in [lengthBadge, playMark, playDisc] as [CALayer] { l.contentsScale = scale }
        CATransaction.commit()
        let pitch = RecordingResultCard.buttonPitch, side = RecordingResultCard.buttonSide
        var x = cardFrame.minX + ((size.width - pitch * CGFloat(buttons.count - 1) - side) / 2).rounded()
        for b in buttons {
            b.frame = CGRect(x: x, y: cardFrame.minY + ((RecordingResultCard.buttonRow - side) / 2).rounded(), width: side, height: side)
            x += pitch
        }
        closeBadge.frame = CGRect(x: cardFrame.minX + inset + 5, y: cardFrame.maxY - inset - 5 - 18, width: 18, height: 18)
        trackingAreas.forEach(removeTrackingArea)
        var opts: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        let inside = window.map { cardFrame.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        if inside { opts.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: cardFrame, options: opts, owner: self, userInfo: nil))
        if inside { setHovered(true) }
    }

    func appear(motion: Bool) { surface.appear(motion: motion) }
    func disappear(motion: Bool, done: @escaping @MainActor () -> Void) { surface.disappear(motion: motion, done: done) }

    func showPlayer(_ l: AVPlayerLayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.frame = poster.frame
        well.insertSublayer(l, above: poster)
        CATransaction.commit()
    }

    func setPlaying(_ on: Bool) {
        playing = on
        updateHoverMarks()
    }

    /// The pointer over the card: Close shows, and the well dims under a Play mark (hidden while it plays).
    func setHovered(_ on: Bool) {
        hovered = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeBadge.animator().alphaValue = on ? 1 : 0
        }
        updateHoverMarks()
    }

    private func updateHoverMarks() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        let show: Float = hovered && !playing ? 1 : 0
        playDisc.opacity = show
        playMark.opacity = show
        shade.opacity = show
        lengthBack.opacity = playing ? 0 : 1
        lengthBadge.opacity = playing ? 0 : 1
        CATransaction.commit()
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var wellOnCard: CGRect { wellRect.offsetBy(dx: cardFrame.minX, dy: cardFrame.minY) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        cardFrame.contains(convert(point, from: superview)) ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        downAt = wellOnCard.contains(p) ? p : nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        downAt = nil
        // The file itself, as Finder and other apps take a dragged file.
        let item = NSDraggingItem(pasteboardWriter: video as NSURL)
        let image = NSImage(size: wellOnCard.size)
        if let cg = poster.contents { image.addRepresentation(NSBitmapImageRep(cgImage: cg as! CGImage)) }
        item.setDraggingFrame(wellOnCard, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil }
        guard downAt != nil else { return }
        onAction?(.togglePlay)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onAction?(.draggedOut) }
    }

    override func viewDidChangeEffectiveAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.applyColors(for: self, shadowsFor: NSApp?.effectiveAppearance)
        CATransaction.commit()
    }
}
