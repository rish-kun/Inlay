import AppKit
import Editor
import SnaplineUI

/// What a pin can ask the app to do.
public struct PinActions {
    public var edit: @MainActor (CGImage, CGFloat) -> Void
    public var fileName: @MainActor () -> String
    public init(edit: @escaping @MainActor (CGImage, CGFloat) -> Void, fileName: @escaping @MainActor () -> String) {
        self.edit = edit
        self.fileName = fileName
    }
}

/// Keeps pins alive while they're on screen and lets them go (with their images) on close.
@MainActor
public final class PinManager {
    public static let shared = PinManager()
    private var pins: [ObjectIdentifier: PinWindowController] = [:]

    public var count: Int { pins.count }

    /// Pins `image` at `screenRect` (its on-screen spot, AppKit coordinates) or centred under the cursor.
    @discardableResult
    public func pin(_ image: CGImage, scale: CGFloat, at screenRect: CGRect? = nil, actions: PinActions) -> PinWindowController {
        let pin = PinWindowController(image: image, scale: scale, at: screenRect, actions: actions)
        let key = ObjectIdentifier(pin)
        pin.onClose = { [weak self] in self?.pins[key] = nil }
        pins[key] = pin
        pin.showWindow(nil)
        return pin
    }
}

/// A borderless panel that can take keys (for Esc and ⌘W).
final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A floating pinned screenshot: drag to move, scroll to zoom, hover for its toolbar,
/// right-click for options.
@MainActor
public final class PinWindowController: NSWindowController, NSWindowDelegate {
    let image: CGImage
    let scale: CGFloat
    private let actions: PinActions
    var onClose: (() -> Void)?
    private(set) var zoom: CGFloat = 1
    private(set) var semiTransparent = false
    private let view: PinView
    private let menuPopover = SLPopover()

    init(image: CGImage, scale: CGFloat, at screenRect: CGRect?, actions: PinActions) {
        self.image = image
        self.scale = scale
        self.actions = actions
        let size = PinGeometry.size(imagePixels: CGSize(width: image.width, height: image.height), scale: scale, zoom: 1)
        let frame: CGRect
        if let screenRect {
            frame = CGRect(origin: screenRect.origin, size: size)
        } else {
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            let vf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
            frame = CGRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2, width: size.width, height: size.height)
        }
        let panel = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        view = PinView(image: image, size: frame.size)
        panel.contentView = view
        super.init(window: panel)
        panel.delegate = self
        view.onScroll = { [weak self] delta, at in self?.zoom(by: delta, around: at) }
        view.onMenu = { [weak self] in self?.showMenu() }
        view.onKey = { [weak self] e in self?.key(e) ?? false }
        view.toolbar.onAction = { [weak self] action, event in self?.perform(action, event: event) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override func showWindow(_ sender: Any?) {
        window?.orderFrontRegardless()
    }

    public func windowWillClose(_ notification: Notification) {
        view.teardown()
        onClose?()
    }

    // MARK: Zoom

    /// Multiplies the zoom by `factor`, keeping the screen point `p` fixed.
    func zoom(by factor: CGFloat, around p: CGPoint) {
        setZoom(PinGeometry.clampedZoom(zoom * factor), anchor: p)
    }

    func setZoom(_ z: CGFloat, anchor: CGPoint? = nil) {
        guard let window else { return }
        let a = anchor ?? CGPoint(x: window.frame.midX, y: window.frame.midY)
        zoom = PinGeometry.clampedZoom(z)
        let f = PinGeometry.frame(imagePixels: CGSize(width: image.width, height: image.height), scale: scale, zoom: zoom, anchor: a, oldFrame: window.frame)
        window.setFrame(f, display: true)
        view.showZoom(PinGeometry.zoomLabel(zoom))
    }

    // MARK: Actions

    private func perform(_ action: PinToolbar.Action, event: NSEvent?) {
        switch action {
        case .drag:
            if let event { DragOutSession.begin(image: image, fileName: actions.fileName(), from: view, event: event) }
        case .edit:
            actions.edit(image, scale)
            close()
        case .copy:
            let img = image
            Task { await Output.copy(img); Toast.show("Copied") }
        case .close:
            close()
        }
    }

    private func showMenu() {
        if menuPopover.isShown { menuPopover.close(); return }
        let menu = SLMenuPanel(rows: [
            .item(title: "Edit", shortcut: nil, checked: nil) { [weak self] in self?.perform(.edit, event: nil) },
            .item(title: "Copy", shortcut: "⌘C", checked: nil) { [weak self] in self?.perform(.copy, event: nil) },
            .separator,
            .item(title: "50%", shortcut: nil, checked: abs(zoom - 0.5) < 0.01) { [weak self] in self?.setZoom(0.5) },
            .item(title: "100%", shortcut: nil, checked: abs(zoom - 1) < 0.01) { [weak self] in self?.setZoom(1) },
            .item(title: "200%", shortcut: nil, checked: abs(zoom - 2) < 0.01) { [weak self] in self?.setZoom(2) },
            .separator,
            .item(title: "Semi-transparent", shortcut: nil, checked: semiTransparent) { [weak self] in self?.toggleTransparency() },
            .separator,
            .item(title: "Close", shortcut: "⎋", checked: nil) { [weak self] in self?.close() },
        ])
        menu.onActivate = { [weak self] in self?.menuPopover.close() }
        menuPopover.show(content: menu, relativeTo: view.menuAnchor, edge: .below)
    }

    func toggleTransparency() {
        semiTransparent.toggle()
        window?.alphaValue = semiTransparent ? 0.5 : 1
    }

    private func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if e.keyCode == 53 || (mods == .command && e.charactersIgnoringModifiers == "w") { close(); return true }
        if mods == .command && e.charactersIgnoringModifiers == "c" { perform(.copy, event: nil); return true }
        return false
    }
}

/// The pin's content: the image as layer contents (drawn once), a thin border, the hover
/// toolbar and a transient zoom label.
@MainActor
final class PinView: NSView {
    var onScroll: ((CGFloat, CGPoint) -> Void)?
    var onMenu: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    let toolbar = PinToolbar()
    let menuAnchor = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    private let zoomLabel = SLLabel("", style: .hud)
    private let zoomPill = NSView()
    private var hideZoom: DispatchWorkItem?

    init(image: CGImage, size: CGSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let l = layer!
        l.contents = image
        l.contentsGravity = .resize
        l.magnificationFilter = .linear
        l.minificationFilter = .trilinear
        l.borderWidth = 1
        l.borderColor = SLTheme.cardBorder.cgColor
        toolbar.isHidden = true
        zoomPill.wantsLayer = true
        zoomPill.layer?.backgroundColor = SLTheme.hudBackground.cgColor
        zoomPill.layer?.cornerRadius = 11
        zoomPill.isHidden = true
        zoomPill.addSubview(zoomLabel)
        for v in [toolbar, zoomPill, zoomLabel, menuAnchor] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(toolbar)
        addSubview(zoomPill)
        addSubview(menuAnchor)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            zoomPill.centerXAnchor.constraint(equalTo: centerXAnchor),
            zoomPill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            zoomPill.heightAnchor.constraint(equalToConstant: 22),
            zoomLabel.centerXAnchor.constraint(equalTo: zoomPill.centerXAnchor),
            zoomLabel.centerYAnchor.constraint(equalTo: zoomPill.centerYAnchor),
            zoomPill.widthAnchor.constraint(equalTo: zoomLabel.widthAnchor, constant: 20),
            menuAnchor.leadingAnchor.constraint(equalTo: leadingAnchor),
            menuAnchor.topAnchor.constraint(equalTo: topAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { toolbar.isHidden = false }
    override func mouseExited(with event: NSEvent) { toolbar.isHidden = true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        // Open the menu where the click was.
        let p = convert(event.locationInWindow, from: nil)
        menuAnchor.setFrameOrigin(CGPoint(x: p.x, y: p.y - 1))
        menuAnchor.removeFromSuperview()
        menuAnchor.translatesAutoresizingMaskIntoConstraints = true
        menuAnchor.frame = NSRect(x: p.x, y: p.y, width: 1, height: 1)
        addSubview(menuAnchor)
        onMenu?()
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 120 : event.scrollingDeltaY / 10
        guard dy != 0, let window else { return }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        onScroll?(exp(dy), p)
    }

    override func magnify(with event: NSEvent) {
        guard let window else { return }
        onScroll?(1 + event.magnification, window.convertPoint(toScreen: event.locationInWindow))
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    /// Shows "150%" for a second (one-shot work item; nothing runs once it's hidden).
    func showZoom(_ text: String) {
        zoomLabel.text = text
        zoomPill.isHidden = false
        hideZoom?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.zoomPill.isHidden = true }
        hideZoom = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
    }

    func teardown() {
        hideZoom?.cancel()
        layer?.contents = nil
    }
}

/// The hover toolbar: drag out, edit, copy, close.
@MainActor
final class PinToolbar: NSView {
    enum Action { case drag, edit, copy, close }
    var onAction: ((Action, NSEvent?) -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = SLTheme.hudBackground.cgColor
        layer?.cornerRadius = 8
        let drag = DragButton()
        drag.onDrag = { [weak self] e in self?.onAction?(.drag, e) }
        let buttons: [NSView] = [drag] + [(SLIcon.edit, "Edit", Action.edit), (.copy, "Copy", .copy), (.close, "Close", .close)].map { icon, tip, action in
            let b = SLIconButton(icon: icon, toolTip: tip, side: 22, iconSide: 15)
            b.tint = SLTheme.hudText
            b.onPress = { [weak self] in self?.onAction?(action, nil) }
            return b
        }
        let row = NSStackView(views: buttons)
        row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The toolbar's drag-out grip: dragging it starts a file drag of the image.
@MainActor
final class DragButton: SLControl {
    var onDrag: ((NSEvent) -> Void)?
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        toolTip = "Drag the image into another app"
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }
    override func mouseDragged(with event: NSEvent) { onDrag?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        SLIcon.drag.draw(in: bounds.insetBy(dx: 3.5, dy: 3.5), color: SLTheme.hudText, context: ctx)
    }
}
