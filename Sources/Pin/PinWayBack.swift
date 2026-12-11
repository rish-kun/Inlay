import AppKit

/// The ways back to a click-through pin, which can't be clicked: a global shortcut (⌥⌘P makes
/// every pin clickable again), and holding ⌘ over one, which makes it clickable until ⌘ is let go.
///
/// Both exist only while at least one pin is click-through. The shortcut is grabbed then and given
/// back after, so ⌥⌘P stays the frontmost app's the rest of the time (Finder's Show Path Bar, for
/// one). The event monitors are installed then too, and removed after: an idle Inlay runs nothing.
///
/// ⌘ needs no Accessibility permission: mouse events, which global monitors get without it, carry
/// the modifier flags, so moving the pointer with ⌘ held is seen whatever flagsChanged does. The
/// flagsChanged monitors only make a still pointer answer the moment ⌘ goes down or up.
@MainActor
public final class PinWayBack {
    public static let shortcutDisplay = "⌥⌘P"
    /// kVK_ANSI_P, and Carbon's optionKey | cmdKey.
    public static let keyCode: UInt32 = 35
    public static let carbonModifiers: UInt32 = 0x0800 | 0x0100

    /// Grabs the shortcut system-wide (HotkeyCenter.registerTemporary, set by the app); returns a
    /// token to give it back with, or nil when another app holds it.
    public var grab: ((@escaping @MainActor () -> Void) -> UInt32?)?
    public var release: ((UInt32) -> Void)?
    /// Called on the shortcut.
    var onShortcut: (() -> Void)?
    /// Called with the pointer (AppKit screen coordinates) and whether ⌘ is down, on every pointer
    /// move or modifier change while active.
    var onPointer: ((CGPoint, Bool) -> Void)?
    /// Tests run without event monitors (they need a running app).
    public var installsMonitors = true

    public private(set) var isActive = false
    /// The shortcut is held (nil: not needed, or another app has it).
    public private(set) var token: UInt32?
    private var monitors: [Any] = []

    public init() {}

    /// Installs or removes everything to match `needed` (some pin is click-through). Idempotent.
    public func update(needed: Bool) {
        guard needed != isActive else {
            // Retry a shortcut another app held when it was first wanted.
            if needed, token == nil { token = grab?({ [weak self] in self?.onShortcut?() }) }
            return
        }
        isActive = needed
        if needed {
            token = grab?({ [weak self] in self?.onShortcut?() })
            if installsMonitors { startMonitors() }
        } else {
            if let token { release?(token) }
            token = nil
            stopMonitors()
        }
    }

    private func startMonitors() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .mouseMoved, .leftMouseDragged]
        // Delivered on the main thread.
        let report: (NSEvent) -> Void = { [weak self] e in
            MainActor.assumeIsolated {
                self?.onPointer?(NSEvent.mouseLocation, e.modifierFlags.contains(.command))
            }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: report) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in report(e); return e }) { monitors.append(m) }
    }

    private func stopMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }
}
