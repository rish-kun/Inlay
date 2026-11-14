import AppKit
import SnaplineUI

/// The Settings window: kit tab bar (General, Hotkeys) over the active pane. Created on
/// demand and released when closed.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private static var current: SettingsWindowController?

    private let window: NSWindow
    private let tabs = SLTabBar(items: [(icon: .gear, title: "General"), (icon: .keyboard, title: "Hotkeys")])
    private let header = Header()
    private let settings = Settings.shared
    private weak var hotkeys: HotkeyCenter?
    private var pane: NSView?
    private static let headerHeight: CGFloat = 84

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
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            tabs.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            tabs.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -6),
        ])
        tabs.onChange = { [weak self] i in self?.showPane(i) }
        showPane(0)
        window.center()
    }

    private func showPane(_ i: Int) {
        pane?.removeFromSuperview()
        let p: NSView = i == 0 ? GeneralSettingsPane(settings: settings) : HotkeysSettingsPane(settings: settings, hotkeys: hotkeys)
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
        override func draw(_ dirtyRect: NSRect) { SLTheme.popoverBackground.setFill(); bounds.fill() }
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
