import AppKit
import Capture

/// One warmed overlay panel per screen, built ahead of time so showing one is instant.
/// Rebuilt when displays change and after wake.
@MainActor
final class OverlayPanelPool {
    private(set) var panels: [CGDirectDisplayID: (panel: OverlayPanel, layers: OverlayLayers)] = [:]
    private var observers: [NSObjectProtocol] = []
    var onRebuild: (() -> Void)?

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        })
    }

    func rebuild() {
        for entry in panels.values { entry.panel.orderOut(nil) }
        panels = [:]
        for screen in NSScreen.screens {
            let display = DisplayInfo(screen: screen)
            let panel = OverlayPanel(frame: screen.frame)
            let layers = OverlayLayers(root: panel.overlayView.layer!, scale: display.scale)
            // Warm-up: let the window server set up the window once, invisibly.
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.orderOut(nil)
            panel.alphaValue = 1
            panels[display.id] = (panel, layers)
        }
        onRebuild?()
    }
}
