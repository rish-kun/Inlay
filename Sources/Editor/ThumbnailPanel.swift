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

/// The floating post-capture card: click, long-press or Return to edit, Esc to close, drag the
/// image out, or use its buttons. `ThumbnailKeyClaim` decides when Return and Esc are the card's.
@MainActor
public final class ThumbnailPanel {
    private typealias Watch = ThumbnailKeyClaim.Watch
    private static var current: ThumbnailPanel?
    /// One window, built ahead of time and reused: creating it on mouse-up cost up to 30 ms.
    private static var window: ThumbnailWindow?
    /// How Return and Esc are grabbed; set once at launch.
    public static var keyGrab: ThumbnailKeyGrab?
    /// The short claim's timer, the long-press and the tooltips run on this; tests move it by hand.
    static var clock = ThumbnailClock.system
    /// Whether Snapline has Accessibility access (tests replace it).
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

    private let panel: NSPanel
    private let view: ThumbnailView
    private let actions: ThumbnailActions
    private var claim: ThumbnailKeyClaim
    /// Hot key ids by key code.
    private var grabbed: [UInt16: UInt32] = [:]
    private var watching: [Watch: Any] = [:]
    /// Monitors cost 10–25 ms, so they're added once the card's first frame is committed.
    private var pendingWatches: Set<Watch> = []
    private var firstFrameOut = false
    private var tornDown = false
    private var timer: ThumbnailTimer?

    /// `anchor`: where the selection ended (global AppKit points); the card appears beside it.
    /// Without one it goes to the bottom right of the screen under the pointer.
    public static func show(image: CGImage, scale: CGFloat, anchor: CGPoint? = nil, hide: ThumbnailHide,
                            fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        dismiss()
        current = ThumbnailPanel(image: image, scale: scale, anchor: anchor, hide: hide, fileName: fileName, actions: actions)
    }

    public static var isShowing: Bool { current != nil }

    /// Builds the card's (empty, hidden) window now, off the capture path.
    public static func prepare() {
        guard window == nil else { return }
        let w = ThumbnailWindow(contentRect: NSRect(x: 0, y: 0, width: ThumbnailView.width, height: 160),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.appearance = NSAppearance(named: .darkAqua)   // the card is always dark; button states follow
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window = w
        // The first card built and drawn in a process pays for loading its parts and for the
        // hint's font lookup (measured over 15 ms on the mouse-up → card path). A throwaway card,
        // built and drawn here at launch, pays it instead.
        let warm = ThumbnailView(imageFrame: .zero, size: ThumbnailView.cardSize(forImage: CGSize(width: 4, height: 3)))
        warm.showKeyHint(true, animated: false)
        if let rep = warm.bitmapImageRepForCachingDisplay(in: warm.bounds) { warm.cacheDisplay(in: warm.bounds, to: rep) }
        warm.tearDown()
    }

    /// The current card (for tests).
    static var currentPanel: ThumbnailPanel? { current }
    /// The current thumbnail's content view (for tests).
    static var currentView: ThumbnailView? { current?.view }
    /// The monitors and observers installed right now (for tests).
    var installedWatches: Set<ThumbnailKeyClaim.Watch> { Set(watching.keys) }
    /// Whether Return, Enter and Esc are held right now (for tests).
    var holdsKeys: Bool { !grabbed.isEmpty }

    #if SNAPLINE_SELFTEST
    /// Self-test: the card's window.
    public static var windowForSelfTest: NSWindow? { current?.panel }
    /// Self-test: the image's pressed state.
    public static func pressForSelfTest(_ on: Bool) { currentView?.setPressed(on) }
    /// Self-test: how many of Return, Enter and Esc the card holds as hot keys right now.
    public static var grabbedKeyCountForSelfTest: Int { current?.grabbed.count ?? 0 }
    /// Self-test: the hot key id the card registered for `keyCode`, to fire it through its handler.
    public static func hotKeyIDForSelfTest(_ keyCode: UInt16) -> UInt32? { current?.grabbed[keyCode] }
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
    public static var installedWatchCountForSelfTest: Int { current?.watching.count ?? 0 }
    /// Self-test: presses button `index` (Edit, Copy, Save, Recognize Text, Pin) as a click would.
    public static func pressButtonForSelfTest(_ index: Int) { currentView?.pressButtonForSelfTest(index) }
    /// Self-test: card actions run so far, to show a stray key ran none.
    public private(set) static var actionsPerformedForSelfTest = 0
    #endif

    /// Hides the card and releases its hot keys and monitors.
    public static func dismiss() {
        current?.tearDown()
        current = nil
    }

    private init(image: CGImage, scale: CGFloat, anchor: CGPoint?, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail init")
        #endif
        self.actions = actions
        claim = ThumbnailKeyClaim(hide: hide)
        let imageSize = CGSize(width: image.width, height: image.height)
        let size = ThumbnailView.cardSize(forImage: imageSize)
        // The layer only gets the part the well shows, at most about 2x its size; Edit, Copy, Save,
        // Pin and drag-out keep the original. Shrinking it is the slowest step (2–20 ms, with the
        // capture's size), so it runs on another core while the card is built and ordered front.
        let part = ThumbnailView.visiblePart(ofImage: imageSize, inWell: ThumbnailView.wellRect(cardSize: size).size, scale: scale)
        let preview = PreviewJob(image, pixels: part.pixels, fit: CGSize(width: part.frame.width * 2, height: part.frame.height * 2))
        Self.prepare()
        panel = Self.window!

        let pointer = NSEvent.mouseLocation
        let point = anchor ?? pointer
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        let origin = anchor.map { ThumbnailPlacement.origin(at: $0, size: size, visibleFrame: vf) }
            ?? ThumbnailPlacement.corner(size: size, visibleFrame: vf)
        let frame = NSRect(origin: origin, size: size)
        // A pointer already resting where the card appears counts as hovering it.
        let pointerInside = NSMouseInRect(pointer, frame, false)

        view = ThumbnailView(imageFrame: part.frame, cropped: part.cropped, size: size, pointerInside: pointerInside, clock: Self.clock)
        view.onDragOut = { [weak view] event in
            guard let view else { return }
            actions.dragOut()
            DragOutSession.begin(image: image, fileName: fileName(), from: view, event: event)
        }
        view.onAction = { [weak self] action in self?.perform(action) }
        view.onHover = { [weak self] inside in self?.send(.hover(inside)) }
        panel.contentView = view
        panel.setFrame(frame, display: false)
        // No fade: the card is there the moment the selection ends, as in Shottr. It never becomes
        // key, so the app the user was in keeps the keyboard.
        panel.orderFrontRegardless()
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail ordered front")
        #endif
        send(.show(pointerInside: pointerInside))   // Return and Esc work from the first frame
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail keys grabbed")
        #endif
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
            if grabbed.isEmpty, let g = Self.keyGrab {
                for code in Self.keyCodes {
                    if let id = g.grab(UInt32(code), { [weak self] in self?.keyPressed(code) }) { grabbed[code] = id }
                }
            }
            if firstFrameOut { view.showKeyHint(!grabbed.isEmpty, animated: true) }
        case .releaseKeys:
            grabbed.values.forEach { Self.keyGrab?.release($0) }
            grabbed = [:]
            view.showKeyHint(false, animated: true)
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
            Self.dismiss()
        }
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
            // Clicks in Snapline's own windows (editor, Settings) never reach a global monitor.
            m = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, event.window !== self.panel { self.send(.outsideClick) }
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
        if let action = ThumbnailView.action(forKey: code) { perform(action) }
    }

    private func perform(_ action: ThumbnailView.Action) {
        #if SNAPLINE_SELFTEST
        Self.actionsPerformedForSelfTest += 1
        #endif
        switch action {
        case .edit: Self.dismiss(); actions.edit()
        case .copy: actions.copy()
        case .save: actions.save()
        case .ocr: actions.ocr()
        case .pin: Self.dismiss(); actions.pin()
        case .close: Self.dismiss(); actions.close()
        }
    }

    private func tearDown() {
        tornDown = true
        send(.tearDown)   // releases the hot keys, the timer and every monitor
        view.tearDown()
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// The thumbnail card, as in Shottr: the capture fitted into a rounded well, a row of buttons
/// underneath (Edit, Copy, Save, Recognize Text, Pin), a close badge on hover and, while Return
/// and Esc are the card's, "↩ Edit" and "Close esc" legends in a strip between the image and the row.
@MainActor
final class ThumbnailView: NSView {
    enum Action { case edit, copy, save, ocr, pin, close }
    var onAction: ((Action) -> Void)?
    var onDragOut: ((NSEvent) -> Void)?
    /// The pointer entered (true) or left (false) the card.
    var onHover: ((Bool) -> Void)?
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
    /// The buttons and their tooltips. The card is never key and Snapline usually isn't active,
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
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let card = layer!
        card.cornerRadius = Self.radius
        card.cornerCurve = .continuous
        card.masksToBounds = true
        card.backgroundColor = SLTheme.thumbnailBackground.cgColor
        card.borderWidth = 0.5
        card.borderColor = SLTheme.thumbnailBorder.cgColor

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
        pressShade.backgroundColor = NSColor(white: 0, alpha: 0.3).cgColor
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
        badge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.6).cgColor
        badge.layer?.cornerRadius = 9
        badge.isHidden = !pointerInside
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
    private let badge = NSView()

    override func mouseEntered(with event: NSEvent) {
        if let i = event.trackingArea?.userInfo?["tip"] as? Int { return pointerEntered(button: i) }
        badge.isHidden = false
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea?.userInfo?["tip"] != nil { return pointerExitedButton() }
        hideTip()
        badge.isHidden = true
        onHover?(false)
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
        badge.isHidden = false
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
        let origin = Self.tipOrigin(size: size, button: onScreen, card: card.frame,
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
    }

    // MARK: - Pointer: a click, or a press held still for `longPressDelay`, edits; a drag drags the file out

    override func mouseDown(with event: NSEvent) {
        endPress()
        hideTip()
        guard wellRect.contains(convert(event.locationInWindow, from: nil)) else { return }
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
        guard let start = mouseDownEvent else { return }
        let d = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
        if d > Self.dragThreshold {
            endPress()
            onDragOut?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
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

    func setPressed(_ on: Bool) {
        guard on != isPressed else { return }
        isPressed = on
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressShade.isHidden = !on
        CATransaction.commit()
    }
}
