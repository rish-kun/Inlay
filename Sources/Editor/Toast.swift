import AppKit
import SnaplineUI

/// A brief HUD message at the bottom of the screen under the cursor (Shottr-style).
@MainActor
public enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    public static var isVisible: Bool { panel?.isVisible ?? false }

    /// Hides any toast immediately. Returns true if one was showing.
    @discardableResult
    public static func hideNow() -> Bool {
        hideWork?.cancel()
        hideWork = nil
        guard let p = panel else { return false }
        let wasVisible = p.isVisible
        p.orderOut(nil)
        panel = nil
        return wasVisible
    }

    public static func show(_ text: String) {
        hideWork?.cancel()
        let size = NSSize(width: 360, height: 54)
        let p = panel ?? makePanel(size: size)
        panel = p
        let label = SLLabel(text, style: .hud)
        label.alignment = .center
        label.frame = NSRect(x: 12, y: 0, width: size.width - 24, height: size.height)
        p.contentView?.subviews.filter { $0 is SLLabel }.forEach { $0.removeFromSuperview() }
        p.contentView?.addSubview(label)

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 60))
        p.alphaValue = 1
        p.orderFrontRegardless()

        // One-shot work item, no repeating timer.
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    panel?.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        panel?.orderOut(nil)
                        panel = nil   // release it; toasts are rare
                    }
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private static func makePanel(size: NSSize) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        blur.material = .hudWindow
        blur.state = .active
        blur.blendingMode = .behindWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        p.contentView = blur
        return p
    }
}
