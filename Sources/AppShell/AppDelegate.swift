import AppKit
import Capture
import Overlay
import os

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let didRequestScreenCaptureKey = "didRequestScreenCaptureAccess"
    private let log = Logger(subsystem: "dev.snapline.Snapline", category: "app")

    private var statusItem: NSStatusItem?
    let capture = CaptureService()
    private(set) var overlay: OverlayController?
    private var wakeObserver: NSObjectProtocol?

    override public init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        overlay = OverlayController(capture: capture)
        warmUpCapture()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.warmUpCapture() }
        }

        if CommandLine.arguments.contains("--overlay-selftest") {
            runOverlaySelfTest()
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snapline")

        // Task 13 replaces this menu (and removes the debug items).
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Debug: Area", action: #selector(debugArea), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Debug: Window", action: #selector(debugWindow), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Snapline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        item.menu = menu
        statusItem = item

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.didRequestScreenCaptureKey) {
            defaults.set(true, forKey: Self.didRequestScreenCaptureKey)
            CGRequestScreenCaptureAccess()
        }
    }

    /// The first ScreenCaptureKit call in a process is slow; pay it at launch and after wake.
    private func warmUpCapture() {
        guard Permissions.screenCaptureGranted else { return }
        Task { await capture.warmUp() }
    }

    @objc private func debugArea() { debugRun(.area) }
    @objc private func debugWindow() { debugRun(.window) }

    private func debugRun(_ mode: OverlayMode) {
        let t = ContinuousClock.now
        Task {
            guard let overlay else { return }
            let result = await overlay.run(mode: mode, showsCursor: false, triggeredAt: t)
            switch result {
            case .area(let img, _, let rect): log.notice("debug area \(img.width)x\(img.height) px, \(rect.debugDescription, privacy: .public)")
            case .window(let id): log.notice("debug window \(id)")
            case .cancelled: log.notice("debug cancelled")
            case .failed(let e): log.error("debug failed \(String(describing: e), privacy: .public)")
            }
        }
    }

    /// `--overlay-selftest`: opens and cancels the overlay 5 times, prints latencies, exits.
    private func runOverlaySelfTest() {
        Task {
            await capture.warmUp()
            try? await Task.sleep(for: .milliseconds(500))
            var lines: [String] = []
            for _ in 0..<5 {
                guard let overlay else { break }
                let t = ContinuousClock.now
                let run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: t) }
                try? await Task.sleep(for: .milliseconds(350))
                overlay.cancel()
                _ = await run.value
                lines.append(String(format: "overlay-latency-ms=%.1f", overlay.lastLatencyMs ?? -1))
                try? await Task.sleep(for: .milliseconds(200))
            }
            print(lines.joined(separator: "\n"))
            exit(0)
        }
    }
}
