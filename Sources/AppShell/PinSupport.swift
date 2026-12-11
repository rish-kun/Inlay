import AppKit
import Pin
import ScreenCaptureKit

/// What pins need from the app: Settings' defaults for a new pin, the global shortcut that brings
/// click-through pins back (grabbed only while one exists), and a snapshot of the screen under a
/// pin for Difference.
@MainActor
enum PinSupport {
    static func install(hotkeys: HotkeyCenter, settings: Settings) {
        let m = PinManager.shared
        m.defaults = { settings.pinDefaults }
        m.wayBack.grab = { [weak hotkeys] action in
            hotkeys?.registerTemporary(keyCode: PinWayBack.keyCode, modifiers: PinWayBack.carbonModifiers, action)
        }
        m.wayBack.release = { [weak hotkeys] id in hotkeys?.unregisterTemporary(id) }
        m.snapshotBelow = { rect in await snapshot(below: rect) }
    }

    /// The screen in `rect` (global points, y down) as it is without any of Inlay's windows, at
    /// the display's pixel scale. Nil without Screen Recording permission (never asked for here:
    /// Difference is a convenience, and the capture commands already ask).
    nonisolated static func snapshot(below rect: CGRect) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess(), rect.width >= 1, rect.height >= 1,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(centre) }) ?? content.displays.first else { return nil }
        let inlay = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: inlay, exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
