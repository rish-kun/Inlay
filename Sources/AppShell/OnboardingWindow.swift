import AppKit
import Capture
import SnaplineUI

/// Explains the Screen Recording permission and links to System Settings. Kit-built.
@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?
    /// Clears `window` when it closes, then removes itself.
    private static var closeObserver: NSObjectProtocol?

    static func show() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 220), styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        let content = Background()
        w.contentView = content

        let icon = MarkView()
        let title = SLLabel("Snapline needs Screen Recording access", style: .title)
        let body = SLLabel("Turn on Snapline in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch. macOS may ask again about once a month — that's normal for screenshot apps.", style: .body)
        body.maxWidth = 360
        let open = SLButton(title: "Open System Settings", style: .primary)
        open.onPress = { Permissions.openScreenCaptureSettings() }
        let relaunch = SLButton(title: "Relaunch Snapline")
        relaunch.onPress = { relaunchApp() }
        let buttons = NSStackView(views: [relaunch, open])
        buttons.spacing = 10
        let stack = NSStackView(views: [icon, title, body, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(18, after: body)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -40),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 44),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -28),
            icon.widthAnchor.constraint(equalToConstant: 32), icon.heightAnchor.constraint(equalToConstant: 32),
        ])
        w.center()
        window = w
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated {
                window = nil
                if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
                closeObserver = nil
            }
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func relaunchApp() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private final class Background: NSView {
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) { SLTheme.barBackground.setFill(); bounds.fill() }
    }

    /// The app's mark in two colours (spec section 5): crop corners and the L in `label`, the
    /// square in the icon's green (`brand`). Drawn on an 18-unit, y-down grid scaled into the view.
    private final class MarkView: NSView {
        override var isFlipped: Bool { true }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let k = min(bounds.width, bounds.height) / 18
            ctx.scaleBy(x: k, y: k)
            let corners = CGMutablePath()
            for (x, y, dx, dy) in [(1.75, 1.75, 1.0, 1.0), (16.25, 1.75, -1, 1), (16.25, 16.25, -1, -1), (1.75, 16.25, 1, -1)]
                as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                corners.move(to: CGPoint(x: x, y: y + dy * 3.75))
                corners.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + dx * 3.75, y: y), radius: 2)
                corners.addLine(to: CGPoint(x: x + dx * 3.75, y: y))
            }
            // The L: box 4.5…12.5 with 4-unit arms; outer corners radius 1.5, the notch 1.
            let l = CGMutablePath()
            let pts: [(CGFloat, CGFloat, CGFloat)] = [(12.5, 4.5, 1.5), (12.5, 8.5, 1.5), (8.5, 8.5, 1), (8.5, 12.5, 1.5), (4.5, 12.5, 1.5), (4.5, 4.5, 1.5)]
            l.move(to: CGPoint(x: 6, y: 4.5))
            for (i, c) in pts.enumerated() {
                let n = pts[(i + 1) % pts.count]
                l.addArc(tangent1End: CGPoint(x: c.0, y: c.1), tangent2End: CGPoint(x: n.0, y: n.1), radius: c.2)
            }
            l.closeSubpath()
            ctx.setFillColor(SLTheme.cgColor(SLTheme.label, in: self))
            ctx.addPath(corners.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 4))
            ctx.addPath(l)
            ctx.fillPath()
            ctx.setFillColor(SLTheme.cgColor(SLTheme.brand, in: self))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 9.5, y: 9.5, width: 5, height: 5), cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
            ctx.fillPath()
        }
    }
}
