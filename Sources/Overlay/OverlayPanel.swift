import AppKit

/// Input from an overlay panel, in display-local points. `delta` is the device's own movement
/// (y up), which the cursor warps of ⌘ precision mode don't add to.
enum OverlayInput {
    case down(CGPoint)
    case dragged(CGPoint, shift: Bool, delta: CGVector)
    case up(CGPoint)
    case moved(CGPoint, delta: CGVector)
    case key(code: UInt16, flags: NSEvent.ModifierFlags, isRepeat: Bool)
    case keyUp(code: UInt16)
    case flags(NSEvent.ModifierFlags)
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

    override func mouseDown(with e: NSEvent) { onInput?(.down(local(e))) }
    override func mouseDragged(with e: NSEvent) {
        onInput?(.dragged(local(e), shift: e.modifierFlags.contains(.shift), delta: CGVector(dx: e.deltaX, dy: -e.deltaY)))
    }
    override func mouseUp(with e: NSEvent) { onInput?(.up(local(e))) }
    override func mouseMoved(with e: NSEvent) { onInput?(.moved(local(e), delta: CGVector(dx: e.deltaX, dy: -e.deltaY))) }
    override func flagsChanged(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.flags(e.modifierFlags.intersection([.shift, .command, .option])))
    }

    override func keyDown(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.key(code: e.keyCode, flags: e.modifierFlags, isRepeat: e.isARepeat))
    }

    override func keyUp(with e: NSEvent) {
        guard Self.isRealKeyboardEvent(e) else { return }
        onInput?(.keyUp(code: e.keyCode))
    }

    /// Ignore synthetic keystrokes other apps post (e.g. a clipboard tool's ⌘C, macshot #477).
    static func isRealKeyboardEvent(_ e: NSEvent) -> Bool {
        guard let cg = e.cgEvent else { return true }
        return cg.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue)
    }
}
