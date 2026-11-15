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

/// Borderless and non-activating, yet able to become key: the card takes Enter, Esc, ⌘C and
/// ⌘S without bringing Snapline forward until the editor opens.
private final class ThumbnailWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The floating post-capture card: click, long-press or Enter to edit, drag the image out,
/// or use its buttons.
@MainActor
public final class ThumbnailPanel {
    private static var current: ThumbnailPanel?
    /// One window, built ahead of time and reused: creating it on mouse-up cost up to 30 ms.
    private static var window: ThumbnailWindow?

    private let panel: NSPanel
    private var monitor: Any?
    private let actions: ThumbnailActions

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
    /// Self-test: the card's window, and a key press delivered to the card.
    public static var windowForSelfTest: NSWindow? { current?.panel }
    public static func injectKeyForSelfTest(_ keyCode: UInt16) {
        currentView?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                                    keyCode: keyCode)!)
    }
    #endif

    public static func dismiss() {
        current?.tearDown()
        current = nil
    }

    private init(image: CGImage, anchor: CGPoint?, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail init")
        #endif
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
        panel.contentView = view

        let point = anchor ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        let origin = anchor.map { ThumbnailPlacement.origin(at: $0, size: size, visibleFrame: vf) }
            ?? ThumbnailPlacement.corner(size: size, visibleFrame: vf)
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        // No fade: the card is there the moment the selection ends, as in Shottr.
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("thumbnail ordered front")
        #endif

        if hide == .auto {
            // Only while the thumbnail is visible; removed on dismiss (nothing runs when idle).
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
                MainActor.assumeIsolated { ThumbnailPanel.dismiss() }
            }
        }
    }

    private func perform(_ action: ThumbnailView.Action) {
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
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let view = panel.contentView as? ThumbnailView {
            view.endPress()
            view.onAction = nil
            view.onDragOut = nil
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
    private let well = CALayer()
    private let imageLayer = CALayer()
    private var mouseDownEvent: NSEvent?
    private var longPress: Task<Void, Never>?

    // Shottr's card: about 202 pt wide, an 8 pt inset, buttons on a 32 pt pitch.
    static let width: CGFloat = 202
    static let inset: CGFloat = 8
    static let buttonRow: CGFloat = 46
    static let radius: CGFloat = 12
    static let wellRadius: CGFloat = 6
    static let minWellHeight: CGFloat = 72
    static let maxWellHeight: CGFloat = 160
    static let dragThreshold: CGFloat = 4
    static let longPressDelay: Duration = .milliseconds(350)

    /// Card size for an image: fixed width; the well follows the image's aspect within a sensible range.
    static func cardSize(forImage s: CGSize) -> NSSize {
        let wellW = width - inset * 2
        let wellH = min(maxWellHeight, max(minWellHeight, (wellW * s.height / max(s.width, 1)).rounded()))
        return NSSize(width: width, height: inset + wellH + buttonRow)
    }

    static func wellRect(cardSize: CGSize) -> CGRect {
        CGRect(x: inset, y: buttonRow, width: cardSize.width - inset * 2, height: cardSize.height - buttonRow - inset)
    }

    /// The image fitted (aspect kept, centred) into `well`; the whole well when it's within a point of filling it.
    static func fittedRect(forImage s: CGSize, in well: CGRect) -> CGRect {
        let k = min(well.width / max(s.width, 1), well.height / max(s.height, 1))
        let w = s.width * k, h = s.height * k
        if well.width - w < 1, well.height - h < 1 { return well }
        return CGRect(x: well.midX - w / 2, y: well.midY - h / 2, width: w, height: h).integral
    }

    /// Enter edits, Esc closes, ⌘C copies, ⌘S saves.
    static func action(forKey code: UInt16, characters: String?, command: Bool) -> Action? {
        if command { return characters == "c" ? .copy : characters == "s" ? .save : nil }
        switch code {
        case 36, 76: return .edit
        case 53: return .close
        default: return nil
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

    override func mouseEntered(with event: NSEvent) { badge.isHidden = false }
    override func mouseExited(with event: NSEvent) { badge.isHidden = true }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Pointer: click or long-press edits, a drag past the threshold drags the file out

    override func mouseDown(with event: NSEvent) {
        endPress()
        guard wellRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        mouseDownEvent = event
        longPress = Task { [weak self] in
            try? await Task.sleep(for: Self.longPressDelay)
            guard let self, !Task.isCancelled, mouseDownEvent != nil else { return }
            endPress()
            onAction?(.edit)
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

    /// Forgets the press in progress and stops its long-press wait.
    func endPress() {
        longPress?.cancel()
        longPress = nil
        mouseDownEvent = nil
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        if let a = Self.action(forKey: event.keyCode, characters: event.charactersIgnoringModifiers, command: false) { onAction?(a) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command, let a = Self.action(forKey: event.keyCode, characters: event.charactersIgnoringModifiers?.lowercased(), command: true)
        else { return super.performKeyEquivalent(with: event) }
        onAction?(a)
        return true
    }
}
