import AppKit

/// Input from an overlay panel, in display-local points. `delta` is the device's own movement
/// (y up), which the cursor warps of ⌘ precision mode don't add to. Pointer events carry the
/// modifier keys held (Shift, ⌘, ⌥), so a change missed while another window was key is caught up.
enum OverlayInput {
    case down(CGPoint, flags: NSEvent.ModifierFlags)
    case dragged(CGPoint, flags: NSEvent.ModifierFlags, delta: CGVector)
    case up(CGPoint, flags: NSEvent.ModifierFlags)
    case moved(CGPoint, delta: CGVector, flags: NSEvent.ModifierFlags)
    /// `characters`: what the key types on the user's layout, ignoring modifiers (letters are matched by it).
    case key(code: UInt16, characters: String?, flags: NSEvent.ModifierFlags, isRepeat: Bool)
    case keyUp(code: UInt16)
    case flags(NSEvent.ModifierFlags)
    /// The panel stopped being key (another window, or another app, took the keyboard): keys
    /// held now may come up unseen.
    case resigned
}

/// A borderless, non-activating, full-screen panel: focus never leaves the user's app.
@MainActor
final class OverlayPanel: NSPanel {
    let overlayView = OverlayView()

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        contentView = overlayView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        overlayView.onInput?(.resigned)
    }
}

/// Layer-hosting view: draws nothing itself, only forwards input.
@MainActor
final class OverlayView: NSView {
    var onInput: ((OverlayInput) -> Void)?
    /// The pointer over this panel: the overlay sets it per mode.
    var cursor: NSCursor = NSCursor.crosshair
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.actions = ["sublayers": NSNull(), "contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        // .activeAlways: hover (loupe, window highlight) works on panels that aren't key.
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }

    private func local(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private static func held(_ e: NSEvent) -> NSEvent.ModifierFlags { e.modifierFlags.intersection([.shift, .command, .option]) }

    override func mouseDown(with e: NSEvent) { onInput?(.down(local(e), flags: Self.held(e))) }
    override func mouseDragged(with e: NSEvent) {
        onInput?(.dragged(local(e), flags: Self.held(e), delta: CGVector(dx: e.deltaX, dy: -e.deltaY)))
    }
    override func mouseUp(with e: NSEvent) { onInput?(.up(local(e), flags: Self.held(e))) }
    override func mouseMoved(with e: NSEvent) { onInput?(.moved(local(e), delta: CGVector(dx: e.deltaX, dy: -e.deltaY), flags: Self.held(e))) }
    override func flagsChanged(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.flags(Self.held(e)))
    }

    override func keyDown(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.key(code: e.keyCode, characters: e.charactersIgnoringModifiers, flags: e.modifierFlags, isRepeat: e.isARepeat))
    }

    override func keyUp(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.keyUp(code: e.keyCode))
    }

    // MARK: Accessibility

    /// The all-in-one mode bar on this display, for VoiceOver (nil, or returning nil: no bar up).
    /// Asked only by accessibility queries, never while drawing.
    var modeBarItems: (() -> ModeBarAccessibility.Snapshot?)?
    /// Presses a bar button (VoiceOver's press), as a click on it would.
    var onModeBarPress: ((ModeBarItem) -> Void)?
    /// The bar's elements, made on the first accessibility query, one per button for the run.
    private var barElements: [ModeBarItem: ModeBarElement] = [:]

    private func barElement(_ item: ModeBarItem) -> ModeBarElement {
        if let e = barElements[item] { return e }
        let e = ModeBarElement(item: item, host: self)
        barElements[item] = e
        return e
    }

    override func accessibilityChildren() -> [Any]? {
        let own = super.accessibilityChildren() ?? []
        guard let bar = modeBarItems?() else { return own }
        return own + bar.items.map { barElement($0.item) }
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let button: ModeBarElement? = MainActor.assumeIsolated {
            guard let bar = modeBarItems?(), let hit = bar.items.first(where: { screenRect($0.frame).contains(point) }) else { return nil }
            return barElement(hit.item)
        }
        return button ?? super.accessibilityHitTest(point)
    }

    /// `r` (view points) on screen.
    func screenRect(_ r: CGRect) -> CGRect {
        guard let window else { return r }
        return window.convertToScreen(convert(r, to: nil))
    }

    /// The bar's state changed: VoiceOver, if it has asked for the buttons, rereads them.
    func modeBarChanged() {
        for e in barElements.values { NSAccessibility.post(element: e, notification: .valueChanged) }
    }

    /// The run is over: no bar to report, and its elements go.
    func clearModeBarAccessibility() {
        modeBarItems = nil
        onModeBarPress = nil
        barElements = [:]
    }

    /// Ignore synthetic keystrokes other apps post (e.g. a clipboard tool's ⌘C, macshot #477).
    static func isRealKeyboardEvent(_ e: NSEvent) -> Bool {
        guard let cg = e.cgEvent else { return true }
        return cg.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue)
    }
}
