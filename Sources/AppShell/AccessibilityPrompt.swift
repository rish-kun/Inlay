import AppKit
import ApplicationServices
import SnaplineUI

/// Auto-scrolling posts scroll events, which needs Accessibility. Explained once, when
/// auto-scrolling is first used without it; after that a scrolling capture falls back to manual
/// scrolling with `manualNote` in its HUD. Manual scrolling needs nothing.
@MainActor
enum AccessibilityPrompt {
    private static var window: NSWindow?
    /// Clears `window` when it closes, then removes itself.
    private static var closeObserver: NSObjectProtocol?
    private static let askedKey = "didPromptAccessibility"

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// The explanation (and the system's own prompt) has been shown once.
    static var hasExplained: Bool { UserDefaults.standard.bool(forKey: askedKey) }

    /// The scrolling HUD's hint when Inlay can't scroll for want of Accessibility.
    static let manualNote = "Scroll the page, then click Done. To let Inlay scroll, allow Accessibility in System Settings."

    /// Shows the system prompt the first time, then Inlay's explanation.
    static func show(useManual: @escaping () -> Void) {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: askedKey) {
            defaults.set(true, forKey: askedKey)
            // The literal key: Swift 6 rejects the global `kAXTrustedCheckOptionPrompt` var.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200), styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        let content = Background()
        w.contentView = content
        let title = SLLabel("Scrolling capture needs Accessibility", style: .title)
        let body = SLLabel("Scrolling capture needs Accessibility permission to scroll for you. You can also scroll by hand with Manual Scrolling.",
                           style: .body)
        body.maxWidth = 360
        let open = SLButton(title: "Open System Settings", style: .primary)
        open.onPress = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
        let manual = SLButton(title: "Use Manual Scrolling")
        manual.onPress = {
            window?.close()
            useManual()
        }
        let buttons = NSStackView(views: [manual, open])
        buttons.spacing = 10
        let stack = NSStackView(views: [title, body, buttons])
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

    private final class Background: NSView {
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) { SLTheme.barBackground.setFill(); bounds.fill() }
    }
}
