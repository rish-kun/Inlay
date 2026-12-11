import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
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

/// How a new pin starts: Settings' defaults, or what `doc pin` asked for.
public struct PinOptions: Sendable, Equatable {
    public var opacity: CGFloat
    public var clickThrough: Bool
    public init(opacity: CGFloat = 1, clickThrough: Bool = false) {
        self.opacity = PinGeometry.clampedOpacity(opacity)
        self.clickThrough = clickThrough
    }
}

/// Keeps pins alive while they're on screen and lets them go (with their images) on close. Pins
/// are numbered p1, p2, … in the order they were made, for the menu bar and the `pin` commands.
@MainActor
public final class PinManager {
    public static let shared = PinManager()
    /// On screen, oldest first.
    public private(set) var pins: [PinWindowController] = []
    private var nextNumber = 1
    /// What a new pin starts with (set by the app from Settings).
    public var defaults: () -> PinOptions = { PinOptions() }
    private var override: PinOptions?
    /// What is on screen under `rect` (global CoreGraphics points, y down), without Inlay's own
    /// windows, for Difference. Nil: the app can't capture the screen, and Difference isn't offered.
    public var snapshotBelow: (@MainActor (CGRect) async -> CGImage?)?
    public let wayBack = PinWayBack()
    /// Tests make pins without putting them on screen.
    public var showsWindows = true

    public init() {
        wayBack.onShortcut = { [weak self] in self?.makeAllClickable() }
        wayBack.onPointer = { [weak self] p, command in self?.peek(at: p, command: command) }
    }

    public var count: Int { pins.count }

    public func pin(id: String) -> PinWindowController? { pins.first { $0.id == id } }

    /// Some pin ignores the mouse.
    public var anyClickThrough: Bool { pins.contains { $0.clickThrough } }

    /// Pins `image` at `screenRect` (its on-screen spot, AppKit coordinates) or centred under the cursor.
    @discardableResult
    public func pin(_ image: CGImage, scale: CGFloat, at screenRect: CGRect? = nil, actions: PinActions) -> PinWindowController {
        let options = override ?? defaults()
        let pin = PinWindowController(image: image, scale: scale, at: screenRect, actions: actions, options: options,
                                      id: "p\(nextNumber)", manager: self)
        nextNumber += 1
        pin.onClose = { [weak self, weak pin] in
            guard let self else { return }
            pins.removeAll { $0 === pin }
            syncWayBack()
        }
        pins.append(pin)
        if showsWindows { pin.showWindow(nil) }
        syncWayBack()
        return pin
    }

    /// Runs `body` (which pins something) with `options` instead of the defaults: `doc pin --opacity`.
    public func with(_ options: PinOptions, _ body: () -> Void) {
        override = options
        defer { override = nil }
        body()
    }

    public func closeAll() {
        for p in pins { p.close() }
    }

    /// The way-back shortcut: every pin takes the mouse again.
    public func makeAllClickable() {
        for p in pins where p.clickThrough { p.setClickThrough(false, announce: true) }
    }

    /// The shortcut and monitors exist exactly while some pin is click-through.
    func syncWayBack() {
        wayBack.update(needed: anyClickThrough)
    }

    /// ⌘ held over a click-through pin makes it clickable until ⌘ is let go or the pointer leaves.
    func peek(at p: CGPoint, command: Bool) {
        for pin in pins where pin.clickThrough {
            pin.setPeeking(command && (pin.window?.frame.contains(p) ?? false))
        }
    }
}

/// A borderless panel that can take keys (for Esc and ⌘W).
final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A floating pinned screenshot: drag to move, scroll to zoom, hover for its toolbar,
/// right-click for options. As a design overlay it can be see-through (10–100%), click-through
/// (the app under it takes the clicks), nudged a point at a time, locked in place, and shown as
/// its difference from what is under it.
@MainActor
public final class PinWindowController: NSWindowController, NSWindowDelegate {
    let image: CGImage
    let scale: CGFloat
    private let actions: PinActions
    /// p1, p2, …
    public let id: String
    private weak var manager: PinManager?
    var onClose: (() -> Void)?
    public private(set) var zoom: CGFloat = 1
    public private(set) var opacity: CGFloat
    public private(set) var clickThrough: Bool
    /// ⌘ is held over it while click-through: it takes the mouse for now.
    public private(set) var peeking = false
    /// Its position is fixed: no drag, nudge or pointer zoom (the CLI can still move it).
    public private(set) var locked = false
    /// Shown as |pin − screen under it|, so what lines up goes black and what doesn't shows.
    public private(set) var difference = false
    private let view: PinView
    private let menuPopover = SLPopover()
    private var differencePending: DispatchWorkItem?
    private var differenceGeneration = 0

    init(image: CGImage, scale: CGFloat, at screenRect: CGRect?, actions: PinActions, options: PinOptions = PinOptions(),
         id: String = "p0", manager: PinManager? = nil) {
        self.image = image
        self.scale = scale
        self.actions = actions
        self.id = id
        self.manager = manager
        opacity = options.opacity
        clickThrough = options.clickThrough
        let size = PinGeometry.size(imagePixels: CGSize(width: image.width, height: image.height), scale: scale, zoom: 1)
        let frame: CGRect
        if let screenRect {
            frame = CGRect(origin: screenRect.origin, size: size)
        } else {
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            let vf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
            frame = PinGeometry.centered(size, in: vf)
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
        view.onScroll = { [weak self] e in self?.scrolled(e) }
        view.onMagnify = { [weak self] factor, at in self?.zoom(by: factor, around: at) }
        view.onMenu = { [weak self] in self?.showMenu(relativeTo: nil) }
        view.onKey = { [weak self] e in self?.key(e) ?? false }
        view.onPointerEntered = { [weak self] in self?.scheduleDifference(after: 0) }
        view.toolbar.onAction = { [weak self] action, event in self?.perform(action, event: event) }
        applyLook()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Fades in, as the floating surfaces do. The image's opacity lives on its own layer (not the
    /// window's alpha), so the toolbar, the value pill and the click-through outline stay legible
    /// over a faint pin.
    public override func showWindow(_ sender: Any?) {
        guard let window else { return }
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SLFloatingSurface.fadeInDuration
            ctx.timingFunction = SLFloatingSurface.easeOut
            window.animator().alphaValue = 1
        }
    }

    #if SNAPLINE_SELFTEST
    /// Self-test: the pointer over the pin (its toolbar shows) and the zoom label up.
    public func hoverForSelfTest() {
        view.toolbar.setShown(true, animated: false)
        view.showBadge(PinGeometry.zoomLabel(zoom))
    }
    /// Self-test: the value pill showing `text`, without the pointer.
    public func badgeForSelfTest(_ text: String) { view.showBadge(text, seconds: 10) }
    public func peekForSelfTest(_ on: Bool) { setPeeking(on) }
    /// Self-test: its options menu open under the toolbar's options button, or shut again.
    public func menuForSelfTest() { showMenu(relativeTo: view.toolbar.optionsButton) }
    #endif

    public func windowWillClose(_ notification: Notification) {
        menuPopover.close()
        differencePending?.cancel()
        view.teardown()
        onClose?()
    }

    public func windowDidMove(_ notification: Notification) {
        // Dragging moves the window many times a second; refresh what's underneath once it settles.
        scheduleDifference(after: 0.25)
    }

    // MARK: State

    /// The global frame as the CLI gives it: points, origin top-left of the main display, y down.
    public var cliFrame: CGRect {
        PinGeometry.flipped(window?.frame ?? .zero, mainHeight: Self.mainHeight)
    }

    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Puts the pin's top-left at `p` (CLI coordinates).
    public func move(toCLIOrigin p: CGPoint) {
        guard let window else { return }
        let f = PinGeometry.flipped(CGRect(origin: p, size: window.frame.size), mainHeight: Self.mainHeight)
        window.setFrameOrigin(f.origin)
    }

    /// `announce`: show the value in the pin's pill (a human did it; the CLI stays quiet).
    public func setOpacity(_ o: CGFloat, announce: Bool) {
        opacity = PinGeometry.clampedOpacity(o)
        applyLook()
        if announce { badge(PinGeometry.opacityLabel(opacity)) }
    }

    public func setClickThrough(_ on: Bool, announce: Bool) {
        guard on != clickThrough else { return }
        clickThrough = on
        peeking = false
        if on {
            view.toolbar.setShown(false, animated: true)
            menuPopover.close()
        }
        applyLook()
        manager?.syncWayBack()
        guard announce else { return }
        if on {
            let shortcut = manager?.wayBack.token != nil ? "\(PinWayBack.shortcutDisplay) or " : ""
            badge("Click-through on. \(shortcut)hold ⌘ to grab it")
        } else {
            badge("Click-through off")
        }
    }

    public func setLocked(_ on: Bool, announce: Bool) {
        locked = on
        applyLook()
        if announce { badge(on ? "Position locked" : "Position unlocked") }
    }

    public func setDifference(_ on: Bool, announce: Bool) {
        guard on != difference else { return }
        guard !on || manager?.snapshotBelow != nil else { return }
        difference = on
        if on {
            scheduleDifference(after: 0)
        } else {
            differencePending?.cancel()
            differenceGeneration += 1
            view.showDifference(nil)
        }
        applyLook()
        if announce { badge(on ? "Difference on: matching pixels go black" : "Difference off") }
    }

    /// Mid-peek, the pin takes the mouse; the outline turns solid to say so.
    func setPeeking(_ on: Bool) {
        let on = on && clickThrough
        guard on != peeking else { return }
        peeking = on
        applyLook()
        if !on { view.toolbar.setShown(false, animated: true) }
    }

    /// Window and view to match the state. Opacity, the click-through outline and the shadow are
    /// all instant: they answer a key or a scroll, and a fade would lag behind the user's hand.
    private func applyLook() {
        guard let window else { return }
        window.ignoresMouseEvents = clickThrough && !peeking
        window.isMovableByWindowBackground = !locked
        // A shadow darkens what's under a see-through pin, which is exactly what is being compared.
        let shadow = opacity >= 1 && !clickThrough && !difference
        if window.hasShadow != shadow { window.hasShadow = shadow; window.invalidateShadow() }
        view.setImageOpacity(difference ? 1 : opacity)
        view.setCue(clickThrough ? (peeking ? .peeking : .clickThrough) : .none)
    }

    private func badge(_ text: String) {
        // A pin narrower than its message would clip the pill; the app's toast says it instead.
        if view.badgeFits(text) { view.showBadge(text) } else { Toast.show(text) }
    }

    // MARK: Zoom and scroll

    private func scrolled(_ e: NSEvent) {
        if e.modifierFlags.contains(.option) {
            // ⌥-scroll sets opacity. Some mice turn ⌥-scroll into a horizontal one; take whichever moved.
            let d = abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) ? e.scrollingDeltaY : e.scrollingDeltaX
            guard d != 0 else { return }
            setOpacity(PinGeometry.opacity(opacity, scrolledBy: d, precise: e.hasPreciseScrollingDeltas), announce: true)
            return
        }
        let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 120 : e.scrollingDeltaY / 10
        guard dy != 0, let window else { return }
        zoom(by: exp(dy), around: window.convertPoint(toScreen: e.locationInWindow))
    }

    /// Multiplies the zoom by `factor`, keeping the screen point `p` fixed.
    func zoom(by factor: CGFloat, around p: CGPoint) {
        if locked { badge("Position locked"); return }
        setZoom(PinGeometry.clampedZoom(zoom * factor), anchor: p)
    }

    func setZoom(_ z: CGFloat, anchor: CGPoint? = nil) {
        guard let window else { return }
        // Locked, it grows from its top-left corner, which stays where it was put.
        let a = locked ? CGPoint(x: window.frame.minX, y: window.frame.maxY)
            : anchor ?? CGPoint(x: window.frame.midX, y: window.frame.midY)
        zoom = PinGeometry.clampedZoom(z)
        let f = PinGeometry.frame(imagePixels: CGSize(width: image.width, height: image.height), scale: scale, zoom: zoom, anchor: a, oldFrame: window.frame)
        window.setFrame(f, display: true)
        view.showBadge(PinGeometry.zoomLabel(zoom))
        scheduleDifference(after: 0.25)
    }

    // MARK: Difference

    /// Captures what is under the pin (without it) and shows the difference. A snapshot, not live:
    /// it's refreshed on turning it on, after each move or zoom, and when the pointer comes over it.
    private func scheduleDifference(after delay: TimeInterval) {
        guard difference else { return }
        differencePending?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshDifference() } }
        differencePending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func refreshDifference() {
        guard difference, let snap = manager?.snapshotBelow, let window else { return }
        differenceGeneration += 1
        let generation = differenceGeneration
        let rect = PinGeometry.flipped(window.frame, mainHeight: Self.mainHeight)
        let image = image
        Task { [weak self] in
            let below = await snap(rect)
            guard let self, self.difference, self.differenceGeneration == generation else { return }
            guard let below, let diff = PinDifference.render(pin: image, below: below) else {
                self.setDifference(false, announce: false)
                self.badge("Difference needs Screen Recording permission")
                return
            }
            self.view.showDifference(diff)
        }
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
        case .options:
            showMenu(relativeTo: view.toolbar.optionsButton)
        case .close:
            close()
        }
    }

    /// The pin's options, as rows: its right-click menu, the toolbar's options button and its
    /// entry in the menu bar's Pins section all show these.
    public func menuRows() -> [SLMenuPanel.Row] {
        func opacityRow(_ percent: Int, key: String) -> SLMenuPanel.Row {
            .item(title: "Opacity \(percent)%", shortcut: key, checked: abs(opacity * 100 - CGFloat(percent)) < 0.5) { [weak self] in
                self?.setOpacity(CGFloat(percent) / 100, announce: true)
            }
        }
        var rows: [SLMenuPanel.Row] = [
            .item(title: "Edit", shortcut: nil, checked: nil) { [weak self] in self?.perform(.edit, event: nil) },
            .item(title: "Copy", shortcut: "⌘C", checked: nil) { [weak self] in self?.perform(.copy, event: nil) },
            .separator,
            .item(title: "Zoom 50%", shortcut: nil, checked: abs(zoom - 0.5) < 0.01) { [weak self] in self?.setZoom(0.5) },
            .item(title: "Zoom 100%", shortcut: nil, checked: abs(zoom - 1) < 0.01) { [weak self] in self?.setZoom(1) },
            .item(title: "Zoom 200%", shortcut: nil, checked: abs(zoom - 2) < 0.01) { [weak self] in self?.setZoom(2) },
            .separator,
            opacityRow(100, key: "0"), opacityRow(80, key: "8"), opacityRow(50, key: "5"), opacityRow(30, key: "3"),
            .separator,
            .item(title: "Click Through", shortcut: PinWayBack.shortcutDisplay, checked: clickThrough) { [weak self] in
                guard let self else { return }
                setClickThrough(!clickThrough, announce: true)
            },
            .item(title: "Lock Position", shortcut: nil, checked: locked) { [weak self] in
                guard let self else { return }
                setLocked(!locked, announce: true)
            },
        ]
        if manager?.snapshotBelow != nil {
            rows.append(.item(title: "Difference", shortcut: nil, checked: difference) { [weak self] in
                guard let self else { return }
                setDifference(!difference, announce: true)
            })
        }
        rows += [.separator, .item(title: "Close", shortcut: "⎋", checked: nil) { [weak self] in self?.close() }]
        return rows
    }

    private func showMenu(relativeTo anchor: NSView?) {
        if menuPopover.isShown { menuPopover.close(); return }
        let menu = SLMenuPanel(rows: menuRows())
        menu.onActivate = { [weak self] in self?.menuPopover.close() }
        menuPopover.show(content: menu, relativeTo: anchor ?? view.menuAnchor, edge: .below)
    }

    private func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = e.charactersIgnoringModifiers ?? ""
        if e.keyCode == 53 || (mods == .command && chars == "w") { close(); return true }
        if mods == .command && chars == "c" { perform(.copy, event: nil); return true }
        // The way-back shortcut toggles it here too, so one combination means "click-through".
        if mods == [.command, .option] && UInt32(e.keyCode) == PinWayBack.keyCode {
            setClickThrough(!clickThrough, announce: true)
            return true
        }
        if mods.isEmpty, chars.count == 1, let o = PinGeometry.opacity(forDigit: chars.first!) {
            setOpacity(o, announce: true)
            return true
        }
        if let d = PinGeometry.direction(keyCode: e.keyCode), mods.isSubset(of: .shift) {
            guard !locked, let window else { badge("Position locked"); return true }
            window.setFrameOrigin(PinGeometry.nudged(window.frame.origin, d, shift: mods == .shift))
            return true
        }
        return false
    }
}

/// |pin − what's under it|: black where they match, bright where they differ.
enum PinDifference {
    /// One context for the app's life: making one is the costly part of a render.
    static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(pin: CGImage, below: CGImage) -> CGImage? {
        let back = CIImage(cgImage: below)
        let front = CIImage(cgImage: pin).transformed(by: CGAffineTransform(scaleX: back.extent.width / CGFloat(pin.width),
                                                                            y: back.extent.height / CGFloat(pin.height)))
        let f = CIFilter.differenceBlendMode()
        f.inputImage = front
        f.backgroundImage = back
        guard let out = f.outputImage?.cropped(to: back.extent) else { return nil }
        return context.createCGImage(out, from: back.extent)
    }
}

/// The pin's content: the image on its own layer (drawn once; its opacity is the pin's) under the
/// floating surfaces' corners and hairline (`SLFloatingSurface`), the click-through outline, the
/// hover toolbar and a transient value pill, both on toast-style surfaces.
@MainActor
final class PinView: NSView {
    static let cornerRadius: CGFloat = 6
    enum Cue { case none, clickThrough, peeking }
    var onScroll: ((NSEvent) -> Void)?
    var onMagnify: ((CGFloat, CGPoint) -> Void)?
    var onMenu: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onPointerEntered: (() -> Void)?
    let toolbar = PinToolbar()
    let menuAnchor = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    private let image: CGImage
    private let imageLayer = CALayer()
    private let cueLayer = CAShapeLayer()
    private(set) var cue = Cue.none
    private let badgeLabel = SLLabel("", style: .body)
    private let badgePill = PinSurfaceView(cornerRadius: 11)
    private var hideBadge: DispatchWorkItem?

    init(image: CGImage, size: CGSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let l = layer!
        l.cornerRadius = Self.cornerRadius
        l.cornerCurve = .continuous
        l.masksToBounds = true
        imageLayer.contents = image
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        imageLayer.frame = bounds
        l.insertSublayer(imageLayer, at: 0)
        cueLayer.fillColor = nil
        cueLayer.lineDashPattern = [4, 3]
        cueLayer.isHidden = true
        l.insertSublayer(cueLayer, above: imageLayer)
        applyBorder()
        toolbar.setShown(false, animated: false)
        badgePill.isHidden = true
        badgePill.addSubview(badgeLabel)
        for v in [toolbar, badgePill, badgeLabel, menuAnchor] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(toolbar)
        addSubview(badgePill)
        addSubview(menuAnchor)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            badgePill.centerXAnchor.constraint(equalTo: centerXAnchor),
            badgePill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            badgePill.heightAnchor.constraint(equalToConstant: 22),
            badgeLabel.centerXAnchor.constraint(equalTo: badgePill.centerXAnchor),
            badgeLabel.centerYAnchor.constraint(equalTo: badgePill.centerYAnchor),
            badgePill.widthAnchor.constraint(equalTo: badgeLabel.widthAnchor, constant: 20),
            menuAnchor.leadingAnchor.constraint(equalTo: leadingAnchor),
            menuAnchor.topAnchor.constraint(equalTo: topAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) {
        toolbar.setShown(true, animated: true)
        onPointerEntered?()
    }
    override func mouseExited(with event: NSEvent) { toolbar.setShown(false, animated: true) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        layoutCue()
        CATransaction.commit()
    }

    func setImageOpacity(_ o: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.opacity = Float(o)
        CATransaction.commit()
    }

    /// The difference image in the image's place, or the image again (nil).
    func showDifference(_ diff: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = diff ?? image
        CATransaction.commit()
    }

    /// Click-through: a thin dashed outline in the accent colour, on the edge (where the hairline
    /// was) so it never covers the image's inside, where alignment is judged. Solid while ⌘ is held
    /// over it and it takes the mouse.
    func setCue(_ c: Cue) {
        cue = c
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cueLayer.isHidden = c == .none
        cueLayer.lineDashPattern = c == .peeking ? nil : [4, 3]
        applyBorder()
        layoutCue()
        CATransaction.commit()
    }

    private func layoutCue() {
        let w: CGFloat = 1
        cueLayer.lineWidth = w
        cueLayer.frame = bounds
        let r = bounds.insetBy(dx: w / 2, dy: w / 2)
        cueLayer.path = CGPath(roundedRect: r, cornerWidth: Self.cornerRadius - w / 2, cornerHeight: Self.cornerRadius - w / 2, transform: nil)
    }

    /// The floating surfaces' hairline: one device pixel, stronger under Increase Contrast. The
    /// click-through outline takes its place, so the edge never carries two lines.
    private func applyBorder() {
        layer?.borderWidth = cue == .none ? SLFloatingSurface.hairline(for: self) : 0
        let color = SLFloatingSurface.increaseContrast() ? SLFloatingSurface.contrastBorder : SLTheme.surfaceHairline
        layer?.borderColor = SLTheme.cgColor(color, in: self)
        cueLayer.strokeColor = SLTheme.cgColor(SLTheme.accent, in: self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBorder()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyBorder()
    }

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

    override func scrollWheel(with event: NSEvent) { onScroll?(event) }

    override func magnify(with event: NSEvent) {
        guard let window else { return }
        onMagnify?(1 + event.magnification, window.convertPoint(toScreen: event.locationInWindow))
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    /// The pill fits inside the pin with room to spare.
    func badgeFits(_ text: String) -> Bool {
        (text as NSString).size(withAttributes: [.font: SLTheme.bodyFont]).width + 20 + 16 <= bounds.width
    }

    /// Shows "150%" or "Opacity 40%" for a moment: a second, longer for a longer message (one-shot
    /// work item; nothing runs once it's hidden). A new value replaces the one showing in place.
    func showBadge(_ text: String, seconds: TimeInterval? = nil) {
        badgeLabel.text = text
        badgePill.isHidden = false
        setAccessibilityLabel(text)
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        hideBadge?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.badgePill.isHidden = true }
        hideBadge = item
        let time = seconds ?? min(3, max(1, Double(text.count) * 0.06))
        DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: item)
    }

    func teardown() {
        hideBadge?.cancel()
        imageLayer.contents = nil
    }
}

/// A view drawn as a toast-style floating surface (`SLFloatingSurface`) filling its bounds; its
/// shadows spill past them.
@MainActor
class PinSurfaceView: NSView {
    let surface: SLFloatingSurface

    init(cornerRadius: CGFloat) {
        surface = SLFloatingSurface(cornerRadius: cornerRadius)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(surface.stage)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.setFrame(bounds, in: bounds, morphingFrom: nil)
        surface.applyColors(for: self)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        surface.applyColors(for: self)
    }
}

/// The hover toolbar: drag out, edit, copy, options, close.
@MainActor
final class PinToolbar: PinSurfaceView {
    enum Action { case drag, edit, copy, options, close }
    var onAction: ((Action, NSEvent?) -> Void)?
    private(set) var isShown = true
    /// Opens the pin's options (opacity, click-through, lock, difference) under itself.
    private(set) var optionsButton: NSView!

    init() {
        super.init(cornerRadius: 9)
        let drag = DragButton()
        drag.onDrag = { [weak self] e in self?.onAction?(.drag, e) }
        let items: [(SLIcon, String, Action)] = [(.edit, "Edit", .edit), (.copy, "Copy", .copy),
                                                 (.more, "Opacity, click-through and more", .options), (.close, "Close", .close)]
        let buttons: [NSView] = [drag] + items.map { icon, tip, action in
            let b = SLIconButton(icon: icon, toolTip: tip, side: 22, iconSide: 15)
            b.tint = SLTheme.label
            b.onPress = { [weak self] in self?.onAction?(action, nil) }
            if action == .options { optionsButton = b }
            return b
        }
        let row = NSStackView(views: buttons)
        row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 5)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Fades in or out with the pointer (quicker in than out, as the card's overlay does); hidden,
    /// it takes no clicks.
    func setShown(_ on: Bool, animated: Bool) {
        guard on != isShown else { return }
        isShown = on
        if on { isHidden = false }
        guard animated else { alphaValue = on ? 1 : 0; isHidden = !on; return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = on ? 0.12 : 0.2
            ctx.timingFunction = SLFloatingSurface.easeOut
            animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isShown { self.isHidden = true } }
        })
    }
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
        SLIcon.drag.draw(in: bounds.insetBy(dx: 3.5, dy: 3.5), color: SLTheme.label, context: ctx)
    }
}
