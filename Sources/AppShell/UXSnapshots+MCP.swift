#if SNAPLINE_SELFTEST
import AppKit

/// `make uxshots ONLY=advanced`: the bottom of Settings ▸ Advanced, where "Use with MCP clients"
/// sits under the command-line rows, in light and dark. The pane scrolls, so it's scrolled to the
/// end first. Copy Config isn't pressed: that would write to the user's clipboard.
extension AppDelegate {
    func snapAdvancedCommandLine(write: (CGImage, String) -> Void, note: (String) -> Void) async {
        SettingsWindowController.show(hotkeys: hotkeys)
        SettingsWindowController.selectTabForSelfTest(5)   // Advanced
        for dark in [false, true] {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "Settings" }),
                  let pane = Self.advancedPane(in: w.contentView) else { return }
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try? await Task.sleep(for: .milliseconds(300))
            pane.layoutSubtreeIfNeeded()
            // Down to the note, without scrolling sideways (the button row is wider than the column).
            let noteRect = pane.mcpNote.convert(pane.mcpNote.bounds, to: pane)
            pane.scrollToVisible(NSRect(x: 0, y: noteRect.minY - 24, width: 1, height: noteRect.height + 48))
            try? await Task.sleep(for: .milliseconds(400))
            let name = "settings-advanced-mcp-\(dark ? "dark" : "light").png"
            if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, name)
                note("\(name) frame=\(w.frame) copy-enabled=\(pane.copyMCPConfig.isEnabled)")
            }
        }
        NSApp.windows.first { $0.title == "Settings" }?.close()
    }

    private static func advancedPane(in view: NSView?) -> AdvancedSettingsPane? {
        guard let view else { return nil }
        if let pane = view as? AdvancedSettingsPane { return pane }
        return view.subviews.lazy.compactMap { advancedPane(in: $0) }.first
    }
}
#endif
