import AppKit

/// One connected display. `appKitFrame` is in global AppKit points (bottom-left origin).
public struct DisplayInfo: Sendable, Equatable {
    public var id: CGDirectDisplayID
    public var appKitFrame: CGRect
    public var scale: CGFloat
    /// Height of the notch area at the top, from `NSScreen.safeAreaInsets.top`.
    public var safeTopInset: CGFloat

    public init(id: CGDirectDisplayID, appKitFrame: CGRect, scale: CGFloat, safeTopInset: CGFloat) {
        self.id = id
        self.appKitFrame = appKitFrame
        self.scale = scale
        self.safeTopInset = safeTopInset
    }

    @MainActor public init(screen: NSScreen) {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        self.init(id: number?.uint32Value ?? CGMainDisplayID(), appKitFrame: screen.frame,
                  scale: screen.backingScaleFactor, safeTopInset: screen.safeAreaInsets.top)
    }

    @MainActor public static func all() -> [DisplayInfo] {
        NSScreen.screens.map(DisplayInfo.init(screen:))
    }

    @MainActor public static func containingMouse() -> DisplayInfo {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        return DisplayInfo(screen: screen)
    }

    /// Height of the primary (menu-bar) screen, the pivot for AppKit ↔ CG conversion.
    @MainActor public static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// The display's bounds in global CoreGraphics points (top-left origin).
    public var cgBounds: CGRect { CGDisplayBounds(id) }
}
