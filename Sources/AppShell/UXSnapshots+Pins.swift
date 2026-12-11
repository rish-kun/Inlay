#if SNAPLINE_SELFTEST
import AppKit
import Capture
import Pin
import SnaplineUI

/// `make uxshots ONLY=pins`: see-through pins, light and dark, over a drawn app (never real screen
/// content). The pin is the same drawn UI nudged a few points off, the misalignment the overlay is
/// for. `pin-clickthrough-*`: 55% and click-through (the dashed outline) with its pill;
/// `pin-peek-*`: ⌘ held over it (solid outline, toolbar); `pin-menu-*`: its options menu;
/// `menubar-pins-*`: the menu bar's dropdown with the Pins section. Difference isn't shot: it
/// snapshots the real screen under the pin.
extension AppDelegate {
    func snapPins(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let vf = screen.visibleFrame
        let saved = NSApp.appearance
        let m = PinManager.shared
        let appFrame = CGRect(x: (vf.midX - 260).rounded(), y: (vf.midY - 170).rounded(), width: 520, height: 340)
        let app = Self.mockUI(width: Int(appFrame.width * scale), height: Int(appFrame.height * scale))
        let actions = PinActions(edit: { _, _ in }, fileName: { "x" })
        // The Mac may be in use while this runs: a real pointer move would end the staged ⌘ peek.
        m.wayBack.installsMonitors = false
        defer { m.wayBack.installsMonitors = true }
        /// A popover, shown by `show` and shot; a real click anywhere closes popovers, so try again.
        func popoverShot(_ show: () -> Void) async -> (CGImage, CGRect)? {
            // A popover is a child window, at its parent's level: find it by its chrome.
            func open() -> NSWindow? {
                NSApp.windows.first { $0.isVisible && ($0.contentView.map { "\(type(of: $0))".contains("PopoverChrome") } ?? false) }
            }
            for _ in 0..<4 {
                if open() == nil { show() }
                try? await Task.sleep(for: .milliseconds(350))
                guard let w = open() else { continue }
                // Shot as a child, the window group comes back squeezed into the popover's size.
                w.parent?.removeChildWindow(w)
                try? await Task.sleep(for: .milliseconds(100))
                if let s = await shot(w) { return s }
            }
            return nil
        }

        func shot(_ w: NSWindow?) async -> (CGImage, CGRect)? {
            guard let w, let img = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: false, showsCursor: false)
            else { return nil }
            // A window's shot includes its shadow: centre it on the frame.
            let size = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
            return (img, CGRect(x: w.frame.midX - size.width / 2, y: w.frame.midY - size.height / 2, width: size.width, height: size.height))
        }
        /// The drawn app, then the windows over it, on a plain desktop with a margin.
        func compose(_ layers: [(CGImage, CGRect)], app showApp: Bool, dark: Bool) -> CGImage {
            let all = layers.reduce(showApp ? appFrame : CGRect.null) { $0.union($1.1) }.insetBy(dx: -28, dy: -28).integral
            return Self.compose(size: all.size, scale: scale) { c in
                c.setFillColor(dark ? CGColor(srgbRed: 0.11, green: 0.115, blue: 0.13, alpha: 1) : CGColor(srgbRed: 0.92, green: 0.925, blue: 0.935, alpha: 1))
                c.fill(CGRect(origin: .zero, size: all.size))
                if showApp { c.draw(app, in: appFrame.offsetBy(dx: -all.minX, dy: -all.minY)) }
                for (img, f) in layers { c.draw(img, in: f.offsetBy(dx: -all.minX, dy: -all.minY)) }
            }
        }

        for (mode, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: name)
            let dark = mode == "dark"
            var made: PinWindowController?
            m.with(PinOptions(opacity: 0.55, clickThrough: true)) {
                made = m.pin(app, scale: scale, at: appFrame.offsetBy(dx: 6, dy: -4), actions: actions)
            }
            guard let pin = made else { continue }
            pin.window?.appearance = NSAppearance(named: name)
            pin.badgeForSelfTest("Click-through on. \(PinWayBack.shortcutDisplay) or hold ⌘ to grab it")
            try? await Task.sleep(for: .milliseconds(600))
            note("pin-\(mode) frame=\(pin.window?.frame ?? .zero) clickThrough=\(pin.clickThrough) ignores=\(pin.window?.ignoresMouseEvents ?? false) wayBack=\(m.wayBack.isActive) token=\(m.wayBack.token.map(String.init) ?? "nil")")
            if let s = await shot(pin.window) { write(compose([s], app: true, dark: dark), "pin-clickthrough-\(mode).png") }

            pin.peekForSelfTest(true)
            pin.hoverForSelfTest()
            pin.badgeForSelfTest(PinGeometry.opacityLabel(pin.opacity))
            try? await Task.sleep(for: .milliseconds(500))
            if let s = await shot(pin.window) { write(compose([s], app: true, dark: dark), "pin-peek-\(mode).png") }

            var layers: [(CGImage, CGRect)] = []
            if let s = await shot(pin.window) { layers.append(s) }
            let popover = await popoverShot { pin.menuForSelfTest() }
            note("  menu=\(popover?.1 ?? .zero) peeking=\(pin.peeking)")
            if let popover { layers.append(popover) }
            write(compose(layers, app: true, dark: dark), "pin-menu-\(mode).png")
            pin.menuForSelfTest()   // toggles it shut
            pin.peekForSelfTest(false)

            // A second pin, so the section shows one plain and one see-through, click-through pin.
            let plain = m.pin(Self.mockUI(width: 400, height: 260, sidebar: false), scale: scale,
                              at: CGRect(x: vf.minX + 40, y: vf.minY + 40, width: 200, height: 130), actions: actions)
            let menu = StatusMenu(settings: settings, perform: { _ in },
                                  commands: .init(recognizeText: {}, openFile: {}, openFromClipboard: {}, showSettings: {}))
            menu.item.button?.appearance = NSAppearance(named: name)
            let dropdown = await popoverShot { if !menu.popover.isShown { menu.item.button?.performClick(nil) } }
            note("menubar-pins-\(mode) dropdown=\(dropdown?.1 ?? .zero)")
            if let dropdown { write(compose([dropdown], app: false, dark: dark), "menubar-pins-\(mode).png") }
            menu.remove()
            plain.close()
            pin.close()
            try? await Task.sleep(for: .milliseconds(200))
            note("  after close: pins=\(m.count) wayBack=\(m.wayBack.isActive)")
        }
        NSApp.appearance = saved
    }
}
#endif
