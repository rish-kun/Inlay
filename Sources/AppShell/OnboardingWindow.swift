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

        let icon = IconView(icon: .menuBar)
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

    private final class IconView: NSView {
        let icon: SLIcon
        init(icon: SLIcon) { self.icon = icon; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func draw(_ dirtyRect: NSRect) {
            if let ctx = NSGraphicsContext.current?.cgContext { icon.draw(in: bounds, color: SLTheme.accent, context: ctx) }
        }
    }
}
