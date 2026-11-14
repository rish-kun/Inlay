import AppKit

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let didRequestScreenCaptureKey = "didRequestScreenCaptureAccess"

    private var statusItem: NSStatusItem?

    override public init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snapline")

        // Task 13 replaces this menu.
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit Snapline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.didRequestScreenCaptureKey) {
            defaults.set(true, forKey: Self.didRequestScreenCaptureKey)
            CGRequestScreenCaptureAccess()
        }
    }
}
