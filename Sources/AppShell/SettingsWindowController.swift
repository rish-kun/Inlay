import AppKit
import SnaplineUI

/// The Settings window, laid out like Shottr's preferences: a centred title and icon tabs
/// (General, Hotkeys) in the header, the active pane below. Created on demand, released on close.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private static var current: SettingsWindowController?
    /// Clears Restore Previous Capture's store (set by the app).
    static var clearCaptureHistory: () -> Void = {}

    private let window: NSWindow
    private let tabs = SLTabBar(items: [(icon: .gear, title: "General"), (icon: .capture, title: "Capture"), (icon: .keyboard, title: "Hotkeys"),
                                        (icon: .advanced, title: "Advanced")])
    private let header = Header()
    private let titleLabel = SLLabel("Settings", style: .title)
    private let settings = Settings.shared
    private weak var hotkeys: HotkeyCenter?
    private var pane: NSView?
    private static let headerHeight: CGFloat = 96

    static func show(hotkeys: HotkeyCenter) {
        if current == nil { current = SettingsWindowController(hotkeys: hotkeys) }
        current?.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private init(hotkeys: HotkeyCenter) {
        self.hotkeys = hotkeys
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.titled, .closable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = Background()
        window.contentView = content
        header.translatesAutoresizingMaskIntoConstraints = false
        tabs.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(header)
        header.addSubview(tabs)
        titleLabel.color = SLTheme.info
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: header.topAnchor, constant: 15),
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            tabs.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            tabs.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -8),
        ])
        tabs.onChange = { [weak self] i in self?.showPane(i) }
        showPane(0)
        window.center()
    }

    private func showPane(_ i: Int) {
        pane?.removeFromSuperview()
        let p: NSView = switch i {
        case 0: GeneralSettingsPane(settings: settings)
        case 1: CaptureSettingsPane(settings: settings)
        case 2: HotkeysSettingsPane(settings: settings, hotkeys: hotkeys)
        default: AdvancedSettingsPane(settings: settings, clearHistory: Self.clearCaptureHistory)
        }
        p.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(p)
        NSLayoutConstraint.activate([
            p.topAnchor.constraint(equalTo: header.bottomAnchor),
            p.centerXAnchor.constraint(equalTo: content.centerXAnchor),
        ])
        pane = p
        let size = p.fittingSize
        var frame = window.frame
        let newHeight = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height + Self.headerHeight)).height
        frame.origin.y += frame.height - newHeight
        frame.size = NSSize(width: max(size.width, 520), height: newHeight)
        window.setFrame(frame, display: true)
    }

    #if SNAPLINE_SELFTEST
    static func selectTabForSelfTest(_ i: Int) {
        current?.tabs.select(i, fromUser: true)
    }
    #endif

    func windowWillClose(_ notification: Notification) {
        hotkeys?.resumeAll()
        Self.current = nil
    }

    private final class Background: NSView {
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) { SLTheme.windowBackground.setFill(); bounds.fill() }
    }

    private final class Header: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) {
            SLTheme.barBackground.setFill()
            bounds.fill()
            SLTheme.separator.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        }
    }
}
