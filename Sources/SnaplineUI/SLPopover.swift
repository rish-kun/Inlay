import AppKit

/// Popover content that takes the keyboard while shown. The popover's panel never becomes
/// key, so the popover hands it the key-downs meant for its parent window.
@MainActor
public protocol SLPopoverKeyHandling: AnyObject {
    /// Returns true when the key was used (it then goes no further).
    func popoverKeyDown(_ event: NSEvent) -> Bool
}

/// A lightweight popover: a borderless child panel with Snapline's rounded chrome.
/// Outside-click and key monitors exist only while it's shown (nothing runs when idle); they
/// go when it closes, when its parent window closes or stops being key, or when the popover
/// itself is freed. It takes keys only while its parent window (or its own panel) is key.
///
/// A parent that can never be key (the menu-bar item's window) has nothing to scope keys to:
/// then the popover takes keys while Snapline is active, and closes when Snapline stops being
/// active. Opened while another app is active, its panel takes the keyboard itself, as a menu
/// does, without activating Snapline.
@MainActor
public final class SLPopover {
    public enum Edge: Sendable { case below, above }

    private var panel: NSPanel?
    private weak var parent: NSWindow?
    private var content: NSView?
    private var monitors: [Any] = []
    private var parentObservers: [NSObjectProtocol] = []
    /// False for a parent that can't become key (a status item's window).
    private var parentTakesKey = true
    /// Whether Snapline is the active app (tests replace it).
    var isAppActive: () -> Bool = { NSApp.isActive }
    public var onClose: (() -> Void)?
    public var isShown: Bool { panel != nil }
    /// Event monitors and observers currently installed (for tests).
    var installedHooks: Int { monitors.count + parentObservers.count }
    /// The popover's window while shown (for tests).
    var window: NSWindow? { panel }

    public init() {}

    isolated deinit { tearDown() }

    /// Where a popover `size` big goes beside `anchor` (screen points): its leading edge under (or
    /// over) the anchor's, or, where that would reach past the parent window's right side (the
    /// options panel's "…"), its trailing edge at the anchor's, as a menu does; kept on screen.
    nonisolated static func origin(size: NSSize, anchor: CGRect, edge: Edge, parent: CGRect, visible: CGRect?) -> CGPoint {
        var origin = CGPoint(x: anchor.minX, y: edge == .below ? anchor.minY - size.height - 4 : anchor.maxY + 4)
        if origin.x + size.width > parent.maxX { origin.x = max(anchor.maxX - size.width, parent.minX) }
        if let visible {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        }
        return origin
    }

    /// Shows `content` beside `rect` of `anchor` (its bounds when nil). A click on that rect is
    /// left to the anchor's own handler, so pressing the anchor again can toggle the popover shut.
    public func show(content: NSView, relativeTo anchor: NSView, rect: NSRect? = nil, edge: Edge = .below) {
        close()
        guard let parent = anchor.window else { return }
        let padding: CGFloat = 6
        let size = content.fittingSize
        let frameSize = NSSize(width: size.width + 2 * padding, height: size.height + 2 * padding)

        let chrome = PopoverChrome(frame: NSRect(origin: .zero, size: frameSize))
        content.frame = NSRect(x: padding, y: padding, width: size.width, height: size.height)
        chrome.addSubview(content)

        parentTakesKey = parent.canBecomeKey
        let frame = NSRect(origin: .zero, size: frameSize), style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        let p = parentTakesKey ? NSPanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            : KeyablePanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.contentView = chrome
        p.appearance = parent.appearance   // a window set to dark or light keeps its popovers so

        let anchorRect = rect ?? anchor.bounds
        let anchorOnScreen = parent.convertToScreen(anchor.convert(anchorRect, to: nil))
        p.setFrameOrigin(Self.origin(size: frameSize, anchor: anchorOnScreen, edge: edge, parent: parent.frame, visible: parent.screen?.visibleFrame))
        parent.addChildWindow(p, ordered: .above)
        // Fades in, as the toast does (at once under Reduce Motion).
        if !SLFloatingSurface.reduceMotion() {
            p.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = SLFloatingSurface.fadeInDuration
                ctx.timingFunction = SLFloatingSurface.easeOut
                p.animator().alphaValue = 1
            }
        }
        p.orderFront(nil)
        let takesKeyboard = !parentTakesKey && !isAppActive()
        if takesKeyboard { p.makeKey() }
        panel = p
        self.parent = parent
        self.content = content

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self, weak anchor] e in
            guard let self, let panel = self.panel else { return e }
            if e.type == .keyDown { return self.keyDown(e) }
            if let anchor, e.window === anchor.window, anchorRect.contains(anchor.convert(e.locationInWindow, from: nil)) { return e }
            if e.window !== panel { self.close() }
            return e
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
        // ⌘W on the parent must not leave the panel or its monitors behind, and a popover
        // whose window went to the background (another window or app came forward) goes too.
        var closers: [(Notification.Name, AnyObject)] = [(NSWindow.willCloseNotification, parent)]
        if parentTakesKey {
            closers.append((NSWindow.didResignKeyNotification, parent))
        } else {
            closers.append((NSApplication.didResignActiveNotification, NSApp))
            if takesKeyboard { closers.append((NSWindow.didResignKeyNotification, p)) }
        }
        for (name, object) in closers {
            parentObservers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    /// A key-down from the local monitor: Esc closes and the content may take the key, but only
    /// while the parent window (or the panel) is key, or, for a parent that can't be key, while
    /// Snapline is active; keys meant for other windows pass through. Any other key without ⌘
    /// stops here too, as in a menu: a letter typed at an open list never reaches the window
    /// underneath (where it would pick a tool). ⌘ shortcuts still go on to the menu bar.
    /// Returns the event to deliver on, or nil when the popover used it.
    func keyDown(_ e: NSEvent) -> NSEvent? {
        guard let panel, panel.isKeyWindow || (parentTakesKey ? parent?.isKeyWindow == true : isAppActive()) else { return e }
        if e.keyCode == 53 { close(); return nil }
        if let keys = content as? SLPopoverKeyHandling, keys.popoverKeyDown(e) { return nil }
        return e.modifierFlags.contains(.command) ? e : nil
    }

    public func close() {
        if tearDown() { onClose?() }
    }

    /// Removes the monitors, the parent observer and the panel; true if the panel was showing.
    @discardableResult
    private func tearDown() -> Bool {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        parentObservers.forEach(NotificationCenter.default.removeObserver)
        parentObservers = []
        parent = nil
        content = nil
        guard let p = panel else { return false }
        panel = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
        return true
    }
}

/// The panel for a popover whose parent can't be key, so it can take the keyboard itself.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The toast's surface (`SLFloatingSurface`): its fill, a one-pixel hairline, 10 pt corners.
private final class PopoverChrome: NSView {
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let hairline = SLFloatingSurface.hairline(for: self)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: hairline / 2, dy: hairline / 2), xRadius: 10, yRadius: 10)
        SLTheme.toastBackground.setFill()
        path.fill()
        (SLFloatingSurface.increaseContrast() ? SLFloatingSurface.contrastBorder : SLTheme.toastBorder).setStroke()
        path.lineWidth = hairline
        path.stroke()
    }
}
