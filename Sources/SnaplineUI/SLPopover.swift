import AppKit

/// A lightweight popover: a borderless child panel with Snapline's rounded chrome.
/// Outside-click and Esc monitors exist only while it's shown (nothing runs when idle).
@MainActor
public final class SLPopover {
    public enum Edge: Sendable { case below, above }

    private var panel: NSPanel?
    private var monitors: [Any] = []
    public var onClose: (() -> Void)?
    public var isShown: Bool { panel != nil }

    public init() {}

    /// Shows `content` beside `rect` of `anchor` (its bounds when nil). A click on that rect is
    /// left to the anchor's own handler, so pressing the anchor again can toggle the popover shut.
    public func show(content: NSView, relativeTo anchor: NSView, rect: NSRect? = nil, edge: Edge = .below) {
        close()
        guard let parent = anchor.window else { return }
        let padding: CGFloat = 6
        let size = content.fittingSize
        let frameSize = NSSize(width: size.width + 2 * padding, height: size.height + 2 * padding)

        let chrome = PopoverChrome(frame: NSRect(origin: .zero, size: frameSize))
        content.frame = NSRect(x: padding, y: padding, width: size.width, height: size.height)
        chrome.addSubview(content)

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: frameSize), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.contentView = chrome

        let anchorRect = rect ?? anchor.bounds
        let anchorOnScreen = parent.convertToScreen(anchor.convert(anchorRect, to: nil))
        var origin = NSPoint(x: anchorOnScreen.minX, y: edge == .below ? anchorOnScreen.minY - frameSize.height - 4 : anchorOnScreen.maxY + 4)
        if let visible = parent.screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - frameSize.width - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - frameSize.height - 4)
        }
        p.setFrameOrigin(origin)
        parent.addChildWindow(p, ordered: .above)
        p.orderFront(nil)
        panel = p

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self, weak anchor] e in
            guard let self, let panel = self.panel else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53 { self.close(); return nil }
                return e
            }
            if let anchor, e.window === anchor.window, anchorRect.contains(anchor.convert(e.locationInWindow, from: nil)) { return e }
            if e.window !== panel { self.close() }
            return e
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
    }

    public func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let p = panel else { return }
        panel = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
        onClose?()
    }
}

private final class PopoverChrome: NSView {
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        SLTheme.popoverBackground.setFill()
        path.fill()
        SLTheme.separator.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
