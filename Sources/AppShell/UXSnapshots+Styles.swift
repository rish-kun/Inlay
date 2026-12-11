#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging

/// `make uxshots ONLY=styles`: per-app styles. Settings ▸ Styles with a few apps (pinned, learned,
/// learning, not learning) and empty, and the "Using your … style" toast with Undo over an editor
/// whose capture just got its app's style, each in light and dark. The store is a sample in memory:
/// nothing the user has learned is read or changed.
extension AppDelegate {
    func snapStyles(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        var clock = Date(timeIntervalSince1970: 2_000_000_000)
        let sample = AppStyles(file: nil, now: { clock })
        let safari = SourceApp(bundleID: "com.apple.Safari", name: "Safari")
        let xcode = SourceApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        let notes = SourceApp(bundleID: "com.apple.Notes", name: "Notes")
        let preview = SourceApp(bundleID: "com.apple.Preview", name: "Preview")
        var device = Backdrop(fill: Backdrop.gradientPresets[2], padding: 64)
        device.device = DeviceFrame(.laptop)
        let graphite = AppStyle(backdrop: Backdrop(fill: Backdrop.gradientPresets[11], padding: 40), effects: [ImageEffect(.grain)])
        for (app, finishes, pin) in [(preview, [AppStyle](), nil as AppStyle?),
                                     (notes, [AppStyle(backdrop: Backdrop(fill: Backdrop.gradientPresets[7], padding: 32), effects: [])], nil),
                                     (xcode, [graphite, graphite], nil),
                                     (safari, [], AppStyle(backdrop: device, effects: []))] {
            for f in finishes { sample.recordFinish(f, for: app, doc: UUID()); clock += 60 }
            if let pin { sample.pin(pin, for: app) }
            if app == preview { sample.setLearns(false, for: app) }
            clock += 60
        }

        // Settings ▸ Styles, with apps and empty.
        let savedStyles = SettingsWindowController.appStyles
        let savedAppearance = NSApp.appearance
        defer { SettingsWindowController.appStyles = savedStyles; NSApp.appearance = savedAppearance }
        for (store, kind) in [(sample, "apps"), (AppStyles(file: nil), "empty")] {
            SettingsWindowController.appStyles = store
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                SettingsWindowController.show(hotkeys: hotkeys)
                SettingsWindowController.selectTabForSelfTest(0)
                SettingsWindowController.selectTabForSelfTest(3)
                try? await Task.sleep(for: .milliseconds(600))
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "Settings" }),
                      let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: true, showsCursor: false) else {
                    note("styles-settings-\(kind)-\(mode) NO WINDOW"); continue
                }
                note("styles-settings-\(kind)-\(mode) frame=\(w.frame)")
                write(shot, "styles-settings-\(kind)-\(mode).png")
            }
            NSApp.windows.first { $0.title == "Settings" }?.close()
            try? await Task.sleep(for: .milliseconds(200))
        }
        NSApp.appearance = savedAppearance

        // The toast over an editor that just got Safari's pinned style.
        let savedCoordinatorStyles = coordinator?.styles
        coordinator?.styles = sample
        defer { coordinator?.styles = savedCoordinatorStyles }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            guard let c = coordinator else { break }
            let editor = c.openEditor(Self.mockUI(width: 1512, height: 982), scale: scale, historyID: nil, source: safari)
            editor.window?.appearance = NSAppearance(named: appearance)
            try? await Task.sleep(for: .milliseconds(400))
            Toast.anchorForSelfTest(editor.window)
            let applied = c.autoApplyStyle(to: editor, announce: true)
            try? await Task.sleep(for: .milliseconds(900))
            guard let win = editor.window, let toast = Toast.windowForSelfTest,
                  let under = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false),
                  let over = try? await capture.captureWindow(id: CGWindowID(toast.windowNumber), ignoreShadow: false, showsCursor: false) else {
                note("styles-toast-\(mode) NO WINDOWS"); continue
            }
            note("styles-toast-\(mode) applied=\(String(describing: applied)) pill=\(String(describing: Toast.pillFrameForSelfTest))")
            let all = win.frame.union(toast.frame)
            write(Self.compose(size: all.size, scale: scale) { ctx in
                ctx.draw(under, in: win.frame.offsetBy(dx: -all.minX, dy: -all.minY))
                ctx.draw(over, in: toast.frame.offsetBy(dx: -all.minX, dy: -all.minY))
            }, "styles-toast-editor-\(mode).png")
            write(over, "styles-toast-\(mode).png")
            Toast.hideNow()
            Toast.anchorForSelfTest(nil)
            win.close()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}
#endif
