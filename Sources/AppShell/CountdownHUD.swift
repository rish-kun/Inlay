import AppKit
import SnaplineUI

/// The 3-2-1 countdown before a delayed screenshot. One-shot sleeps, nothing left running.
@MainActor
enum CountdownHUD {
    static func run(seconds: Int) async {
        let side: CGFloat = 120
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        let bg = HUDBackground(frame: NSRect(x: 0, y: 0, width: side, height: side))
        let label = SLLabel("", style: .display)
        label.alignment = .center
        label.frame = bg.bounds
        bg.addSubview(label)
        panel.contentView = bg
        let vf = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.frame ?? .zero
        panel.setFrameOrigin(NSPoint(x: vf.midX - side / 2, y: vf.midY - side / 2))
        for n in stride(from: seconds, through: 1, by: -1) {
            label.text = "\(n)"
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1))
        }
        panel.orderOut(nil)
        // Let the window server remove the HUD before the screen is captured.
        try? await Task.sleep(for: .milliseconds(80))
    }
}

private final class HUDBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.hudBackground.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 22, yRadius: 22).fill()
    }
}
