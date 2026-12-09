import AppKit

/// Base for Inlay's custom-drawn controls: hover/press tracking, enabled state,
/// appearance-change redraws and a press callback.
open class SLControl: NSView {
    public var isEnabled = true { didSet { needsDisplay = true } }
    public var onPress: (() -> Void)?
    /// The mouse went down on the control (before `onPress`, which waits for the release).
    public var onPressBegan: (() -> Void)?

    public private(set) var isHovered = false
    public private(set) var isPressed = false
    private var tracking: NSTrackingArea?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    open override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    open override var mouseDownCanMoveWindow: Bool { false }

    /// In a window with a full-size content view, the title bar's drag region is moved by the
    /// window server, and AppKit leaves out of it only the rects views report here; a plain
    /// `NSView` reports none, whatever `mouseDownCanMoveWindow` says (`NSControl` reports its
    /// bounds). So without this, a press-and-drag on a control in the title bar (the editor's
    /// toolbar) moves the window instead of reaching the control. The undocumented hook AppKit's
    /// own controls use; if it ever goes, only that title-bar dragging comes back.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    open func opaqueRectForWindowMoveWhenInTitlebar() -> NSRect {
        mouseDownCanMoveWindow ? .zero : bounds
    }

    open override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
        super.updateTrackingAreas()
    }

    open override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    open override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }

    open override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
        onPressBegan?()
    }

    /// Lets go of a press without acting on it (a drag took the mouse over, say).
    public func cancelPress() {
        guard isPressed else { return }
        isPressed = false
        needsDisplay = true
    }

    open override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { performPress() }
    }

    /// Activates the control as if clicked.
    open func performPress() {
        guard isEnabled else { return }
        onPress?()
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Fill colour for the current hover/press state, or nil when idle.
    public func stateFill(idle: NSColor? = nil) -> NSColor? {
        guard isEnabled else { return idle }
        if isPressed { return SLTheme.controlPressed }
        if isHovered { return SLTheme.controlHover }
        return idle
    }

    /// The control has the keyboard's focus in a view that moves it by hand (a popover's Tab):
    /// it draws a focus ring (`drawKeyFocusRing`).
    public var showsKeyFocus = false { didSet { needsDisplay = true } }

    /// Strokes the focus ring around `path` while `showsKeyFocus`.
    public func drawKeyFocusRing(_ path: NSBezierPath) {
        guard showsKeyFocus else { return }
        SLTheme.focusRing.setStroke()
        let ring = path.copy() as! NSBezierPath
        ring.lineWidth = 2.5
        ring.stroke()
    }

    /// A choice control (radio buttons, tiles) takes the keyboard when Full Keyboard Access is on,
    /// as AppKit's own do: Tab reaches it, the arrows move its choice.
    var takesKeyboardChoice: Bool { isEnabled && (NSApp?.isFullKeyboardAccessEnabled ?? false) }

    /// The step an arrow key moves a choice: ← ↑ back, → ↓ on; nil for any other key.
    static func arrowStep(_ event: NSEvent) -> Int? {
        switch event.keyCode {
        case 123, 126: -1
        case 124, 125: 1
        default: nil
        }
    }

    // MARK: Accessibility

    /// What VoiceOver calls the control; nil keeps it out of the accessibility tree. Buttons, pop-up
    /// buttons, checkboxes and radio buttons press through `accessibilityPerformPress`; sliders and
    /// groups override more.
    open var accessibilityKind: NSAccessibility.Role? { nil }

    open override func isAccessibilityElement() -> Bool { accessibilityKind != nil }
    open override func accessibilityRole() -> NSAccessibility.Role? { accessibilityKind ?? super.accessibilityRole() }
    open override func accessibilityLabel() -> String? { super.accessibilityLabel() ?? toolTip }
    open override func isAccessibilityEnabled() -> Bool { isEnabled }

    open override func accessibilityPerformPress() -> Bool {
        guard let kind = accessibilityKind, [.button, .popUpButton, .checkBox, .radioButton].contains(kind), isEnabled else { return false }
        performPress()
        return true
    }
}
