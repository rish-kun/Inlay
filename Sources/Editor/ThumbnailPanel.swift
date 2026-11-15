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
    public var close: @MainActor () -> Void
    public init(edit: @escaping @MainActor () -> Void, copy: @escaping @MainActor () -> Void,
                save: @escaping @MainActor () -> Void, ocr: @escaping @MainActor () -> Void = {},
                pin: @escaping @MainActor () -> Void = {}, close: @escaping @MainActor () -> Void) {
        self.edit = edit
        self.copy = copy
        self.save = save
        self.ocr = ocr
        self.pin = pin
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
    /// Return, keypad Enter and Esc.
    static let keyCodes: [UInt16] = [36, 76, 53]

    private let panel: NSPanel
    private let view: ThumbnailView
    private let actions: ThumbnailActions
    private var claim: ThumbnailKeyClaim
    /// Hot key ids by key code.
    private var grabbed: [UInt16: UInt32] = [:]
    private var watching: [Watch: Any] = [:]
    /// Monitors cost 10–25 ms, so they're added once the card's first frame is out.
    private var pendingWatches: Set<Watch> = []
    private var firstFrameOut = false
    private var settle: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    /// `anchor`: where the selection ended (global AppKit points); the card appears beside it.
    /// Without one it goes to the bottom right of the screen under the pointer.
    public static func show(image: CGImage, scale: CGFloat, anchor: CGPoint? = nil, hide: ThumbnailHide,
                            fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        dismiss()
        current = ThumbnailPanel(image: image, anchor: anchor, hide: hide, fileName: fileName, actions: actions)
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
        // Laying out and drawing the key hint's text the first time (font lookup) costs a few ms
        // here at launch, but measured over 15 ms on the mouse-up → card path; pay it here.
        let hint = ThumbnailView.makeKeyHint()
        if let rep = hint.bitmapImageRepForCachingDisplay(in: hint.bounds) { hint.cacheDisplay(in: hint.bounds, to: rep) }
    }

    /// The current thumbnail's content view (for tests).
    static var currentView: ThumbnailView? { current?.view }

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
    /// Self-test: whether the "↩ Edit · esc" hint is showing.
    public static var keyHintShownForSelfTest: Bool { currentView?.keyHint.isShown ?? false }
    /// Self-test: shows the tooltip of button `index` at once.
    public static func showTipForSelfTest(_ index: Int) { currentView?.showTip(index) }
    /// Self-test: where the image sits in the card.
    public static var imageFrameForSelfTest: CGRect? { currentView?.imageFrame }
    /// Self-test: card actions run so far, to show a stray key ran none.
    public private(set) static var actionsPerformedForSelfTest = 0
    #endif

    /// Hides the card and releases its hot keys and monitors.
    public static func dismiss() {
        current?.tearDown()
        current = nil
    }

    private init(image: CGImage, anchor: CGPoint?, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail init")
        #endif
        self.actions = actions
        claim = ThumbnailKeyClaim(hide: hide)
        let imageSize = CGSize(width: image.width, height: image.height)
        let size = ThumbnailView.cardSize(forImage: imageSize)
        // The layer only gets a copy at about 2x the shown size; Edit, Copy, Save, Pin and drag-out keep the original.
        let shown = ThumbnailView.fittedRect(forImage: imageSize, in: ThumbnailView.wellRect(cardSize: size))
        let preview = ImageCopy.downscaled(image, toFit: CGSize(width: shown.width * 2, height: shown.height * 2))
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

        view = ThumbnailView(preview: preview, imageSize: imageSize, size: size, pointerInside: pointerInside)
        view.onDragOut = { [weak view] event in
            guard let view else { return }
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
        // The sleep takes the run loop past the first frame's commit.
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1))
            guard !Task.isCancelled else { return }
            self?.firstFrameDone()
        }
    }

    private func firstFrameDone() {
        firstFrameOut = true
        // The hint comes a frame after the card, keeping the first frame as light as it can be.
        view.showKeyHint(!grabbed.isEmpty, animated: false)
        pendingWatches.forEach(install)
        pendingWatches = []
        if AXIsProcessTrusted() { send(.accessibilityGranted) }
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
            timer = Task { [weak self] in
                try? await Task.sleep(for: d)
                guard !Task.isCancelled else { return }
                self?.send(.timeout)
            }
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
        settle?.cancel()
        settle = nil
        send(.tearDown)   // releases the hot keys, the timer and every monitor
        view.tearDown()
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// The thumbnail card, as in Shottr: the capture fitted into a rounded well, a row of buttons
/// underneath (Edit, Copy, Save, Recognize Text, Pin), a close badge on hover and, while Return
/// and Esc are the card's, a quiet "↩ Edit · esc" hint.
@MainActor
final class ThumbnailView: NSView {
    enum Action { case edit, copy, save, ocr, pin, close }
    var onAction: ((Action) -> Void)?
    var onDragOut: ((NSEvent) -> Void)?
    /// The pointer entered (true) or left (false) the card.
    var onHover: ((Bool) -> Void)?
    private let well = CALayer()
    private let imageLayer = CALayer()
    /// Darkens the image while it's held down.
    private let pressShade = CALayer()
    private var mouseDownEvent: NSEvent?
    private var longPress: Task<Void, Never>?
    private(set) var isPressed = false
    /// Shown while Return, Enter and Esc act on the card.
    let keyHint = makeKeyHint()
    /// "↩ Edit · esc", with the ↩ drawn.
    static func makeKeyHint() -> SLTip { SLTip("Edit · esc", icon: .returnKey, textColor: NSColor(white: 1, alpha: 0.78)) }
    /// The buttons and their tooltips. The card is never key and Snapline usually isn't active,
    /// and AppKit shows tooltips only in the active app, so the card draws its own.
    private var buttons: [(button: SLIconButton, tip: String)] = []
    private var tip: SLTip?
    private var tipDelay: Task<Void, Never>?

    // Shottr's card: about 202 pt wide, an 8 pt inset, buttons on a 32 pt pitch.
    static let width: CGFloat = 202
    static let inset: CGFloat = 8
    static let buttonRow: CGFloat = 46
    static let radius: CGFloat = 12
    static let wellRadius: CGFloat = 6
    static let minWellHeight: CGFloat = 72
    static let maxWellHeight: CGFloat = 160
    /// A very wide or tall capture is shown whole (letterboxed) unless that leaves its short side
    /// under `minLetterboxSide`; then it's shown `minImageSide` thick and the well crops the rest.
    static let minLetterboxSide: CGFloat = 8
    static let minImageSide: CGFloat = 36
    static let dragThreshold: CGFloat = 4
    /// Held this long without moving, a press opens the editor while still held.
    static let longPressDelay: Duration = .milliseconds(350)
    static let tipDelay: Duration = .milliseconds(600)

    /// Card size for an image: fixed width; the well follows the image's aspect within a sensible range.
    static func cardSize(forImage s: CGSize) -> NSSize {
        let wellW = width - inset * 2
        let wellH = min(maxWellHeight, max(minWellHeight, (wellW * s.height / max(s.width, 1)).rounded()))
        return NSSize(width: width, height: inset + wellH + buttonRow)
    }

    static func wellRect(cardSize: CGSize) -> CGRect {
        CGRect(x: inset, y: buttonRow, width: cardSize.width - inset * 2, height: cardSize.height - buttonRow - inset)
    }

    /// The image fitted (aspect kept, centred) into `well`; the whole well when it's within a point
    /// of filling it. A sliver whose fitted short side would be under `minLetterboxSide` keeps
    /// `minImageSide` instead and shows its start (left or top), overhanging the well, which clips it.
    static func fittedRect(forImage s: CGSize, in well: CGRect) -> CGRect {
        let sw = max(s.width, 1), sh = max(s.height, 1)
        let k = min(well.width / sw, well.height / sh)
        let w = sw * k, h = sh * k
        if well.width - w < 1, well.height - h < 1 { return well }
        if h < minLetterboxSide {
            let side = min(minImageSide, well.height)
            return CGRect(x: well.minX, y: well.midY - side / 2, width: sw * side / sh, height: side).integral
        }
        if w < minLetterboxSide {
            let side = min(minImageSide, well.width), tall = sh * side / sw
            return CGRect(x: well.midX - side / 2, y: well.maxY - tall, width: side, height: tall).integral
        }
        // Rounded, not `integral`: float noise must not grow a well-wide image past the well.
        let x = (well.midX - w / 2).rounded(), y = (well.midY - h / 2).rounded()
        return CGRect(x: x, y: y, width: (well.midX + w / 2).rounded() - x, height: (well.midY + h / 2).rounded() - y)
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

    /// `pointerInside`: the pointer already rests over the card, so it starts out hovered.
    init(preview: CGImage, imageSize: CGSize, size: NSSize, pointerInside: Bool = false) {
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
        imageLayer.frame = Self.fittedRect(forImage: imageSize, in: CGRect(origin: .zero, size: wellFrame.size))
        imageLayer.contents = preview
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        well.addSublayer(imageLayer)
        pressShade.frame = CGRect(origin: .zero, size: wellFrame.size)
        pressShade.backgroundColor = NSColor(white: 0, alpha: 0.3).cgColor
        pressShade.isHidden = true
        well.addSublayer(pressShade)

        let defs: [(SLIcon, String, Action)] = [(.edit, "Edit", .edit), (.copy, "Copy", .copy), (.save, "Save", .save),
                                               (.ocr, "Recognize Text/QR", .ocr), (.pin, "Pin to Screen", .pin)]
        // Fixed frames, no Auto Layout: the card's first display is on the mouse-up → card path.
        let pitch: CGFloat = 32, side: CGFloat = 28
        var x = (size.width - pitch * CGFloat(defs.count - 1) - side) / 2
        for (i, (icon, tip, action)) in defs.enumerated() {
            let b = SLIconButton(icon: icon, side: side, iconSide: 18)
            b.setAccessibilityLabel(tip)
            b.tint = SLTheme.hudText
            b.onPress = { [weak self] in self?.onAction?(action) }
            b.frame = NSRect(x: x, y: (Self.buttonRow - side) / 2, width: side, height: side)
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
        keyHint.setShown(false, animated: false)
        keyHint.setFrameOrigin(NSPoint(x: wellFrame.maxX - 5 - keyHint.frame.width, y: wellFrame.maxY - 5 - SLTip.height))
        addSubview(keyHint)
        // Assumed inside when the pointer starts there, so leaving reports an exit.
        var hover: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        if pointerInside { hover.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: hover, owner: self, userInfo: nil))
    }

    /// Close, shown while the pointer is over the card (macOS-thumbnail style).
    let closeBadge = SLIconButton(icon: .close, side: 18, iconSide: 10)
    private let badge = NSView()

    override func mouseEntered(with event: NSEvent) {
        if let i = event.trackingArea?.userInfo?["tip"] as? Int { return scheduleTip(i) }
        badge.isHidden = false
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hideTip()
        if event.trackingArea?.userInfo?["tip"] != nil { return }
        badge.isHidden = true
        onHover?(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func showKeyHint(_ on: Bool, animated: Bool) { keyHint.setShown(on, animated: animated) }

    // MARK: - Tooltips

    /// Shows button `index`'s tooltip after a pause, or at once when moving over from another button.
    private func scheduleTip(_ index: Int) {
        tipDelay?.cancel()
        if tip?.isShown == true { return showTip(index) }
        tipDelay = Task { [weak self] in
            try? await Task.sleep(for: Self.tipDelay)
            guard !Task.isCancelled else { return }
            self?.showTip(index)
        }
    }

    /// Button `index`'s tooltip, just above it and inside the card.
    func showTip(_ index: Int) {
        guard buttons.indices.contains(index) else { return }
        let (button, text) = buttons[index]
        let t = tip ?? SLTip(text)
        if tip == nil { tip = t; addSubview(t) }
        t.text = text
        t.sizeToFit()
        let x = min(max(button.frame.midX - t.frame.width / 2, Self.inset), bounds.width - Self.inset - t.frame.width)
        t.setFrameOrigin(NSPoint(x: x.rounded(), y: button.frame.maxY + 4))
        t.setShown(true, animated: false)
    }

    private func hideTip() {
        tipDelay?.cancel()
        tipDelay = nil
        tip?.setShown(false, animated: false)
    }

    /// Drops callbacks and anything pending as the card goes away.
    func tearDown() {
        endPress()
        hideTip()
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
        longPress = Task { [weak self] in
            try? await Task.sleep(for: Self.longPressDelay)
            guard !Task.isCancelled, let self, self.mouseDownEvent != nil else { return }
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
