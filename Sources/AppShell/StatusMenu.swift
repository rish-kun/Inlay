import AppKit
import SnaplineUI

/// The menu-bar item and its kit-drawn dropdown.
@MainActor
final class StatusMenu {
    /// Internal for tests, which click its button and drive the dropdown's keys.
    let item: NSStatusItem
    let popover = SLPopover()
    private let settings: Settings
    private let perform: (CaptureKind) -> Void
    private let commands: Commands

    struct Commands {
        var recognizeText: () -> Void
        var openFile: () -> Void
        var openFromClipboard: () -> Void
        var showSettings: () -> Void
        var restorePrevious: () -> Void = {}
        var clearHistory: () -> Void = {}
        /// The all-in-one capture (frozen screen with the mode bar).
        var allInOne: () -> Void = {}
        /// New Layout…: several images composed into one.
        var newLayout: () -> Void = {}
    }

    init(settings: Settings, perform: @escaping (CaptureKind) -> Void, commands: Commands) {
        self.settings = settings
        self.perform = perform
        self.commands = commands
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = SLIcon.menuBar.image(pointSize: 18, color: .black)
        image.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "Inlay"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.onClose = { [weak self] in self?.closedAt = ProcessInfo.processInfo.systemUptime }
    }

    /// When the dropdown last closed (system uptime, as event timestamps are).
    private var closedAt: TimeInterval = -.infinity

    /// The dropdown was open when this click on the button began, and closed because of it: the
    /// click made the app or the status item take the key window, so the dropdown's key-loss
    /// observer shut it before the button's action ran. That click means "close", not "reopen".
    static func clickClosedIt(closedAt: TimeInterval, event: NSEvent?) -> Bool {
        guard let event, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type) else { return false }
        // The press began before the close (a mouse-up's own timestamp is later, so allow the
        // length of an ordinary click).
        return closedAt >= event.timestamp - 0.6 && closedAt <= ProcessInfo.processInfo.systemUptime
    }

    func remove() {
        popover.close()
        NSStatusBar.system.removeStatusItem(item)
    }

    /// While the command line is working: a small, still dot on the icon (in the icon's own ink, set
    /// apart by a thin gap), so the user can see an agent is busy without anything moving or popping up.
    func setCommandLineActive(_ active: Bool) {
        guard active != commandLineActive, let button = item.button else { return }
        commandLineActive = active
        let plain = SLIcon.menuBar.image(pointSize: 18, color: .black)
        let image = active ? Self.withDot(plain) : plain
        image.isTemplate = true
        button.image = image
        button.toolTip = active ? "Inlay — a command-line request is running" : "Inlay"
        button.setAccessibilityLabel(active ? "Inlay, command line running" : "Inlay")
    }

    private var commandLineActive = false

    /// `icon` with a dot in its bottom-right corner, cut out of the icon so the two stay distinct.
    static func withDot(_ icon: NSImage) -> NSImage {
        let size = icon.size
        let d = (size.width * 0.3).rounded(), gap = max(1, (size.width * 0.06).rounded())
        let dot = CGRect(x: size.width - d, y: 0, width: d, height: d)
        return NSImage(size: size, flipped: false) { _ in
            icon.draw(in: CGRect(origin: .zero, size: size))
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: dot.insetBy(dx: -gap, dy: -gap))
            ctx.setBlendMode(.normal)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillEllipse(in: dot)
            return true
        }
    }

    @objc private func toggle() {
        if popover.isShown { popover.close(); return }
        if Self.clickClosedIt(closedAt: closedAt, event: NSApp.currentEvent) { closedAt = -.infinity; return }
        guard let button = item.button else { return }
        let hk = settings.hotkeys
        func capture(_ title: String, _ action: HotkeyAction, _ kind: CaptureKind) -> SLMenuPanel.Row {
            .item(title: title, shortcut: hk[action]?.displayString, checked: nil) { [weak self] in self?.run(kind) }
        }
        // Restore Previous and its Clear only while captures are kept.
        let history: [SLMenuPanel.Row] = settings.keepCaptureHistory ? [
            .item(title: "Restore Previous Capture", shortcut: nil, checked: nil) { [weak self] in self?.commands.restorePrevious() },
            .item(title: "Clear Capture History…", shortcut: nil, checked: nil) { [weak self] in self?.confirmClearHistory() },
        ] : []
        let menu = SLMenuPanel(rows: [
            .item(title: "All-in-One Capture", shortcut: hk[.allInOne]?.displayString, checked: nil) { [weak self] in
                // As the other captures: the menu leaves the screen first.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.commands.allInOne() }
            },
            capture("Fullscreen Screenshot", .fullscreen, .fullscreen),
            capture("Area Capture", .area, .area),
            capture("Repeat Area Capture", .repeatArea, .repeatArea),
            capture("Capture Active Window", .activeWindow, .activeWindow),
            capture("Capture Any Window", .anyWindow, .anyWindow),
            capture("Scrolling Capture", .scrolling, .scrolling),
            capture("Scrolling Capture (Up)", .scrollingUp, .scrollingUp),
            capture("Manual Scrolling Capture", .manualScrolling, .manualScrolling),
            capture("Delayed Screenshot (3s)", .delayed, .delayed),
            .item(title: "Recognize Text/QR", shortcut: hk[.ocr]?.displayString, checked: nil) { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.commands.recognizeText() }
            },
            .separator,
            .item(title: "Open File…", shortcut: "⇧⌘O", checked: nil) { [weak self] in self?.commands.openFile() },
            .item(title: "Load From Clipboard", shortcut: "⇧⌘V", checked: nil) { [weak self] in self?.commands.openFromClipboard() },
            .item(title: "New Layout…", shortcut: nil, checked: nil) { [weak self] in self?.commands.newLayout() },
        ] + history + [
            .separator,
            .item(title: "Settings…", shortcut: "⌘,", checked: nil) { [weak self] in self?.commands.showSettings() },
            .item(title: "Launch at Login", shortcut: nil, checked: settings.launchAtLogin) { [weak self] in
                guard let self else { return }
                let on = !settings.launchAtLogin
                if LoginItem.set(on) { settings.launchAtLogin = on }
            },
            .item(title: "Quit Inlay", shortcut: "⌘Q", checked: nil) { NSApp.terminate(nil) },
        ])
        menu.onActivate = { [weak self] in self?.popover.close() }
        popover.show(content: menu, relativeTo: button, edge: .below)
    }

    /// Clear Capture History…: asks first, in the same popover under the item.
    private func confirmClearHistory() {
        guard let button = item.button else { return }
        ClearHistoryConfirmation.show(in: popover, relativeTo: button) { [weak self] in self?.commands.clearHistory() }
    }

    private func run(_ kind: CaptureKind) {
        // Give the window server a moment to remove the menu so it isn't in the capture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.perform(kind) }
    }
}
