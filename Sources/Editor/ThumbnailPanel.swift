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

/// The floating post-capture card: click (or press and release) to edit, drag the image out,
/// use its buttons, or press Return to edit and Esc to close.
@MainActor
public final class ThumbnailPanel {
    private static var current: ThumbnailPanel?
    /// One window, built ahead of time and reused: creating it on mouse-up cost up to 30 ms.
    private static var window: ThumbnailWindow?
    /// How Return and Esc are grabbed; set once at launch.
    public static var keyGrab: ThumbnailKeyGrab?
    /// Return, keypad Enter and Esc.
    static let keyCodes: [UInt16] = [36, 76, 53]
    /// How long after a capture Return and Esc stay with the card while the pointer is elsewhere.
    static let keyClaim: Duration = .seconds(4)

    private let panel: NSPanel
    private let hide: ThumbnailHide
    private let actions: ThumbnailActions
    private var monitors: [Any] = []
    private var typingMonitor: Any?
    private var appObserver: NSObjectProtocol?
    private var watcher: Task<Void, Never>?
    private var grabbed: [UInt32] = []
    /// Right after the capture Return and Esc belong to the card, until a click elsewhere, a switch
    /// to another app, a keystroke for another app (seen only with Accessibility access) or `keyClaim`.
    private var fresh = true
    /// While the pointer is over the card they belong to it again.
    private var hovered = false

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
    }

    /// The current thumbnail's content view (for tests).
    static var currentView: ThumbnailView? { current?.panel.contentView as? ThumbnailView }

    #if SNAPLINE_SELFTEST
    /// Self-test: the card's window.
    public static var windowForSelfTest: NSWindow? { current?.panel }
    /// Self-test: Return or Esc, through the same path as the hot key.
    public static func injectKeyForSelfTest(_ keyCode: UInt16) { current?.keyPressed(keyCode) }
    /// Self-test: the image's pressed state.
    public static func pressForSelfTest(_ on: Bool) { currentView?.setPressed(on) }
    /// Self-test: how many of Return, Enter and Esc the card holds as hot keys right now.
    public static var grabbedKeyCountForSelfTest: Int { current?.grabbed.count ?? 0 }
    /// Self-test: how many keys the card asks for.
    public static var keyCodeCount: Int { keyCodes.count }
    /// Self-test: card actions run so far, to show a stray key ran none.
    public private(set) static var actionsPerformedForSelfTest = 0
    #endif

    public static func dismiss() {
        current?.tearDown()
        current = nil
    }

    private init(image: CGImage, anchor: CGPoint?, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail init")
        #endif
        self.hide = hide
        self.actions = actions
        let imageSize = CGSize(width: image.width, height: image.height)
        let size = ThumbnailView.cardSize(forImage: imageSize)
        // The layer only gets a copy at about 2x the shown size; Edit, Copy, Save, Pin and drag-out keep the original.
        let shown = ThumbnailView.fittedRect(forImage: imageSize, in: ThumbnailView.wellRect(cardSize: size))
        let preview = ImageCopy.downscaled(image, toFit: CGSize(width: shown.width * 2, height: shown.height * 2))
        Self.prepare()
        panel = Self.window!

        let view = ThumbnailView(preview: preview, imageSize: imageSize, size: size)
        view.onDragOut = { [weak view] event in
            guard let view else { return }
            DragOutSession.begin(image: image, fileName: fileName(), from: view, event: event)
        }
        view.onAction = { [weak self] action in self?.perform(action) }
        view.onHover = { [weak self] inside in
            self?.hovered = inside
            self?.updateKeyGrab()
        }
        panel.contentView = view

        let point = anchor ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        let origin = anchor.map { ThumbnailPlacement.origin(at: $0, size: size, visibleFrame: vf) }
            ?? ThumbnailPlacement.corner(size: size, visibleFrame: vf)
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        // No fade: the card is there the moment the selection ends, as in Shottr. It never becomes
        // key, so the app the user was in keeps the keyboard.
        panel.orderFrontRegardless()
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail ordered front")
        #endif
        updateKeyGrab()   // Return and Esc work from the first frame
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail keys grabbed")
        #endif
        // The monitors cost 10–25 ms, so they're set up once the card's first frame is out (the
        // sleep takes the run loop past its commit); then the fresh claim runs out.
        watcher = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1))
            guard !Task.isCancelled else { return }
            self?.watchForElsewhere()
            try? await Task.sleep(for: Self.keyClaim)
            guard !Task.isCancelled else { return }
            self?.endFreshClaim()
        }
    }

    /// Clicks elsewhere (auto-hide, or the end of the fresh key claim), app switches and, with
    /// Accessibility access, typing for another app. All of it goes away with the card.
    private func watchForElsewhere() {
        #if SNAPLINE_SELFTEST
        defer { FlowTrace.mark("thumbnail monitors on") }
        #endif
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) { monitors.append(m) }
        // Clicks in Snapline's own windows (editor, Settings) never reach a global monitor.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.clickedElsewhere() }
            }
            return event
        }) { monitors.append(m) }
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endFreshClaim() }
        }
        // A key monitor sees nothing without Accessibility access, so it's only added with it. It
        // reads key codes, never characters, and goes away when the fresh claim ends.
        if fresh, AXIsProcessTrusted() {
            typingMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
                guard !plain || ThumbnailView.action(forKey: event.keyCode) == nil else { return }
                MainActor.assumeIsolated { self?.endFreshClaim() }
            }
        }
    }

    private func clickedElsewhere() {
        if hide == .auto { Self.dismiss() } else { endFreshClaim() }
    }

    private func endFreshClaim() {
        guard fresh else { return }
        fresh = false
        if let typingMonitor { NSEvent.removeMonitor(typingMonitor) }
        typingMonitor = nil
        updateKeyGrab()
    }

    /// Holds Return, Enter and Esc while the card wants them, and lets them go otherwise.
    private func updateKeyGrab() {
        let want = fresh || hovered
        if want, grabbed.isEmpty, let g = Self.keyGrab {
            grabbed = Self.keyCodes.compactMap { code in g.grab(UInt32(code)) { [weak self] in self?.keyPressed(code) } }
        } else if !want, !grabbed.isEmpty {
            grabbed.forEach { Self.keyGrab?.release($0) }
            grabbed = []
        }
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
        watcher?.cancel()
        watcher = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        appObserver = nil
        endFreshClaim()
        hovered = false
        updateKeyGrab()
        if let view = panel.contentView as? ThumbnailView {
            view.endPress()
            view.onAction = nil
            view.onDragOut = nil
            view.onHover = nil
        }
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// The thumbnail card, as in Shottr: the capture fitted into a rounded well, a row of buttons
/// underneath (Edit, Copy, Save, Recognize Text, Pin) and a close badge on hover.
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
    private(set) var isPressed = false

    // Shottr's card: about 202 pt wide, an 8 pt inset, buttons on a 32 pt pitch.
    static let width: CGFloat = 202
    static let inset: CGFloat = 8
    static let buttonRow: CGFloat = 46
    static let radius: CGFloat = 12
    static let wellRadius: CGFloat = 6
    static let minWellHeight: CGFloat = 72
    static let maxWellHeight: CGFloat = 160
    /// A very wide or tall capture's short side is shown at least this big; the well crops the rest.
    static let minImageSide: CGFloat = 36
    static let dragThreshold: CGFloat = 4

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
    /// of filling it. A sliver too thin to read keeps `minImageSide` on its short side and shows its
    /// start (left or top), overhanging the well, which clips it.
    static func fittedRect(forImage s: CGSize, in well: CGRect) -> CGRect {
        let sw = max(s.width, 1), sh = max(s.height, 1)
        let k = min(well.width / sw, well.height / sh)
        let w = sw * k, h = sh * k
        if well.width - w < 1, well.height - h < 1 { return well }
        if h < min(minImageSide, well.height) {
            let side = min(minImageSide, well.height)
            return CGRect(x: well.minX, y: well.midY - side / 2, width: sw * side / sh, height: side).integral
        }
        if w < min(minImageSide, well.width) {
            let side = min(minImageSide, well.width), tall = sh * side / sw
            return CGRect(x: well.midX - side / 2, y: well.maxY - tall, width: side, height: tall).integral
        }
        return CGRect(x: well.midX - w / 2, y: well.midY - h / 2, width: w, height: h).integral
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

    init(preview: CGImage, imageSize: CGSize, size: NSSize) {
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
        for (icon, tip, action) in defs {
            let b = SLIconButton(icon: icon, toolTip: tip, side: side, iconSide: 18)
            b.tint = SLTheme.hudText
            b.onPress = { [weak self] in self?.onAction?(action) }
            b.frame = NSRect(x: x, y: (Self.buttonRow - side) / 2, width: side, height: side)
            addSubview(b)
            x += pitch
        }
        closeBadge.tint = SLTheme.hudText
        closeBadge.onPress = { [weak self] in self?.onAction?(.close) }
        // A dark disc behind the ×, so it reads over any capture.
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.6).cgColor
        badge.layer?.cornerRadius = 9
        badge.isHidden = true
        badge.addSubview(closeBadge)
        closeBadge.frame = NSRect(x: 0, y: 0, width: 18, height: 18)
        badge.frame = NSRect(x: Self.inset + 5, y: size.height - Self.inset - 5 - 18, width: 18, height: 18)
        addSubview(badge)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Close, shown while the pointer is over the card (macOS-thumbnail style).
    let closeBadge = SLIconButton(icon: .close, toolTip: "Close", side: 18, iconSide: 10)
    private let badge = NSView()

    override func mouseEntered(with event: NSEvent) {
        badge.isHidden = false
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        badge.isHidden = true
        onHover?(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Pointer: a click, or a press held and released in place, edits; a drag drags the file out

    override func mouseDown(with event: NSEvent) {
        endPress()
        guard wellRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        mouseDownEvent = event
        setPressed(true)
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
