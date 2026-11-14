import AppKit
import SnaplineUI

/// When the post-capture thumbnail goes away.
public enum ThumbnailHide: String, Sendable, CaseIterable {
    /// On a click anywhere outside the thumbnail.
    case auto
    /// Only via its close button.
    case manual
}

public struct ThumbnailActions {
    public var edit: @MainActor () -> Void
    public var copy: @MainActor () -> Void
    public var save: @MainActor () -> Void
    public var close: @MainActor () -> Void
    public init(edit: @escaping @MainActor () -> Void, copy: @escaping @MainActor () -> Void,
                save: @escaping @MainActor () -> Void, close: @escaping @MainActor () -> Void) {
        self.edit = edit
        self.copy = copy
        self.save = save
        self.close = close
    }
}

/// The floating post-capture preview: hover for Edit/Copy/Save/Close, drag the image out.
@MainActor
public final class ThumbnailPanel {
    private static var current: ThumbnailPanel?

    private let panel: NSPanel
    private var monitor: Any?
    private let actions: ThumbnailActions

    public static func show(image: CGImage, scale: CGFloat, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String,
                            actions: ThumbnailActions) {
        dismiss()
        current = ThumbnailPanel(image: image, hide: hide, fileName: fileName, actions: actions)
    }

    public static var isShowing: Bool { current != nil }

    /// The current thumbnail's content view (for tests).
    static var currentView: NSView? { current?.panel.contentView }

    public static func dismiss() {
        current?.tearDown()
        current = nil
    }

    private init(image: CGImage, hide: ThumbnailHide, fileName: @escaping @MainActor () -> String, actions: ThumbnailActions) {
        self.actions = actions
        let w: CGFloat = 240
        let h = min(200, max(60, w * CGFloat(image.height) / CGFloat(max(image.width, 1))))
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ThumbnailView(image: image, size: NSSize(width: w, height: h))
        view.onDragOut = { [weak view] event in
            guard let view else { return }
            DragOutSession.begin(image: image, fileName: fileName(), from: view, event: event)
        }
        view.onAction = { [weak self] action in self?.perform(action) }
        panel.contentView = view

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x: vf.maxX - w - 16, y: vf.minY + 16))
        panel.orderFrontRegardless()

        if hide == .auto {
            // Only while the thumbnail is visible; removed on dismiss (nothing runs when idle).
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
                MainActor.assumeIsolated { ThumbnailPanel.dismiss() }
            }
        }
    }

    private func perform(_ action: ThumbnailView.Action) {
        switch action {
        case .edit: Self.dismiss(); actions.edit()
        case .copy: actions.copy()
        case .save: actions.save()
        case .close: Self.dismiss(); actions.close()
        }
    }

    private func tearDown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let view = panel.contentView as? ThumbnailView {
            view.onAction = nil
            view.onDragOut = nil
        }
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

/// The thumbnail's content: rounded image plus a hover button row (kit controls).
@MainActor
final class ThumbnailView: NSView {
    enum Action { case edit, copy, save, close }
    var onAction: ((Action) -> Void)?
    var onDragOut: ((NSEvent) -> Void)?
    private let buttons: NSStackView
    private var tracking: NSTrackingArea?
    private var mouseDownEvent: NSEvent?

    init(image: CGImage, size: NSSize) {
        let defs: [(SLIcon, String, Action)] = [(.edit, "Edit", .edit), (.copy, "Copy", .copy), (.save, "Save", .save), (.close, "Close", .close)]
        var views: [NSView] = []
        var handlers: [(SLIconButton, Action)] = []
        for (icon, tip, action) in defs {
            let b = SLIconButton(icon: icon, toolTip: tip, side: 28)
            b.tint = SLTheme.hudText
            views.append(b)
            handlers.append((b, action))
        }
        buttons = NSStackView(views: views)
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.contents = image
        layer?.contentsGravity = .resizeAspectFill
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        for (b, action) in handlers { b.onPress = { [weak self] in self?.onAction?(action) } }

        let pill = HUDPill()
        pill.translatesAutoresizingMaskIntoConstraints = false
        buttons.spacing = 2
        buttons.edgeInsets = NSEdgeInsets(top: 3, left: 6, bottom: 3, right: 6)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(buttons)
        addSubview(pill)
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: pill.leadingAnchor), buttons.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            buttons.topAnchor.constraint(equalTo: pill.topAnchor), buttons.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
            pill.centerXAnchor.constraint(equalTo: centerXAnchor), pill.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        pill.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var pill: NSView? { buttons.superview }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { pill?.isHidden = false }
    override func mouseExited(with event: NSEvent) { pill?.isHidden = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent else { return }
        let d = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
        if d > 4 {
            mouseDownEvent = nil
            onDragOut?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownEvent != nil, event.clickCount == 2 { onAction?(.edit) }
        mouseDownEvent = nil
    }
}

private final class HUDPill: NSView {
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.hudBackground.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}
