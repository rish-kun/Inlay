import AppKit
import SnaplineUI

/// The Settings window, laid out like Shottr's preferences: a centred title and icon tabs
/// (General, Hotkeys) in the header, the active pane below. Created on demand, released on close.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private static var current: SettingsWindowController?
    /// Clears Restore Previous Capture's store (set by the app).
    static var clearCaptureHistory: () -> Void = {}
    /// The per-app styles store (set by the app; nil: the Styles pane says there are none).
    static var appStyles: AppStyles?

    private let window: NSWindow
    private let tabs = SLTabBar(items: [(icon: .gear, title: "General"), (icon: .capture, title: "Capture"), (icon: .keyboard, title: "Hotkeys"),
                                        (icon: .backdrop, title: "Styles"), (icon: .redact, title: "Privacy"), (icon: .advanced, title: "Advanced")])
    private let header = Header()
    private let titleLabel = SLLabel("Settings", style: .title)
    private let settings = Settings.shared
    private weak var hotkeys: HotkeyCenter?
    private var pane: NSView?
    private static let headerHeight: CGFloat = 96
    /// The pane scrolls when the window is shorter than it.
    private let scroll = NSScrollView()
    private let document = FlippedView()
    /// The least pane height kept when the user shrinks the window.
    private static let minPaneHeight: CGFloat = 160
    /// The pane height the user chose by resizing (nil: fit each pane whole).
    private var chosenPaneHeight: CGFloat?

    static func show(hotkeys: HotkeyCenter) {
        if current == nil { current = SettingsWindowController(hotkeys: hotkeys) }
        current?.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private init(hotkeys: HotkeyCenter) {
        self.hotkeys = hotkeys
        // Resizable in height only: the panes are laid out for their width, so the width is pinned
        // (see `showPane`) and a shorter window scrolls the pane.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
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
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .allowed
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        content.addSubview(scroll, positioned: .below, relativeTo: header)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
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
        case 3: StylesSettingsPane(settings: settings, styles: Self.appStyles)
        case 4: PrivacySettingsPane(settings: settings)
        default: AdvancedSettingsPane(settings: settings, clearHistory: Self.clearCaptureHistory)
        }
        p.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(p)
        NSLayoutConstraint.activate([
            p.topAnchor.constraint(equalTo: document.topAnchor),
            p.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            p.centerXAnchor.constraint(equalTo: document.centerXAnchor),
        ])
        pane = p
        let size = p.fittingSize
        let width = max(size.width, 520)
        // As tall as the pane (or the height the user chose, if shorter), within the screen.
        let room = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? .greatestFiniteMagnitude
        let maxPane = max(Self.minPaneHeight, room - Self.headerHeight - 40)
        let paneHeight = min(size.height, chosenPaneHeight ?? .greatestFiniteMagnitude, maxPane)
        window.contentMinSize = NSSize(width: width, height: Self.headerHeight + min(Self.minPaneHeight, size.height))
        window.contentMaxSize = NSSize(width: width, height: Self.headerHeight + size.height)
        var frame = window.frame
        let newHeight = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: paneHeight + Self.headerHeight)).height
        frame.origin.y += frame.height - newHeight
        frame.size = NSSize(width: width, height: newHeight)
        window.setFrame(frame, display: true)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// A height the user dragged to sticks for the other tabs (each still no taller than its pane).
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let pane else { return }
        let paneHeight = window.contentRect(forFrameRect: window.frame).height - Self.headerHeight
        chosenPaneHeight = paneHeight >= pane.fittingSize.height - 0.5 ? nil : paneHeight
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

    /// The scroll view's document: top-down, so a short window shows the pane's top first.
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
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
