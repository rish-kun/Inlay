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
    /// Recognize Text/QR in the capture.
    public var ocr: @MainActor () -> Void
    public var pin: @MainActor () -> Void
    public var close: @MainActor () -> Void
    public init(edit: @escaping @MainActor () -> Void, copy: @escaping @MainActor () -> Void,
                save: @escaping @MainActor () -> Void, ocr: @escaping @MainActor () -> Void = {},
                pin: @escaping @MainActor () -> Void = {}, close: @escaping @MainActor () -> Void) {
        self.edit = edit
        self.copy = copy
        self.save = save
        self.ocr = ocr
        self.pin = pin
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
        let size = ThumbnailView.cardSize(forImage: CGSize(width: image.width, height: image.height))
        let w = size.width
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ThumbnailView(image: image, size: size)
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
        case .ocr: actions.ocr()
        case .pin: Self.dismiss(); actions.pin()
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

/// The thumbnail card, as in Shottr: the capture on top with a row of buttons underneath
/// (Edit, Copy, Save, Recognize Text, Pin) and a close badge on hover. Drag the image out,
/// or double-click it to edit.
@MainActor
final class ThumbnailView: NSView {
    enum Action { case edit, copy, save, ocr, pin, close }
    var onAction: ((Action) -> Void)?
    var onDragOut: ((NSEvent) -> Void)?
    private let imageLayer = CALayer()
    private var mouseDownEvent: NSEvent?

    static let width: CGFloat = 236
    static let inset: CGFloat = 7
    static let buttonRow: CGFloat = 44
    static let radius: CGFloat = 16

    /// Card size for an image: fixed width, image height clamped to a sensible range.
    static func cardSize(forImage s: CGSize) -> NSSize {
        let imageW = width - inset * 2
        let imageH = min(150, max(56, imageW * s.height / max(s.width, 1)))
        return NSSize(width: width, height: inset + imageH + buttonRow)
    }

    private var imageRect: CGRect {
        CGRect(x: Self.inset, y: Self.buttonRow, width: bounds.width - Self.inset * 2, height: bounds.height - Self.buttonRow - Self.inset)
    }

    init(image: CGImage, size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let card = layer!
        card.cornerRadius = Self.radius
        card.cornerCurve = .continuous
        card.masksToBounds = true
        card.backgroundColor = SLTheme.cardBackground.cgColor
        card.borderWidth = 1
        card.borderColor = SLTheme.cardBorder.cgColor

        imageLayer.frame = imageRect
        imageLayer.contents = image
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.cornerRadius = 8
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        card.addSublayer(imageLayer)

        let defs: [(SLIcon, String, Action)] = [(.edit, "Edit", .edit), (.copy, "Copy", .copy), (.save, "Save", .save),
                                               (.ocr, "Recognize Text/QR", .ocr), (.pin, "Pin to Screen", .pin)]
        let views: [NSView] = defs.map { icon, tip, action in
            let b = SLIconButton(icon: icon, toolTip: tip, side: 30, iconSide: 19)
            b.tint = SLTheme.hudText
            b.onPress = { [weak self] in self?.onAction?(action) }
            return b
        }
        let row = NSStackView(views: views)
        row.spacing = 14
        closeBadge.tint = SLTheme.hudText
        closeBadge.onPress = { [weak self] in self?.onAction?(.close) }
        // A dark disc behind the ×, so it reads over any capture.
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(white: 0, alpha: 0.6).cgColor
        badge.layer?.cornerRadius = 9
        badge.isHidden = true
        badge.addSubview(closeBadge)
        closeBadge.frame = NSRect(x: 0, y: 0, width: 18, height: 18)
        for v in [row, badge] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.buttonRow / 2 - 1),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset + 4),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset + 4),
            badge.widthAnchor.constraint(equalToConstant: 18),
            badge.heightAnchor.constraint(equalToConstant: 18),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Close, shown while the pointer is over the card (macOS-thumbnail style).
    let closeBadge = SLIconButton(icon: .close, toolTip: "Close", side: 18, iconSide: 10)
    private let badge = NSView()

    override func mouseEntered(with event: NSEvent) { badge.isHidden = false }
    override func mouseExited(with event: NSEvent) { badge.isHidden = true }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouseDownEvent = imageRect.contains(p) ? event : nil
    }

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
