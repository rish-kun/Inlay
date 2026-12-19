import AppKit
import Imaging
import SnaplineUI

/// When the post-capture thumbnail goes away.
public enum ThumbnailHide: String, Sendable, CaseIterable {
    /// On a click anywhere outside the thumbnail.
    case auto
    /// Only via its close button.
    case manual
}

public struct ThumbnailActions {
    public var edit: @MainActor () -> Void
    public var copy: @MainActor () -> Void
    public var save: @MainActor () -> Void
    /// Recognize Text/QR in the capture.
    public var ocr: @MainActor () -> Void
    public var pin: @MainActor () -> Void
    /// The capture was dragged out of the card (as a file).
    public var dragOut: @MainActor () -> Void
    /// What a drag-out drops instead of the capture: the capture redacted first (Settings ▸
    /// Privacy), or nil from the task when it couldn't be checked. Nil: the capture as it is.
    public var dragContent: (@MainActor () -> Task<CGImage?, Never>)?
    /// Releases this card’s interest in the reading on every permanent removal.
    public var cancel: @MainActor () -> Void = {}
    public var close: @MainActor () -> Void
    public init(edit: @escaping @MainActor () -> Void, copy: @escaping @MainActor () -> Void,
                save: @escaping @MainActor () -> Void, ocr: @escaping @MainActor () -> Void = {},
                pin: @escaping @MainActor () -> Void = {}, dragOut: @escaping @MainActor () -> Void = {},
                close: @escaping @MainActor () -> Void) {
        self.edit = edit
        self.copy = copy
        self.save = save
        self.ocr = ocr
        self.pin = pin
        self.dragOut = dragOut
        self.close = close
    }
}

/// Grabs a key system-wide and lets it go again, without key focus. AppShell backs it with
/// Carbon hot keys (no permission needed); without one the card works by pointer alone.
public struct ThumbnailKeyGrab {
    /// Returns an id for `release`, or nil when another app holds the key.
    public var grab: @MainActor (_ keyCode: UInt32, _ action: @escaping @MainActor () -> Void) -> UInt32?
    public var release: @MainActor (_ id: UInt32) -> Void
    public init(grab: @escaping @MainActor (UInt32, @escaping @MainActor () -> Void) -> UInt32?,
                release: @escaping @MainActor (UInt32) -> Void) {
        self.grab = grab
        self.release = release
    }
}

/// Borderless, non-activating and never key. The window server sends every keystroke to the key
/// window, so a key card would swallow typing meant for the app underneath, and nothing short of
/// posting synthetic events can hand a keystroke on. Return and Esc reach the card as hot keys.
private final class ThumbnailWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// The rest of a double or triple click is dropped: the first click already acted (opened the
    /// editor, closed the card), and the next card of the stack has slid in under the pointer.
    private var droppingClick = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.clickCount > 1:
            droppingClick = true
            return
        case .leftMouseDown:
            droppingClick = false
        case .leftMouseDragged where droppingClick:
            return
        case .leftMouseUp where droppingClick:
            droppingClick = false
            return
        default:
            break
        }
        super.sendEvent(event)
    }
}

/// Shrinks a capture into the card's preview on a background queue.
private final class PreviewJob: @unchecked Sendable {
    private var result: CGImage?
    private let done = DispatchSemaphore(value: 0)

    init(_ image: CGImage, pixels: CGRect, fit: CGSize) {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let whole = pixels.size == CGSize(width: image.width, height: image.height)
            let source = whole ? image : ImageCopy.region(image, pixelRect: pixels) ?? image
            result = ImageCopy.downscaled(source, toFit: fit)
            done.signal()
        }
    }

    /// The preview, once it's ready.
    func wait() -> CGImage {
        done.wait()
        return result!
    }
}

/// A card window's content: the card on an `SLFloatingSurface` whose two shadows fall in the
/// window's margin around it. The card's motion (springing in, stepping back into the stack,
/// leaving) transforms the whole content, shadows and all, so they never come apart. It sits in a
/// plain container (the window's content view), pinned to the edge away from the front card, so a
/// card tucked behind a shorter one is cut off by its window's edge: a layer mask with the stack's
/// transform drew the card shifted.
@MainActor
final class ThumbnailHost: NSView {
    /// Room for the shadows (the window is the card plus this on every side).
    static let margin: CGFloat = 24
    let surface = SLFloatingSurface(cornerRadius: ThumbnailView.radius, palette: .card)
    /// The pointer entered or left the strip past the card's far edge, where older cards peek out.
    var onPeekHover: ((Bool) -> Void)?
    /// A click in that strip.
    var onPeekPress: (() -> Void)?
    private var peekArea: NSTrackingArea?
    private(set) weak var card: ThumbnailView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(surface.stage)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The card, in this view.
    var cardRect: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    func attach(_ view: ThumbnailView) {
        card?.removeFromSuperview()
        card = view
        view.setFrameOrigin(NSPoint(x: Self.margin, y: Self.margin))
        addSubview(view)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = CATransform3DIdentity
        surface.setFrame(cardRect, in: bounds, morphingFrom: nil)
        surface.applyColors(for: view, shadowsFor: NSApp?.effectiveAppearance)
        CATransaction.commit()
    }

    func detach() {
        card?.removeFromSuperview()
        card = nil
        setPeekZone(nil)
        layer?.removeAllAnimations()
        layer?.sublayerTransform = CATransform3DIdentity
    }

    /// Watches the margin past the card's top (`.up`) or bottom edge for the pointer; nil: none.
    func setPeekZone(_ direction: ThumbnailStackLayout.Direction?) {
        if let peekArea { removeTrackingArea(peekArea) }
        peekArea = nil
        guard let direction else { return }
        let c = cardRect
        let zone = direction == .up ? CGRect(x: c.minX, y: c.maxY, width: c.width, height: bounds.maxY - c.maxY)
                                    : CGRect(x: c.minX, y: 0, width: c.width, height: c.minY)
        let area = NSTrackingArea(rect: zone, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        peekArea = area
    }

    override func mouseEntered(with event: NSEvent) { onPeekHover?(true) }
    override func mouseExited(with event: NSEvent) { onPeekHover?(false) }
    override func mouseDown(with event: NSEvent) { onPeekPress?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A transform that scales by `scale` about `pivot` (this view's coordinates) and then moves by `offset`.
    func transform(scale: CGFloat, about pivot: CGPoint, offset: CGVector = .zero) -> CATransform3D {
        // sublayerTransform works about the layer's anchor point.
        let a = layer?.anchorPoint ?? .zero
        let p = CGPoint(x: pivot.x - a.x * bounds.width, y: pivot.y - a.y * bounds.height)
        let t = CATransform3DScale(CATransform3DMakeTranslation(p.x + offset.dx, p.y + offset.dy, 0), scale, scale, 1)
        return CATransform3DTranslate(t, -p.x, -p.y, 0)
    }

    /// Only the card takes the pointer, and the strip where older cards peek out (a click there
    /// fans the stack out); the rest of the shadow's margin doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if cardRect.contains(p) { return super.hitTest(point) }
        return peekArea.map { $0.rect.contains(p) } == true ? self : nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard let card else { return }
        surface.applyColors(for: card, shadowsFor: NSApp?.effectiveAppearance)
    }
}

/// The floating post-capture card: click, long-press or Return to edit, Esc to close, drag the
/// image out, swipe it away, or use its buttons. `ThumbnailKeyClaim` decides when Return and Esc
/// are the card's. Captures taken while cards are up stack in one place, newest in front (see
/// `ThumbnailStackLayout`); each card works on its own.
@MainActor
public final class ThumbnailPanel {
    private typealias Watch = ThumbnailKeyClaim.Watch
    private typealias Layout = ThumbnailStackLayout
    /// The cards on screen, oldest first; the last is in front.
    private static var cards: [ThumbnailPanel] = []
    /// Cards on their way out (fading or flying off), finished at once if a capture starts.
    private static var leaving: [ThumbnailPanel] = []
    /// A window built ahead of time for the next card: creating one on mouse-up cost up to 30 ms.
    private static var spare: ThumbnailWindow?
    private static var refill: ThumbnailTimer?
    /// The stack is off screen while a capture runs.
    private static var hidden = false
    /// The stack is fanned out into a column.
    private(set) static var expanded = false
    private static var collapseTimer: ThumbnailTimer?
    /// What the pointer is over: cards (by identity) and the front card's peek strip.
    private static var hovering: Set<ObjectIdentifier> = []
    private static let peekKey = ObjectIdentifier(ThumbnailHost.self)
    /// Which way older cards go from the front one, and where the front card sits.
    private static var direction: Layout.Direction = .up
    /// The card holding Return and Esc; only one can.
    private static weak var keyHolder: ThumbnailPanel?

    /// How Return and Esc are grabbed; set once at launch.
    public static var keyGrab: ThumbnailKeyGrab?
    /// Combine…: lays the stack's captures (oldest first) out into one image. Set by the app; while
    /// it's nil a fanned-out stack offers nothing more.
    public static var onCombine: (@MainActor (_ captures: [(image: CGImage, scale: CGFloat)]) -> Void)?
    private static let combineKey = ObjectIdentifier(ThumbnailCombinePill.self)
    /// Compare: a fanned-out pair (older as before, newer as after) in the Compare window. Set by
    /// the app; while it's nil a pair offers Combine only.
    public static var onCompare: (@MainActor (_ pair: (before: (image: CGImage, scale: CGFloat), after: (image: CGImage, scale: CGFloat))) -> Void)?
    private static let compareKey = ObjectIdentifier(ThumbnailCombinePill.Role.self)
    /// The short claim's timer, the long-press, the tooltips and auto-close run on this; tests move it by hand.
    static var clock = ThumbnailClock.system
    /// Whether Inlay has Accessibility access (tests replace it).
    static var accessibilityTrusted: () -> Bool = { AXIsProcessTrusted() }
    /// Runs an action once, just after this run-loop turn's Core Animation commit: an observer
    /// ordered after Core Animation's own (2000000), which nothing else can replace (tests replace it).
    static var afterCommit: (@escaping @MainActor () -> Void) -> Void = { action in
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, false, 2_000_001) { _, _ in
            MainActor.assumeIsolated(action)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
    /// Return, keypad Enter and Esc.
    static let keyCodes: [UInt16] = [36, 76, 53]
    /// How long the pointer may be off the stack before a fanned-out stack folds back.
    static let collapseDelay: Duration = .milliseconds(450)
    static let reflowDuration: CFTimeInterval = 0.3

    private let panel: ThumbnailWindow
    private let host: ThumbnailHost
    private let view: ThumbnailView
    private let actions: ThumbnailActions
    /// The capture itself, for Combine….
    private let image: CGImage
    private let scale: CGFloat
    private let hide: ThumbnailHide
    private var claim: ThumbnailKeyClaim
    /// Hot key ids by key code.
    private var grabbed: [UInt16: UInt32] = [:]
    private var watching: [Watch: Any] = [:]
    /// Monitors cost 10–25 ms, so they're added once the card's first frame is committed.
    private var pendingWatches: Set<Watch> = []
    private var firstFrameOut = false
    private var tornDown = false
    private var timer: ThumbnailTimer?
    /// Where the card itself sits on screen (its window adds `ThumbnailHost.margin` around it).
    private(set) var home: CGRect
    private var countdown: AutoCloseCountdown?
    private var countdownTimer: ThumbnailTimer?
    /// Where the window was when a swipe began.
    private var swipeOrigin: CGPoint?

    /// `anchor`: where the selection ended (global AppKit points); the card appears beside it.
    /// Without one it goes to the bottom right of the screen under the pointer. With `stacks`, the
    /// cards already up stay, behind the new one (the oldest closing past `ThumbnailStackLayout.cap`);
    /// otherwise they close first. `autoClose`: when the card closes by itself.
    public static func show(image: CGImage, scale: CGFloat, anchor: CGPoint? = nil, hide: ThumbnailHide,
                            autoClose: ThumbnailAutoClose = .never, stacks: Bool = false,
                            fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        if !stacks { dismiss() }
        finishLeaving()
        let wasHidden = hidden
        hidden = false
        if wasHidden { cards.forEach { $0.restoreClaim() } }
        cards.last?.send(.demote)
        while cards.count >= Layout.cap { cards.first?.leave(.fade) }
        expanded = false
        let card = ThumbnailPanel(image: image, scale: scale, anchor: anchor, hide: hide, fileName: fileName, actions: actions)
        direction = Layout.direction(front: card.home, visibleFrame: card.visibleFrame)
        cards.append(card)
        card.countdown = autoClose.delay.map { AutoCloseCountdown(total: $0) }
        card.runCountdown()
        guard cards.count > 1 else { return }
        // The older cards step back once the new card's first frame is out; never before it.
        afterCommit {
            guard cards.last === card else { return }
            relayout(animated: !wasHidden)
            if wasHidden { cards.forEach { $0.runCountdown() } }
        }
    }

    public static var isShowing: Bool { !hidden && !cards.isEmpty }
    /// Cards in the stack, hidden or not (for tests).
    static var count: Int { cards.count }

    /// Builds the next card's (empty, hidden) window now, off the capture path.
    public static func prepare() {
        guard spare == nil else { return }
        let first = !warmed
        spare = makeWindow()
        guard first else { return }
        warmed = true
        // The first card built and drawn in a process pays for loading its parts and for the
        // hint's font lookup (measured over 15 ms on the mouse-up → card path). A throwaway card,
        // built and drawn here at launch, pays it instead.
        let warm = ThumbnailView(imageFrame: .zero, size: ThumbnailView.cardSize(forImage: CGSize(width: 4, height: 3)))
        warm.showKeyHint(true, animated: false)
        if let rep = warm.bitmapImageRepForCachingDisplay(in: warm.bounds) { warm.cacheDisplay(in: warm.bounds, to: rep) }
        warm.tearDown()
    }
    private static var warmed = false

    private static func makeWindow() -> ThumbnailWindow {
        let side = ThumbnailView.width + ThumbnailHost.margin * 2
        let w = ThumbnailWindow(contentRect: NSRect(x: 0, y: 0, width: side, height: 200),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false   // the surface draws its own, which moves with the card
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.appearance = NSAppearance(named: .darkAqua)   // the card is always dark; button states follow
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let container = NSView(frame: NSRect(x: 0, y: 0, width: side, height: 200))
        container.wantsLayer = true
        container.addSubview(ThumbnailHost(frame: container.bounds))
        w.contentView = container
        return w
    }

    /// Hands a window back for reuse once its card has gone.
    private static func host(of w: NSWindow) -> ThumbnailHost? { w.contentView?.subviews.first as? ThumbnailHost }

    private static func recycle(_ w: ThumbnailWindow) {
        w.orderOut(nil)
        host(of: w)?.detach()
        // Replaces a reflow or exit still under way (a capture can't wait for a fade), which would
        // otherwise go on moving or fading the window once the next card has it.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            w.animator().setFrame(w.frame, display: false)
            w.animator().alphaValue = 1
        }
        w.ignoresMouseEvents = false
        if spare == nil { spare = w }
    }

    /// The front card (for tests).
    static var currentPanel: ThumbnailPanel? { cards.last }
    /// The front card's content view (for tests).
    static var currentView: ThumbnailView? { cards.last?.view }
    /// The monitors and observers installed right now (for tests).
    var installedWatches: Set<ThumbnailKeyClaim.Watch> { Set(watching.keys) }
    /// Whether Return, Enter and Esc are held right now (for tests).
    var holdsKeys: Bool { !grabbed.isEmpty }
    /// The card's view and window (for tests).
    var cardView: ThumbnailView { view }
    var window: NSWindow { panel }
    /// The cards, oldest first (for tests).
    static var stack: [ThumbnailPanel] { cards }

    #if SNAPLINE_SELFTEST
    /// Self-test: the front card's window.
    public static var windowForSelfTest: NSWindow? { cards.last?.panel }
    /// Self-test: the front card itself on screen (its window adds a margin for the shadow).
    public static var cardFrameForSelfTest: CGRect? { cards.last?.home }
    /// Self-test: the Combine… pill's window, while it shows.
    public static var combinePillWindowForSelfTest: NSWindow? { ThumbnailCombinePill.windowForSelfTest }
    /// Self-test: the Compare pill's window (a fanned-out pair), while it shows.
    public static var comparePillWindowForSelfTest: NSWindow? { ThumbnailCombinePill.compareWindowForSelfTest }
    /// Self-test: every card's window and card rect, oldest first.
    public static var stackForSelfTest: [(window: NSWindow, card: CGRect)] { cards.map { ($0.panel, $0.home) } }
    /// Self-test: the pointer over the front card (its hover overlay and close badge show), or off every card.
    public static func hoverForSelfTest(_ on: Bool = true) {
        if on { currentView?.setHovered(true, animated: false) } else { cards.forEach { $0.view.setHovered(false, animated: false) } }
    }
    /// Self-test: each card's window frame, card rect and transform, oldest first.
    public static var stackDebugForSelfTest: String {
        cards.map { c in
            let t = c.host.layer?.sublayerTransform ?? CATransform3DIdentity
            return "[win=\(c.panel.frame) home=\(c.home) s=\(t.m11) tx=\(t.m41) ty=\(t.m42) host=\(c.host.frame)]"
        }.joined(separator: " ")
    }
    /// Self-test: fans the stack out (or folds it back) as hovering its peeks does.
    public static func expandForSelfTest(_ on: Bool) { expanded = on && cards.count > 1; relayout(animated: false) }
    /// Self-test: the image's pressed state.
    public static func pressForSelfTest(_ on: Bool) { currentView?.setPressed(on) }
    /// Self-test: how many of Return, Enter and Esc the card holds as hot keys right now.
    public static var grabbedKeyCountForSelfTest: Int { cards.last?.grabbed.count ?? 0 }
    /// Self-test: the hot key id the card registered for `keyCode`, to fire it through its handler.
    public static func hotKeyIDForSelfTest(_ keyCode: UInt16) -> UInt32? { cards.last?.grabbed[keyCode] }
    /// Self-test: how many keys the card asks for.
    public static var keyCodeCount: Int { keyCodes.count }
    /// Self-test: whether the ↩ and esc keycaps are showing.
    public static var keyHintShownForSelfTest: Bool { currentView?.isKeyHintShown ?? false }
    /// Self-test: shows the tooltip of button `index` at once.
    public static func showTipForSelfTest(_ index: Int) { currentView?.showTip(index) }
    /// The pointer over button `index` (its hover chip, the close badge), held down when `pressed`.
    public static func hoverButtonForSelfTest(_ index: Int, pressed: Bool = false) { currentView?.hoverButtonForSelfTest(index, pressed: pressed) }
    /// Self-test: the tooltip's window while one shows.
    public static var tipWindowForSelfTest: NSWindow? { currentView?.tipWindow }
    /// Self-test: where the image sits in the card.
    public static var imageFrameForSelfTest: CGRect? { currentView?.imageFrame }
    /// Self-test: the image well, in the card's coordinates.
    public static var wellFrameForSelfTest: CGRect? { currentView.map { ThumbnailView.wellRect(cardSize: $0.bounds.size) } }
    /// Self-test: the preview bitmap's size in pixels.
    public static var previewPixelsForSelfTest: CGSize? { currentView?.previewPixels }
    /// Self-test: the monitors and observers the card has installed.
    public static var installedWatchCountForSelfTest: Int { cards.last?.watching.count ?? 0 }
    /// Self-test: presses button `index` (Edit, Copy, Save, Recognize Text, Pin) as a click would.
    public static func pressButtonForSelfTest(_ index: Int) { currentView?.pressButtonForSelfTest(index) }
    /// Self-test: card actions run so far, to show a stray key ran none.
    public private(set) static var actionsPerformedForSelfTest = 0
    /// Self-test: the pointer into (or out of) the front card's peek strip, as its tracking area reports it.
    public static func peekHoverForSelfTest(_ inside: Bool) { cards.last?.peekHoverChanged(inside) }
    /// Self-test: the pointer onto (or off) card `index` (oldest first), as its tracking area reports it.
    public static func cardHoverForSelfTest(_ index: Int, _ inside: Bool) {
        guard cards.indices.contains(index) else { return }
        let card = cards[index]
        card.view.setHovered(inside, animated: false)
        card.hoverChanged(inside)
    }
    /// Self-test: card `index`'s hover Copy, hover Save and close badge, on screen (hover it first).
    public static func hoverTargetsForSelfTest(_ index: Int) -> [CGRect] {
        guard cards.indices.contains(index), let o = cards[index].view.hoverOverlay else { return [] }
        let w = cards[index].panel
        return [o.copyButton, o.saveButton, cards[index].view.closeBadge].map { w.convertToScreen($0.convert($0.bounds, to: nil)) }
    }
    /// Self-test: whether the stack is fanned out.
    public static var expandedForSelfTest: Bool { expanded }
    /// Self-test: cards on their way out.
    public static var leavingCountForSelfTest: Int { leaving.count }
    #endif

    /// Takes every card away at once, releasing their hot keys and monitors.
    public static func dismiss() {
        finishLeaving()
        let all = cards
        cards = []
        for card in all {
            card.tearDown()
            recycle(card.panel)
        }
        hidden = false
        expanded = false
        hovering = []
        collapseTimer?.cancel()
        collapseTimer = nil
        ThumbnailCombinePill.hide()
    }

    /// Before a capture: every card off the screen at once (so none is in the capture), its hot keys
    /// and monitors released and its countdown paused. `restoreAfterCapture` or the next card brings
    /// them back. Returns whether any was showing.
    @discardableResult
    public static func hideForCapture() -> Bool {
        finishLeaving()
        guard !hidden, !cards.isEmpty else { return false }
        hidden = true
        expanded = false
        hovering = []
        collapseTimer?.cancel()
        ThumbnailCombinePill.hide()
        for card in cards {
            card.pauseCountdown()
            card.send(.tearDown)
            card.view.setHovered(false, animated: false)
            card.view.endPress()
            card.panel.orderOut(nil)
        }
        return true
    }

    /// After a capture that left no new card: the stack back where it was.
    public static func restoreAfterCapture() {
        guard hidden else { return }
        hidden = false
        for card in cards {
            card.restoreClaim()
            card.panel.orderFrontRegardless()
        }
        relayout(animated: false)
        cards.forEach { $0.runCountdown() }
    }

    /// Every card leaves (an outside click on a card that hides automatically).
    private static func dismissAll() {
        for card in cards.reversed() { card.leave(.fade) }
    }

    private static func finishLeaving() {
        for card in leaving { card.finishLeave() }
    }

    /// A card's window, in the stack or on its way out.
    private static func isCardWindow(_ w: NSWindow?) -> Bool {
        guard let w else { return false }
        return cards.contains { $0.panel === w } || leaving.contains { $0.panel === w }
    }

    private var visibleFrame: CGRect {
        (NSScreen.screens.first { $0.frame.intersects(home) } ?? NSScreen.main)?.visibleFrame ?? home.insetBy(dx: -2000, dy: -2000)
    }

    private init(image: CGImage, scale: CGFloat, anchor: CGPoint?, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail init")
        #endif
        self.actions = actions
        self.image = image
        self.scale = scale
        self.hide = hide
        claim = ThumbnailKeyClaim(hide: hide)
        let imageSize = CGSize(width: image.width, height: image.height)
        let size = ThumbnailView.cardSize(forImage: imageSize)
        // The layer only gets the part the well shows, at most about 2x its size; Edit, Copy, Save,
        // Pin and drag-out keep the original. Shrinking it is the slowest step (2–20 ms, with the
        // capture's size), so it runs on another core while the card is built and ordered front.
        let part = ThumbnailView.visiblePart(ofImage: imageSize, inWell: ThumbnailView.wellRect(cardSize: size).size, scale: scale)
        let preview = PreviewJob(image, pixels: part.pixels, fit: CGSize(width: part.frame.width * 2, height: part.frame.height * 2))
        Self.prepare()
        panel = Self.spare!
        Self.spare = nil
        host = Self.host(of: panel)!

        let pointer = NSEvent.mouseLocation
        let point = anchor ?? pointer
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        let origin = anchor.map { ThumbnailPlacement.origin(at: $0, size: size, visibleFrame: vf) }
            ?? ThumbnailPlacement.corner(size: size, visibleFrame: vf)
        let frame = NSRect(origin: origin, size: size)
        home = frame
        // A pointer already resting where the card appears counts as hovering it.
        let pointerInside = NSMouseInRect(pointer, frame, false)

        view = ThumbnailView(imageFrame: part.frame, cropped: part.cropped, size: size, pointerInside: pointerInside, clock: Self.clock)
        view.pixelSize = imageSize
        view.onDragOut = { [weak view] event in
            guard let view else { return }
            actions.dragOut()
            DragOutSession.begin(image: image, fileName: fileName(), from: view, event: event, content: actions.dragContent?())
        }
        view.onAction = { [weak self] action in self?.perform(action) }
        view.onHover = { [weak self] inside in self?.hoverChanged(inside) }
        view.onSwipe = { [weak self] phase in self?.swipe(phase) }
        panel.setFrame(frame.insetBy(dx: -ThumbnailHost.margin, dy: -ThumbnailHost.margin), display: false)
        host.frame = panel.contentView?.bounds ?? host.frame
        host.attach(view)
        host.onPeekHover = { [weak self] inside in self?.peekHoverChanged(inside) }
        // A click on the peeks, or on a card tucked behind the front one, fans the stack out: the
        // cards behind are too little seen to act on, and fanned out each one opens on a click.
        host.onPeekPress = { Self.fanOut() }
        view.onTuckedPress = { Self.fanOut() }
        // No fade: the card is there the moment the selection ends, as in Shottr; it settles into
        // place from a little nearer the screen's edge (`springIn`). It never becomes key, so the
        // app the user was in keeps the keyboard.
        panel.alphaValue = 1
        panel.ignoresMouseEvents = Self.inert
        panel.orderFrontRegardless()
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail ordered front")
        #endif
        send(.show(pointerInside: pointerInside))   // Return and Esc work from the first frame
        if pointerInside { Self.hovering.insert(ObjectIdentifier(self)) }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail keys grabbed")
        #endif
        springIn(visibleFrame: vf)
        // Ordering front doesn't draw: the first frame goes out when this run-loop turn's
        // transaction commits, so the preview set now is in it.
        view.preview = preview.wait()
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail preview in")
        #endif
        // Runs once the transaction holding the card's first frame has gone to the render server.
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.firstFrameDone() } }
        // A completion block set later in this turn would replace that one; this backstop, just
        // after the same commit, puts the monitors and hint in all the same. The later of the two
        // does nothing.
        Self.afterCommit { [weak self] in self?.firstFrameDone() }
    }

    /// The card's first frame is out: shows the hint and adds the monitors held back from it. Only
    /// the first call does anything. Internal for tests, which have no render server commit to wait for.
    func firstFrameDone() {
        guard !firstFrameOut, !tornDown else { return }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("card first frame committed")
        #endif
        firstFrameOut = true
        // The hint comes a frame after the card, keeping the first frame as light as it can be.
        view.showKeyHint(!grabbed.isEmpty, animated: false)
        pendingWatches.forEach(install)
        pendingWatches = []
        if Self.accessibilityTrusted() { send(.accessibilityGranted) }
        view.revealHoverIfStartedInside()
        // The next card's window, built once this one has settled (never on a capture path).
        Self.refill?.cancel()
        Self.refill = Self.clock.after(.milliseconds(700)) { Self.prepare() }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail monitors on")
        #endif
    }

    private func send(_ event: ThumbnailKeyClaim.Event) {
        for action in claim.handle(event) { apply(action) }
    }

    private func apply(_ action: ThumbnailKeyClaim.Action) {
        switch action {
        case .grabKeys:
            grabKeys()
        case .releaseKeys:
            dropKeys()
            Self.handKeysOn()
        case .startTimer(let d):
            timer = Self.clock.after(d) { [weak self] in self?.send(.timeout) }
        case .cancelTimer:
            timer?.cancel()
            timer = nil
        case .watch(let w):
            if firstFrameOut { install(w) } else { pendingWatches.insert(w) }
        case .unwatch(let w):
            pendingWatches.remove(w)
            if let m = watching.removeValue(forKey: w) {
                if w == .appSwitch { NSWorkspace.shared.notificationCenter.removeObserver(m) } else { NSEvent.removeMonitor(m) }
            }
        case .dismiss:
            Self.dismissAll()
        }
    }

    /// Takes Return, Enter and Esc, from another card that holds them if need be.
    private func grabKeys() {
        if let holder = Self.keyHolder, holder !== self { holder.dropKeys() }
        if grabbed.isEmpty, let g = Self.keyGrab {
            for code in Self.keyCodes {
                if let id = g.grab(UInt32(code), { [weak self] in self?.keyPressed(code) }) { grabbed[code] = id }
            }
        }
        if !grabbed.isEmpty { Self.keyHolder = self }
        if firstFrameOut { view.showKeyHint(!grabbed.isEmpty, animated: true) }
    }

    private func dropKeys() {
        grabbed.values.forEach { Self.keyGrab?.release($0) }
        grabbed = [:]
        if Self.keyHolder === self { Self.keyHolder = nil }
        view.showKeyHint(false, animated: true)
    }

    /// Keys let go: the front-most card that still wants them takes them back.
    private static func handKeysOn() {
        guard keyHolder == nil, !hidden else { return }
        cards.reversed().first { $0.claim.wantsKeys && $0.grabbed.isEmpty && !$0.tornDown }?.grabKeys()
    }

    private func install(_ w: Watch) {
        guard watching[w] == nil else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let m: Any?
        switch w {
        case .outsideClicks:
            m = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                MainActor.assumeIsolated { self?.send(.outsideClick) }
            }
        case .ownClicks:
            // Clicks in Inlay's own windows (editor, Settings) never reach a global monitor. A
            // click on any card of the stack, one on its way out included, is no click outside.
            m = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, !Self.isCardWindow(event.window) { self.send(.outsideClick) }
                }
                return event
            }
        case .appSwitch:
            m = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.send(.appSwitch) }
            }
        case .ownTyping:
            m = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, event.window !== self.panel { self.send(.ownKeyDown) }
                }
                return event
            }
        case .otherTyping:
            // Sees nothing without Accessibility access, so it's only added with it. It reads key
            // codes, never characters.
            m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
                guard !plain || ThumbnailView.action(forKey: event.keyCode) == nil else { return }
                MainActor.assumeIsolated { self?.send(.otherAppKeyDown) }
            }
        }
        watching[w] = m
    }

    private func keyPressed(_ code: UInt16) {
        if let action = ThumbnailView.action(forKey: code) { perform(action, byKey: true) }
    }

    private func perform(_ action: ThumbnailView.Action, byKey: Bool = false) {
        #if SNAPLINE_SELFTEST
        Self.actionsPerformedForSelfTest += 1
        #endif
        switch action {
        case .edit: leave(.instant); actions.edit()
        case .copy: actions.copy()
        case .save: actions.save()
        case .ocr: actions.ocr()
        case .pin: leave(.instant); actions.pin()
        case .close:
            // Closed by Esc: the next card takes the keys, so Esc goes on through the stack.
            leave(.fade, handOnKeys: byKey)
            actions.close()
        }
    }

    // MARK: - Hover, the stack's fan, and auto-close

    private func hoverChanged(_ inside: Bool) {
        send(.hover(inside))
        Self.setHovering(ObjectIdentifier(self), inside)
    }

    private func peekHoverChanged(_ inside: Bool) {
        Self.setHovering(Self.peekKey, inside)
        if inside, Self.cards.last === self { Self.fanOut() }
    }

    /// Fans the stack out into a column, every card whole and usable: the pointer on the peeks, or
    /// a click on them (or on a card tucked behind the front one). It folds back once the pointer
    /// has been off the stack for `collapseDelay`.
    private static func fanOut() {
        guard !expanded, !hidden, cards.count > 1 else { return }
        expanded = true
        relayout(animated: true)
        if hovering.isEmpty { foldLater() }
    }

    /// Folds a fanned-out stack back after `collapseDelay`, unless the pointer comes back first.
    private static func foldLater() {
        guard expanded, collapseTimer == nil else { return }
        collapseTimer = clock.after(collapseDelay) {
            collapseTimer = nil
            guard hovering.isEmpty, expanded else { return }
            expanded = false
            relayout(animated: true)
        }
    }

    /// The pointer on or off part of the stack: countdowns pause while it's anywhere on it, and a
    /// fanned-out stack folds back a moment after it has left.
    private static func setHovering(_ id: ObjectIdentifier, _ inside: Bool) {
        let was = !hovering.isEmpty
        if inside { hovering.insert(id) } else { hovering.remove(id) }
        let now = !hovering.isEmpty
        if now {
            collapseTimer?.cancel()
            collapseTimer = nil
        } else {
            foldLater()
        }
        guard was != now else { return }
        for card in cards { if now { card.pauseCountdown() } else { card.runCountdown() } }
    }

    /// Whether the pointer is on the stack (for tests).
    static var isHovered: Bool { !hovering.isEmpty }

    private func runCountdown() {
        guard var c = countdown, !Self.hidden, Self.hovering.isEmpty, countdownTimer == nil, !tornDown else { return }
        let delay = c.resume(at: Self.clock.now)
        countdown = c
        countdownTimer = Self.clock.after(delay) { [weak self] in
            self?.countdownTimer = nil
            self?.leave(.fade)
        }
    }

    private func pauseCountdown() {
        countdownTimer?.cancel()
        countdownTimer = nil
        countdown?.pause(at: Self.clock.now)
    }

    /// The countdown's state (for tests).
    var autoClose: AutoCloseCountdown? { countdown }

    // MARK: - Layout and motion

    private var reduceMotion: Bool { SLFloatingSurface.reduceMotion() }

    /// The card settles into place from a little nearer the closest screen edge, a touch smaller.
    /// Its first frame is already on screen, whole and opaque: the motion never delays it.
    private func springIn(visibleFrame vf: CGRect) {
        guard !reduceMotion, let layer = host.layer else { return }
        let c = CGPoint(x: home.midX, y: home.midY)
        let distances: [(CGFloat, CGVector)] = [(c.x - vf.minX, CGVector(dx: -1, dy: 0)), (vf.maxX - c.x, CGVector(dx: 1, dy: 0)),
                                                (c.y - vf.minY, CGVector(dx: 0, dy: -1)), (vf.maxY - c.y, CGVector(dx: 0, dy: 1))]
        let edge = distances.min { $0.0 < $1.0 }?.1 ?? CGVector(dx: 0, dy: -1)
        let reach: CGFloat = 14
        let rect = host.cardRect
        let start = host.transform(scale: 0.96, about: CGPoint(x: rect.midX, y: rect.midY), offset: CGVector(dx: edge.dx * reach, dy: edge.dy * reach))
        let spring = CASpringAnimation(perceptualDuration: 0.42, bounce: 0.18)
        spring.keyPath = "sublayerTransform"
        spring.fromValue = NSValue(caTransform3D: start)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "springIn")
    }

    /// Puts every card where the stack's state says: the front one at its place, the older ones
    /// behind it (or fanned out), animating there unless `animated` is false or Reduce Motion is on.
    static func relayout(animated: Bool) {
        defer { updateCombine() }
        guard let front = cards.last, !hidden else { return }
        let newestFirst = Array(cards.reversed())
        let sizes = newestFirst.map(\.home.size)
        let vf = front.visibleFrame
        let slots = expanded ? Layout.expanded(sizes: sizes, front: front.home, direction: direction, visibleFrame: vf)
                             : Layout.collapsed(sizes: sizes, front: front.home, direction: direction)
        let animate = animated && !SLFloatingSurface.reduceMotion()
        for (k, card) in newestFirst.enumerated() {
            card.place(slots[k], frontRect: k == 0 || expanded ? nil : front.home, animated: animate)
            card.host.setPeekZone(k == 0 && cards.count > 1 ? direction : nil)
            if k > 0 { card.panel.order(.below, relativeTo: newestFirst[k - 1].panel.windowNumber) }
        }
    }

    /// Shows Combine… beside a fanned-out stack of two or more cards, or takes it away.
    private static func updateCombine() {
        guard let onCombine, expanded, !hidden, cards.count > 1, let front = cards.last else {
            ThumbnailCombinePill.hide()
            return
        }
        let column = cards.reduce(CGRect.null) { $0.union($1.home) }
        let size = ThumbnailCombinePill.size(cards.count)
        let rect = ThumbnailCombinePill.place(size: size, column: column, up: direction == .up, visibleFrame: front.visibleFrame)
        let compareSize = ThumbnailCombinePill.size(2, role: .compare)
        let pair = cards.count == 2 && onCompare != nil
        // A pair gets Compare beside Combine: the two side by side, centred where Combine alone
        // would be, or (beside the column, where there's no width to spare) one above the other.
        var combineRect = rect, compareRect: CGRect?
        if pair {
            let past = rect.minY >= column.maxY || rect.maxY <= column.minY
            if past {
                let total = size.width + ThumbnailCombinePill.gap + compareSize.width
                combineRect.origin.x = (column.midX - total / 2).rounded()
                compareRect = CGRect(x: combineRect.maxX + ThumbnailCombinePill.gap, y: rect.minY, width: compareSize.width, height: compareSize.height)
            } else {
                let dy = (size.height + ThumbnailCombinePill.gap) * (direction == .up ? -1 : 1)
                compareRect = CGRect(x: rect.minX, y: rect.minY + dy, width: compareSize.width, height: compareSize.height)
            }
        }
        ThumbnailCombinePill.update(combineRect, count: cards.count, onPress: {
            let captures = cards.map { (image: $0.image, scale: $0.scale) }
            hovering.remove(combineKey)
            expanded = false
            relayout(animated: true)
            onCombine(captures)
        }, onHover: { inside in setHovering(combineKey, inside) })
        ThumbnailCombinePill.update(compareRect, count: 2, role: .compare, onPress: {
            guard cards.count == 2, let onCompare else { return }
            let pair = (before: (image: cards[0].image, scale: cards[0].scale), after: (image: cards[1].image, scale: cards[1].scale))
            hovering.remove(compareKey)
            expanded = false
            relayout(animated: true)
            onCompare(pair)
        }, onHover: { inside in setHovering(compareKey, inside) })
    }

    /// Moves the card to `slot`. `frontRect`: the front card's rect when this one is tucked behind
    /// it: its window then ends just past the front card's near edge, so the rest of a taller card
    /// is cut away (the card stays pinned to its window's far edge, see `ThumbnailHost`).
    private func place(_ slot: Layout.Slot, frontRect: CGRect?, animated: Bool) {
        guard swipeOrigin == nil, let layer = host.layer, let container = panel.contentView else { return }
        home = slot.frame
        let m = ThumbnailHost.margin
        let up = Self.direction == .up
        var windowFrame = slot.frame.insetBy(dx: -m, dy: -m)
        if let front = frontRect {
            if up {
                let cut = (front.minY + 6).rounded()
                if cut > windowFrame.minY { windowFrame.size.height = windowFrame.maxY - cut; windowFrame.origin.y = cut }
            } else {
                let cut = (front.maxY - 6).rounded()
                if cut < windowFrame.maxY { windowFrame.size.height = cut - windowFrame.minY }
            }
        }
        // Pinned to the far edge: older cards grow up from a card low on the screen, so the cut is at the bottom.
        host.autoresizingMask = up ? [.minYMargin] : [.maxYMargin]
        host.setFrameOrigin(NSPoint(x: 0, y: up ? container.bounds.height - host.frame.height : 0))
        let rect = host.cardRect
        let pivot = CGPoint(x: rect.midX, y: up ? rect.maxY : rect.minY)
        let transform = slot.scale == 1 ? CATransform3DIdentity : host.transform(scale: slot.scale, about: pivot)
        panel.ignoresMouseEvents = slot.alpha == 0 || Self.inert
        view.isTucked = frontRect != nil
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: "springIn")
        layer.sublayerTransform = transform
        if animated { SLFloatingSurface.animate(layer, "sublayerTransform", from: NSValue(caTransform3D: from), Self.reflowDuration) }
        CATransaction.commit()
        // Through the animator even when not animated: that replaces a reflow still under way,
        // which a plain setFrame would leave running (and finishing where it was going).
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? Self.reflowDuration : 0
            ctx.timingFunction = SLFloatingSurface.easeOut
            panel.animator().setFrame(windowFrame, display: false)
            panel.animator().alphaValue = slot.alpha
        }
    }

    #if SNAPLINE_SELFTEST
    /// Self-test: cards ignore the pointer, so the screenshots don't depend on where it is or what it does.
    public static var inertForSelfTest = false
    private static var inert: Bool { inertForSelfTest }
    #else
    private static let inert = false
    #endif

    enum Exit: Equatable {
        /// Gone at once (it opened the editor or a pin, which take its place).
        case instant
        /// Fades out, shrinking a little.
        case fade
        /// Flies off sideways (`direction` -1 or +1) at about `velocity` points a second.
        case fly(direction: CGFloat, velocity: CGFloat)
    }

    /// Takes the card out of the stack now, then off the screen as `exit` says. The cards behind
    /// close up; `handOnKeys`: the new front card gets the short claim (Return and Esc).
    private func leave(_ exit: Exit, handOnKeys: Bool = false) {
        guard let i = Self.cards.firstIndex(where: { $0 === self }) else { return }
        let wasFront = i == Self.cards.count - 1
        let base = home
        Self.cards.remove(at: i)
        Self.hovering.remove(ObjectIdentifier(self))
        if wasFront { Self.hovering.remove(Self.peekKey) }
        tearDown()
        if Self.cards.count < 2 { Self.expanded = false }
        if wasFront, let next = Self.cards.last {
            next.home = Layout.front(size: next.home.size, base: base, direction: Self.direction, visibleFrame: next.visibleFrame)
            if handOnKeys { next.send(.reclaim(pointerInside: NSMouseInRect(NSEvent.mouseLocation, next.home, false))) }
        }
        if Self.hovering.isEmpty {
            Self.cards.forEach { $0.runCountdown() }
            // It went from under the pointer (opened, closed): a fanned-out stack folds back
            // unless the pointer comes onto the card that takes its place.
            Self.foldLater()
        }
        Self.relayout(animated: true)
        // On its way out it takes no clicks: they go to whatever is under it (the card taking its place).
        panel.ignoresMouseEvents = true
        let motion = !reduceMotion
        switch exit {
        case .instant:
            Self.recycle(panel)
        case .fade:
            Self.leaving.append(self)
            if motion, let layer = host.layer {
                let rect = host.cardRect
                let end = host.transform(scale: 0.94, about: CGPoint(x: rect.midX, y: rect.midY), offset: CGVector(dx: 0, dy: -4))
                let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.removeAnimation(forKey: "springIn")
                layer.sublayerTransform = end
                SLFloatingSurface.animate(layer, "sublayerTransform", from: NSValue(caTransform3D: from), SLFloatingSurface.disappearDuration,
                                          SLFloatingSurface.easeIn)
                CATransaction.commit()
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = SLFloatingSurface.disappearDuration
                ctx.timingFunction = SLFloatingSurface.easeIn
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in MainActor.assumeIsolated { self?.finishLeave() } })
        case .fly(let direction, let velocity):
            Self.leaving.append(self)
            let distance = panel.frame.width
            var target = panel.frame
            if motion { target.origin.x += direction * distance }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = motion ? ThumbnailSwipe.flyDuration(distance: distance, velocity: velocity) : SLFloatingSurface.disappearDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: false)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in MainActor.assumeIsolated { self?.finishLeave() } })
        }
    }

    /// The exit animation is done (or a capture can't wait for it): the window goes back for reuse.
    private func finishLeave() {
        guard let i = Self.leaving.firstIndex(where: { $0 === self }) else { return }
        Self.leaving.remove(at: i)
        Self.recycle(panel)
    }

    // MARK: - Swipe

    private func swipe(_ phase: ThumbnailView.SwipePhase) {
        switch phase {
        case .changed(let dx):
            if swipeOrigin == nil { swipeOrigin = panel.frame.origin }
            guard let o = swipeOrigin else { return }
            panel.setFrameOrigin(CGPoint(x: o.x + dx, y: o.y))
            panel.alphaValue = ThumbnailSwipe.alpha(offset: dx, width: home.width)
        case .ended(let dx, let velocity):
            guard let o = swipeOrigin else { return }
            swipeOrigin = nil
            switch ThumbnailSwipe.outcome(offset: dx, velocity: velocity, width: home.width) {
            case .dismiss(let direction):
                // Swiped away is closed, as Esc or ✕ would: the coordinator drops the capture.
                leave(.fly(direction: direction, velocity: velocity))
                actions.close()
            case .restore:
                let back = NSRect(origin: o, size: panel.frame.size)
                guard !reduceMotion else { panel.setFrame(back, display: false); panel.alphaValue = 1; return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = SLFloatingSurface.easeOut
                    panel.animator().setFrame(back, display: false)
                    panel.animator().alphaValue = 1
                }
            }
        }
    }

    // MARK: - Teardown

    /// After a capture: a settled claim (no short claim), as if the card had just been left alone.
    private func restoreClaim() {
        claim = ThumbnailKeyClaim(hide: hide)
        firstFrameOut = true
        send(.resume(pointerInside: false))
    }

    private func tearDown() {
        tornDown = true
        actions.cancel()
        send(.tearDown)   // releases the hot keys, the timer and every monitor
        Self.handKeysOn()
        countdownTimer?.cancel()
        countdownTimer = nil
        view.tearDown()
        host.onPeekHover = nil
        host.onPeekPress = nil
        host.setPeekZone(nil)
    }
}

/// The thumbnail card, as in Shottr: the capture fitted into a rounded well, a row of buttons
/// underneath (Edit, Copy, Save, Recognize Text, Pin) and, while Return and Esc are the card's,
/// "↩ Edit" and "Close esc" legends in a strip between the image and the row. On hover a close
/// badge shows in the top-left corner and `ThumbnailHoverOverlay` over the image (Copy and Save,
/// the pixel size). Dragging its frame sideways, or a two-finger swipe, swipes it away.
@MainActor
final class ThumbnailView: NSView {
    enum Action { case edit, copy, save, ocr, pin, close }
    var onAction: ((Action) -> Void)?
    var onDragOut: ((NSEvent) -> Void)?
    /// The pointer entered (true) or left (false) the card.
    var onHover: ((Bool) -> Void)?
    /// A swipe in progress: how far sideways (points), then where it ended and how fast.
    enum SwipePhase: Equatable { case changed(CGFloat), ended(offset: CGFloat, velocity: CGFloat) }
    var onSwipe: ((SwipePhase) -> Void)?
    /// Tucked behind the front card of a folded stack, only its edge showing: the whole card takes
    /// a click as one (`onTuckedPress`), none of its buttons or the image's press does.
    var isTucked = false
    var onTuckedPress: (() -> Void)?
    /// The capture's size in pixels: the hover overlay's corner, and what VoiceOver says the card is.
    var pixelSize: CGSize = .zero {
        didSet { setAccessibilityLabel("Screenshot preview, \(ThumbnailHoverOverlay.sizeText(pixelSize)) pixels") }
    }
    private var overlay: ThumbnailHoverOverlay?
    private(set) var isHovered = false
    private let startedHovered: Bool
    /// A drag on the card's frame (outside the image): where it began, on screen, and whether it has become a swipe.
    private var frameDrag: (start: CGPoint, swiping: Bool)?
    /// A two-finger swipe's travel so far, and whether it's sideways (a swipe) or not (ignored).
    private var scrollSwipe: (dx: CGFloat, dy: CGFloat, sideways: Bool?)?
    private var velocity = SwipeVelocity()
    private let clock: ThumbnailClock
    private let well = CALayer()
    private let imageLayer = CALayer()
    /// Darkens the image while it's held down.
    private let pressShade = CALayer()
    private var mouseDownEvent: NSEvent?
    private var longPress: ThumbnailTimer?
    private(set) var isPressed = false
    /// Shown while Return, Enter and Esc act on the card: in a strip between the image and the buttons.
    let returnCap = SLKeycap(.icon(.returnKey), caption: "Edit")
    let escCap = SLKeycap(.text("esc"), caption: "Close", captionLeads: true)
    /// The buttons and their tooltips. The card is never key and Inlay usually isn't active,
    /// and AppKit shows tooltips only in the active app, so the card draws its own.
    private var buttons: [(button: SLIconButton, tip: String)] = []
    /// The button whose tooltip is showing.
    private(set) var tipIndex: Int?
    private var tipTimer: ThumbnailTimer?
    /// Until then, a tooltip shows at once: the pointer just left a button whose tooltip showed.
    private var tipWarmUntil: ContinuousClock.Instant?
    /// One small window for every card's tooltips, built on first use. It sits outside the card,
    /// so a tooltip never covers the capture.
    private static var tipPanel: NSPanel?

    // Shottr's card: about 202 pt wide, an 8 pt inset, five buttons spread across it on a 32 pt pitch.
    static let width: CGFloat = 202
    static let inset: CGFloat = 8
    /// The chrome under the well. The icons sit in its middle, 18 pt from the well and from the
    /// card's bottom edge, so the card looks balanced, as Shottr's
    /// does, for most of its life with no hint showing. The hint's keycaps fit in the top of that
    /// space, between the well and the buttons, so the hint never moves or squeezes the row.
    static let buttonRow: CGFloat = 54
    static let buttonY: CGFloat = (buttonRow - buttonSide) / 2
    static let radius: CGFloat = 12
    static let wellRadius: CGFloat = 6
    static let minWellHeight: CGFloat = 72
    static let maxWellHeight: CGFloat = 160
    static let buttonPitch: CGFloat = 32
    static let buttonSide: CGFloat = 26
    static let buttonIconSide: CGFloat = 18
    /// The hint's keycaps sit this far below the well.
    static let hintGap: CGFloat = 2
    /// A wide or tall capture is shown whole (letterboxed) unless that leaves its short side under
    /// this share of the well's; then its start (top or left) is shown at a readable size, and the
    /// well crops the rest.
    static let cropBelow: CGFloat = 1.0 / 3
    /// The thinnest a cropped capture is shown.
    static let minImageSide: CGFloat = 36
    /// How far the fade at a cropped edge reaches into the image.
    static let cropFade: CGFloat = 18
    static let dragThreshold: CGFloat = 4
    /// Held this long without moving, a press opens the editor while still held.
    static let longPressDelay: Duration = .milliseconds(350)
    static let tipDelay: Duration = .milliseconds(600)
    /// How long after a tooltip hides the next button's shows without the pause.
    static let tipWarm: Duration = .milliseconds(300)

    /// Card size for an image: fixed width; the well follows the image's aspect within a sensible range.
    static func cardSize(forImage s: CGSize) -> NSSize {
        let wellW = width - inset * 2
        let wellH = min(maxWellHeight, max(minWellHeight, (wellW * s.height / max(s.width, 1)).rounded()))
        return NSSize(width: width, height: inset + wellH + buttonRow)
    }

    static func wellRect(cardSize: CGSize) -> CGRect {
        CGRect(x: inset, y: buttonRow, width: cardSize.width - inset * 2, height: cardSize.height - buttonRow - inset)
    }

    /// The cropped cue: the image fades into the well over its last `cropFade` points at the cut
    /// edge. A plain gradient over it in the well's own colour, so no mask or offscreen pass.
    static func cropFadeLayer(over imageFrame: CGRect, at edge: CropEdge) -> CAGradientLayer {
        let fade = CAGradientLayer()
        let wellColor = SLTheme.thumbnailBackground.blended(withFraction: 0.3, of: .black) ?? .black
        fade.colors = [wellColor.withAlphaComponent(0.85).cgColor, wellColor.withAlphaComponent(0).cgColor]
        switch edge {
        case .bottom:
            fade.frame = CGRect(x: imageFrame.minX, y: imageFrame.minY, width: imageFrame.width, height: cropFade)
            fade.startPoint = CGPoint(x: 0.5, y: 0)
            fade.endPoint = CGPoint(x: 0.5, y: 1)
        case .right:
            fade.frame = CGRect(x: imageFrame.maxX - cropFade, y: imageFrame.minY, width: cropFade, height: imageFrame.height)
            fade.startPoint = CGPoint(x: 1, y: 0.5)
            fade.endPoint = CGPoint(x: 0, y: 0.5)
        }
        return fade
    }

    /// The image fitted (aspect kept, centred) into `well`; the whole well when it's within a point
    /// of filling it. A capture whose fitted short side would be under `cropBelow` of the well's
    /// shows its start instead, overhanging the well: the top of a tall one as wide as the well, the
    /// left of a wide one as tall as the well. Never wider (or taller) than its own size in points
    /// (`scale` pixels each), never thinner than `minImageSide`.
    static func fittedRect(forImage s: CGSize, in well: CGRect, scale: CGFloat) -> CGRect {
        let sw = max(s.width, 1), sh = max(s.height, 1), scale = max(scale, 1)
        let k = min(well.width / sw, well.height / sh)
        let w = sw * k, h = sh * k
        if well.width - w < 1, well.height - h < 1 { return well }
        if h < well.height * cropBelow {
            let side = min(well.height, max(sh / scale, minImageSide))
            if side > h { return CGRect(x: well.minX, y: well.midY - side / 2, width: sw * side / sh, height: side).integral }
        }
        if w < well.width * cropBelow {
            let side = min(well.width, max(sw / scale, minImageSide)), tall = sh * side / sw
            if side > w { return CGRect(x: well.midX - side / 2, y: well.maxY - tall, width: side, height: tall).integral }
        }
        // Rounded, not `integral`: float noise must not grow a well-wide image past the well.
        let x = (well.midX - w / 2).rounded(), y = (well.midY - h / 2).rounded()
        return CGRect(x: x, y: y, width: (well.midX + w / 2).rounded() - x, height: (well.midY + h / 2).rounded() - y)
    }

    /// The edge where the well cuts a cropped capture off.
    enum CropEdge { case bottom, right }

    /// What a well of `size` shows of an image: `frame`, where the image sits (well coordinates),
    /// and `pixels`, that part of the image (pixels, top-left origin). The whole image unless it's
    /// cropped (see `fittedRect`); then only the part inside the well, so the preview stays small,
    /// and `cropped` names the edge it's cut at.
    static func visiblePart(ofImage s: CGSize, inWell size: CGSize, scale: CGFloat) -> (frame: CGRect, pixels: CGRect, cropped: CropEdge?) {
        let bounds = CGRect(origin: .zero, size: size)
        let shown = fittedRect(forImage: s, in: bounds, scale: scale)
        let frame = shown.intersection(bounds)
        guard frame != shown else { return (shown, CGRect(origin: .zero, size: s), nil) }
        let kx = s.width / shown.width, ky = s.height / shown.height
        let pixels = CGRect(x: (frame.minX - shown.minX) * kx, y: (shown.maxY - frame.maxY) * ky,
                            width: frame.width * kx, height: frame.height * ky)
        return (frame, pixels.integral.intersection(CGRect(origin: .zero, size: s)), shown.height > frame.height ? .bottom : .right)
    }

    /// Where a button's tooltip goes, in screen points: centred on the button just below the card,
    /// as in Shottr, so it never covers the capture; just above the card when the screen ends below
    /// it (a card at a selection that ended near the bottom edge; the corner card leaves room
    /// under itself). Never beside the card, away from the row it labels.
    static func tipOrigin(size: CGSize, button: CGRect, card: CGRect, visibleFrame vf: CGRect) -> CGPoint {
        let gap: CGFloat = 4
        let x = min(max((button.midX - size.width / 2).rounded(), vf.minX + gap), vf.maxX - gap - size.width)
        let below = card.minY - gap - size.height
        return CGPoint(x: x, y: below >= vf.minY ? below : card.maxY + gap)
    }

    /// Return and keypad Enter edit, Esc closes.
    static func action(forKey code: UInt16) -> Action? {
        switch code {
        case 36, 76: .edit
        case 53: .close
        default: nil
        }
    }

    private var wellRect: CGRect { Self.wellRect(cardSize: bounds.size) }

    /// Where the image sits, in the card's coordinates.
    var imageFrame: CGRect { imageLayer.frame.offsetBy(dx: well.frame.minX, dy: well.frame.minY) }
    /// The shrunk capture the well shows.
    var preview: CGImage? {
        didSet { imageLayer.contents = preview }
    }
    /// The preview bitmap's size in pixels.
    var previewPixels: CGSize { CGSize(width: preview?.width ?? 0, height: preview?.height ?? 0) }

    /// `imageFrame`: where `preview` will sit in the well; `cropped`: the edge the well cuts it at, if
    /// any. `pointerInside`: the pointer already rests over the card, so it starts out hovered.
    init(imageFrame: CGRect, cropped: CropEdge? = nil, size: NSSize, pointerInside: Bool = false, clock: ThumbnailClock = .system) {
        self.clock = clock
        startedHovered = pointerInside
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let card = layer!
        card.cornerRadius = Self.radius
        card.cornerCurve = .continuous
        card.masksToBounds = true
        // The fill and the 1-px hairline over it are the card palette's (`SLFloatingSurface.Palette.card`),
        // the hairline drawn here so it stays on top of the card's edge.
        let palette = SLFloatingSurface.Palette.card
        card.backgroundColor = palette.fill.cgColor
        card.borderWidth = 1 / (NSScreen.main?.backingScaleFactor ?? 2)
        card.borderColor = (SLFloatingSurface.increaseContrast() ? SLTheme.cream(0.55) : palette.border).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Screenshot preview")

        let wellFrame = Self.wellRect(cardSize: size)
        well.frame = wellFrame
        well.backgroundColor = SLTheme.thumbnailWell.cgColor
        well.cornerRadius = Self.wellRadius
        well.cornerCurve = .continuous
        well.masksToBounds = true
        card.addSublayer(well)
        imageLayer.frame = imageFrame
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        well.addSublayer(imageLayer)
        if let cropped { well.addSublayer(Self.cropFadeLayer(over: imageFrame, at: cropped)) }
        pressShade.frame = CGRect(origin: .zero, size: wellFrame.size)
        pressShade.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor   // over the image: neutral
        pressShade.isHidden = true
        well.addSublayer(pressShade)

        let defs: [(SLIcon, String, Action)] = [(.edit, "Edit", .edit), (.copy, "Copy", .copy), (.save, "Save", .save),
                                               (.ocr, "Recognize Text/QR", .ocr), (.pin, "Pin to Screen", .pin)]
        // Fixed frames, no Auto Layout: the card's first display is on the mouse-up → card path.
        let pitch = Self.buttonPitch, side = Self.buttonSide, rowY = Self.buttonY
        var x = ((size.width - pitch * CGFloat(defs.count - 1) - side) / 2).rounded()
        for (i, (icon, tip, action)) in defs.enumerated() {
            let b = SLIconButton(icon: icon, side: side, iconSide: Self.buttonIconSide)
            b.setAccessibilityLabel(tip)
            b.tint = SLTheme.hudText
            b.onPress = { [weak self] in self?.onAction?(action) }
            b.onPressBegan = { [weak self] in self?.buttonPressed() }
            b.frame = NSRect(x: x, y: rowY, width: side, height: side)
            addSubview(b)
            buttons.append((b, tip))
            addTrackingArea(NSTrackingArea(rect: b.frame, options: [.mouseEnteredAndExited, .activeAlways], owner: self,
                                           userInfo: ["tip": i]))
            x += pitch
        }
        closeBadge.tint = SLTheme.hudText
        closeBadge.setAccessibilityLabel("Close")
        closeBadge.onPress = { [weak self] in self?.onAction?(.close) }
        // A dark disc behind the ×, so it reads over any capture.
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor   // over the image: neutral
        badge.layer?.cornerRadius = 9
        badge.layer?.borderWidth = 0.5
        badge.layer?.borderColor = SLTheme.cream(0.25).cgColor
        badge.setShown(pointerInside, animated: false)
        badge.addSubview(closeBadge)
        closeBadge.frame = NSRect(x: 0, y: 0, width: 18, height: 18)
        badge.frame = NSRect(x: Self.inset + 5, y: size.height - Self.inset - 5 - 18, width: 18, height: 18)
        addSubview(badge)
        // The hint's strip, just under the well: "↩ Edit" from its left edge, "Close esc" out to its right.
        let capY = wellFrame.minY - Self.hintGap - SLKeycap.height
        returnCap.setFrameOrigin(NSPoint(x: wellFrame.minX, y: capY))
        escCap.setFrameOrigin(NSPoint(x: wellFrame.maxX - escCap.frame.width, y: capY))
        for cap in [returnCap, escCap] {
            cap.setShown(false, animated: false)
            addSubview(cap)
        }
        // Assumed inside when the pointer starts there, so leaving reports an exit.
        var hover: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        if pointerInside { hover.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: hover, owner: self, userInfo: nil))
    }

    /// Close, shown while the pointer is over the card (macOS-thumbnail style).
    let closeBadge = SLIconButton(icon: .close, side: 18, iconSide: 10)
    private let badge = ThumbnailBadge()

    override func mouseEntered(with event: NSEvent) {
        if let i = event.trackingArea?.userInfo?["tip"] as? Int { return pointerEntered(button: i) }
        setHovered(true, animated: true)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea?.userInfo?["tip"] != nil { return pointerExitedButton() }
        hideTip()
        setHovered(false, animated: true)
        onHover?(false)
    }

    /// The pointer over the card: the close badge and the overlay show. The overlay is built the
    /// first time, never on the capture path.
    func setHovered(_ on: Bool, animated: Bool) {
        isHovered = on
        badge.setShown(on, animated: animated)
        if on, overlay == nil, !pixelSize.equalTo(.zero) {
            let o = ThumbnailHoverOverlay(frame: wellRect, pixelSize: pixelSize, cornerRadius: Self.wellRadius,
                                          contrast: SLFloatingSurface.increaseContrast())
            o.copyButton.onPress = { [weak self] in self?.onAction?(.copy) }
            o.saveButton.onPress = { [weak self] in self?.onAction?(.save) }
            for b in [o.copyButton, o.saveButton] { b.onPressBegan = { [weak self] in self?.buttonPressed() } }
            addSubview(o, positioned: .below, relativeTo: badge)
            overlay = o
        }
        overlay?.setShown(on, animated: animated)
    }

    /// The hover overlay, once built (for tests).
    var hoverOverlay: ThumbnailHoverOverlay? { overlay }
    /// Whether the close badge shows (for tests).
    var isBadgeShown: Bool { badge.isShown }

    /// A pointer that was already resting on the card when it appeared gets the hover look once the
    /// first frame is out.
    func revealHoverIfStartedInside() {
        if startedHovered, !isHovered { setHovered(true, animated: true) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func showKeyHint(_ on: Bool, animated: Bool) {
        returnCap.setShown(on, animated: animated)
        escCap.setShown(on, animated: animated)
    }

    var isKeyHintShown: Bool { returnCap.isShown && escCap.isShown }

    // MARK: - Tooltips

    /// The pointer entered button `index`: its tooltip shows after a pause, or at once when a
    /// tooltip is showing or hid moments ago (moving along the row; the exit comes before the enter).
    func pointerEntered(button index: Int) {
        tipTimer?.cancel()
        if tipIndex != nil || tipWarmUntil.map({ clock.now < $0 }) == true { return showTip(index) }
        tipTimer = clock.after(Self.tipDelay) { [weak self] in self?.showTip(index) }
    }

    func pointerExitedButton() {
        if tipIndex != nil { tipWarmUntil = clock.now + Self.tipWarm }
        hideTip()
    }

    /// A press hides the tooltip; it comes back only once the pointer has left the button.
    private func buttonPressed() {
        tipWarmUntil = nil
        hideTip()
    }

    /// The tooltip's window while one shows.
    var tipWindow: NSWindow? { tipIndex == nil ? nil : Self.tipPanel }

    #if SNAPLINE_SELFTEST
    func pressButtonForSelfTest(_ index: Int) {
        if buttons.indices.contains(index) { buttons[index].button.onPress?() }
    }

    func hoverButtonForSelfTest(_ index: Int, pressed: Bool) {
        guard buttons.indices.contains(index), let n = window?.windowNumber,
              let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: n,
                                                 context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) else { return }
        let b = buttons[index].button
        b.mouseEntered(with: enter)
        setHovered(true, animated: false)
        if pressed, let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: n,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { b.mouseDown(with: down) }
    }
    #endif

    /// Button `index`'s tooltip, in its own window just outside the card (see `tipOrigin`).
    func showTip(_ index: Int) {
        tipTimer?.cancel()
        tipTimer = nil
        guard buttons.indices.contains(index), let card = window else { return }
        let (button, text) = buttons[index]
        let panel = Self.tipPanel ?? Self.makeTipPanel()
        guard let tip = panel.contentView as? SLTip else { return }
        tip.text = text
        let size = tip.intrinsicContentSize
        let onScreen = card.convertToScreen(convert(button.frame, to: nil))
        let cardOnScreen = card.convertToScreen(convert(bounds, to: nil))
        let origin = Self.tipOrigin(size: size, button: onScreen, card: cardOnScreen,
                                    visibleFrame: card.screen?.visibleFrame ?? card.frame.insetBy(dx: -1000, dy: -1000))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if panel.parent !== card {
            panel.parent?.removeChildWindow(panel)
            card.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
        tipIndex = index
    }

    private func hideTip() {
        tipTimer?.cancel()
        tipTimer = nil
        guard tipIndex != nil, let panel = Self.tipPanel else { return }
        tipIndex = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    private static func makeTipPanel() -> NSPanel {
        let tip = SLTip("")
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: tip.frame.size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = tip
        tipPanel = p
        return p
    }

    /// Drops callbacks and anything pending as the card goes away.
    func tearDown() {
        endPress()
        hideTip()
        tipWarmUntil = nil
        onAction = nil
        onDragOut = nil
        onHover = nil
        onSwipe = nil
        onTuckedPress = nil
        frameDrag = nil
        scrollSwipe = nil
    }

    // MARK: - Pointer: a click, or a press held still for `longPressDelay`, edits; a drag drags the file out

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isTucked else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        endPress()
        hideTip()
        if isTucked {
            onTuckedPress?()
            return
        }
        guard wellRect.contains(convert(event.locationInWindow, from: nil)) else {
            // On the frame: a sideways drag swipes the card away.
            frameDrag = (NSEvent.mouseLocation, false)
            velocity.reset()
            return
        }
        mouseDownEvent = event
        setPressed(true)
        longPress = clock.after(Self.longPressDelay) { [weak self] in
            guard let self, self.mouseDownEvent != nil else { return }
            // Opens while still held; the release and any later drag then do nothing.
            self.endPress()
            self.onAction?(.edit)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let drag = frameDrag {
            let p = NSEvent.mouseLocation
            let dx = p.x - drag.start.x, dy = p.y - drag.start.y
            if !drag.swiping, abs(dx) >= ThumbnailSwipe.startDistance, abs(dx) > abs(dy) { frameDrag?.swiping = true }
            velocity.add(x: p.x, at: event.timestamp)
            if frameDrag?.swiping == true { onSwipe?(.changed(dx)) }
            return
        }
        guard let start = mouseDownEvent else { return }
        let d = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
        if d > Self.dragThreshold {
            endPress()
            onDragOut?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = frameDrag {
            frameDrag = nil
            if drag.swiping { onSwipe?(.ended(offset: NSEvent.mouseLocation.x - drag.start.x, velocity: velocity.perSecond)) }
            return
        }
        let pressed = mouseDownEvent != nil
        endPress()
        if pressed { onAction?(.edit) }
    }

    /// Forgets the press in progress.
    func endPress() {
        longPress?.cancel()
        longPress = nil
        mouseDownEvent = nil
        setPressed(false)
    }

    /// A two-finger swipe sideways moves the card with the fingers; letting go decides (see
    /// `ThumbnailSwipe`). Up-and-down scrolling, and the momentum after the fingers lift, do nothing.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return }
        // Where the fingers went: with natural scrolling the deltas already follow them.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        if event.phase.contains(.began) {
            scrollSwipe = (0, 0, nil)
            velocity.reset()
        }
        guard var s = scrollSwipe else { return }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            scrollSwipe = nil
            if s.sideways == true { onSwipe?(.ended(offset: s.dx, velocity: event.phase.contains(.cancelled) ? 0 : velocity.perSecond)) }
            return
        }
        s.dx += event.scrollingDeltaX * sign
        s.dy += event.scrollingDeltaY * sign
        if s.sideways == nil, max(abs(s.dx), abs(s.dy)) >= ThumbnailSwipe.startDistance { s.sideways = abs(s.dx) > abs(s.dy) }
        scrollSwipe = s
        velocity.add(x: s.dx, at: event.timestamp)
        if s.sideways == true { onSwipe?(.changed(s.dx)) }
    }

    func setPressed(_ on: Bool) {
        guard on != isPressed else { return }
        isPressed = on
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressShade.isHidden = !on
        CATransaction.commit()
    }
}

/// The close badge's disc: it fades in and out with hover, and while hidden takes no clicks but
/// stays where VoiceOver can find its button.
@MainActor
final class ThumbnailBadge: NSView {
    private(set) var isShown = true

    func setShown(_ on: Bool, animated: Bool) {
        guard on != isShown else { return }
        isShown = on
        guard animated else { alphaValue = on ? 1 : 0; return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = on ? 0.12 : 0.2
            animator().alphaValue = on ? 1 : 0
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isShown ? super.hitTest(point) : nil }
}
