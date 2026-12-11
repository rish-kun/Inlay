#if SNAPLINE_SELFTEST
import AppKit
import Editor
import Recognition

/// `make uxshots ONLY=redact`: Redact Sensitive Info on a drawn account page full of made-up
/// details, light and dark: the editor with the Blur tool's Redact button, the conceals, the toast
/// with Undo and the review popover (`redact-<light|dark>.png`, and the popover and toast close up
/// in `redact-review-<light|dark>.png`); then Settings ▸ Privacy (`settings-privacy-<light|dark>.png`).
extension AppDelegate {
    func snapRedaction(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let editor = coordinator!.openEditor(Self.mockAccountPage(dark: mode == "dark"), scale: 2)
            editor.window?.appearance = NSAppearance(named: appearance)
            editor.currentTool = .blur
            try? await Task.sleep(for: .milliseconds(500))
            Toast.anchorForSelfTest(editor.window)
            Toast.appearanceForSelfTest = NSAppearance(named: appearance)
            // A first run may meet Vision still compiling its model in the helper: try again.
            var said = await editor.redactForSelfTest(kinds: SensitiveKind.defaults)
            for _ in 0..<2 where editor.editorDocument.annotations.isEmpty { said = await editor.redactForSelfTest(kinds: SensitiveKind.defaults) }
            try? await Task.sleep(for: .milliseconds(700))
            note("redact-\(mode): \(said ?? "-") annotations=\(editor.editorDocument.annotations.count)")
            if let win = editor.window {
                var layers: [(CGImage, CGRect)] = []
                if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                    layers.append((shot, win.frame))
                }
                let popover = (win.childWindows ?? []).first { $0.isVisible && $0.frame.height > 60 }
                note("  children=\((win.childWindows ?? []).map { "\($0.level.rawValue) \($0.isVisible) \($0.frame)" })")
                // The window's shot already holds its child windows (the popover); the toast is its own.
                for w in [Toast.windowForSelfTest].compactMap({ $0 }) {
                    if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: false, showsCursor: false) {
                        layers.append((shot, w.frame))
                    }
                }
                note("  popover=\(popover?.frame ?? .zero) toast=\(Toast.pillFrameForSelfTest ?? .zero)")
                let all = layers.reduce(CGRect.null) { $0.union($1.1) }
                let full = Self.compose(size: all.size, scale: scale) { c in
                    for (img, f) in layers { c.draw(img, in: f.offsetBy(dx: -all.minX, dy: -all.minY)) }
                }
                write(full, "redact-\(mode).png")
                // Close up: the options bar's Redact and the popover under it.
                if let p = popover?.frame {
                    let crop = CGRect(x: p.minX - 32, y: p.minY - 24, width: win.frame.maxX - p.minX + 32, height: p.height + 88)
                        .intersection(all).offsetBy(dx: -all.minX, dy: -all.minY)
                    let px = CGRect(x: crop.minX * scale, y: (all.height - crop.maxY) * scale, width: crop.width * scale, height: crop.height * scale).integral
                    if let close = full.cropping(to: px) { write(close, "redact-review-\(mode).png") }
                }
            }
            Toast.hideNow()
            Toast.anchorForSelfTest(nil)
            Toast.appearanceForSelfTest = nil
            editor.window?.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        SettingsWindowController.show(hotkeys: hotkeys)
        SettingsWindowController.selectTabForSelfTest(4)   // Privacy
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "Settings" }) else { break }
            w.appearance = NSAppearance(named: appearance)
            try? await Task.sleep(for: .milliseconds(500))
            if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, "settings-privacy-\(mode).png")
                note("settings-privacy-\(mode) frame=\(w.frame)")
            }
        }
        NSApp.windows.first { $0.title == "Settings" }?.close()
    }

    /// An account page drawn at 2× with made-up details in the kinds Redact finds, among labels and
    /// ordinary text it must leave alone. Nothing here is real.
    static func mockAccountPage(dark: Bool) -> CGImage {
        let size = CGSize(width: 820, height: 520)
        return compose(size: size, scale: 2) { c in
            let bg = dark ? NSColor(srgbRed: 0.11, green: 0.115, blue: 0.13, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.965, blue: 0.97, alpha: 1)
            let card = dark ? NSColor(srgbRed: 0.16, green: 0.165, blue: 0.185, alpha: 1) : .white
            let ink = dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.13, alpha: 1)
            let soft = dark ? NSColor(white: 0.62, alpha: 1) : NSColor(white: 0.45, alpha: 1)
            c.setFillColor(bg.cgColor)
            c.fill(CGRect(origin: .zero, size: size))
            let panel = CGRect(x: 40, y: 40, width: size.width - 80, height: size.height - 110)
            c.addPath(CGPath(roundedRect: panel, cornerWidth: 12, cornerHeight: 12, transform: nil))
            c.setFillColor(card.cgColor)
            c.fillPath()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 15, weight: NSFont.Weight = .regular, color: NSColor, mono: Bool = false) {
                let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
                (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
            }
            text("Account", 40, size.height - 52, size: 22, weight: .semibold, color: ink)
            text("Signed in on this Mac since March", 150, size.height - 48, size: 13, color: soft)
            let key = "sk-" + "proj-" + "q7Rk2PzX9mWb4TfLs8JdN3vYc6HgE5uKa1"
            let rows: [(String, String, Bool)] = [
                ("Display name", "Jane Appleseed", false),
                ("Email", "jane.appleseed@example.com", false),
                ("Phone", "+1 (415) 555-0132", false),
                ("Card on file", "4242 4242 4242 4242", true),
                ("API key", key, true),
                ("Last sign-in from", "192.168.20.14", true),
                ("Plan", "Team, billed yearly", false),
            ]
            for (i, row) in rows.enumerated() {
                let y = panel.maxY - 46 - CGFloat(i) * 48
                text(row.0, panel.minX + 24, y, size: 14, color: soft)
                text(row.1, panel.minX + 190, y, size: 15, color: ink, mono: row.2)
                if i < rows.count - 1 {
                    c.setFillColor((dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.07)).cgColor)
                    c.fill(CGRect(x: panel.minX + 24, y: y - 16, width: panel.width - 48, height: 1))
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
#endif
