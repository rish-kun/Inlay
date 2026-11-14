import AppKit
import Annotations
import Capture
import Editor
import Imaging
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
    private var editors: [ObjectIdentifier: EditorWindowController] = [:]

    override public init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        overlay = OverlayController(capture: capture)
        warmUpCapture()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.warmUpCapture() }
        }

        #if SNAPLINE_SELFTEST
        if runSelfTestIfRequested() { return }
        #endif

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snapline")

        // Task 13 replaces this menu (and removes the debug items).
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Debug: Area", action: #selector(debugArea), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Debug: Window", action: #selector(debugWindow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Debug: Editor", action: #selector(debugEditor), keyEquivalent: ""))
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

    @objc private func debugEditor() {
        Task {
            let display = DisplayInfo.containingMouse()
            guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { return }
            openEditor(cap.image, scale: display.scale)
        }
    }

    /// Temporary editor wiring until Task 12/13 provide real output actions.
    @discardableResult
    private func openEditor(_ image: CGImage, scale: CGFloat) -> EditorWindowController {
        let actions = EditorActions(
            copy: { img in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([NSImage(cgImage: img, size: .zero)])
            },
            save: { _ in }, saveAs: { _ in }, pin: { _ in })
        let editor = EditorWindowController(image: image, scale: scale, escCopies: true, actions: actions)
        let key = ObjectIdentifier(editor)
        editor.onClose = { [weak self] in self?.editors[key] = nil }
        editors[key] = editor
        editor.show()
        return editor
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

    #if SNAPLINE_SELFTEST
    /// Handles the self-test launch flags. Compiled only into the self-test build.
    private func runSelfTestIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--overlay-selftest") { runOverlaySelfTest(); return true }
        if args.contains("--editor-snapshot") { runEditorSnapshot(); return true }
        if args.contains("--editor-selftest") { runEditorSelfTest(); return true }
        return false
    }

    /// `--editor-selftest`: opens and closes an editor on a full-display capture 3 times and
    /// prints open time plus memory footprint before and after, then exits.
    private func runEditorSelfTest() {
        Task {
            await capture.warmUp()
            try? await Task.sleep(for: .seconds(1))
            var lines = [String(format: "footprint-idle-mb=%.1f", Self.footprintMB())]
            for _ in 0..<3 {
                if let line = await openAndCloseEditorOnce() { lines.append(line) }
                try? await Task.sleep(for: .milliseconds(800))
                lines.append(String(format: "footprint-closed-mb=%.1f", Self.footprintMB()))
            }
            print(lines.joined(separator: "\n"))
            if ProcessInfo.processInfo.environment["SNAPLINE_STAY"] == nil { exit(0) }
        }
    }

    /// Kept in its own scope so the capture and editor are released before memory is measured.
    private func openAndCloseEditorOnce() async -> String? {
        let display = DisplayInfo.containingMouse()
        guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { return nil }
        let start = ContinuousClock.now
        weak var weakEditor: EditorWindowController?
        do {
            let editor = openEditor(cap.image, scale: display.scale)
            weakEditor = editor
        }
        try? await Task.sleep(for: .milliseconds(10))
        let d = ContinuousClock.now - start
        let line = String(format: "editor-open-ms<=%.1f footprint-open-mb=%.1f",
                          Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000, Self.footprintMB())
        try? await Task.sleep(for: .milliseconds(800))
        weakEditor?.close()
        try? await Task.sleep(for: .milliseconds(300))
        return line + (weakEditor == nil ? " released=yes" : " released=NO")
    }

    /// `--editor-snapshot`: opens an editor on a screen capture, screenshots the editor window
    /// itself to ~/Library/Caches/Snapline-build/editor-snapshot.png and exits. Checks the UI's look.
    private func runEditorSnapshot() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/Snapline-build/editor-snapshot.png")
        Task {
            await capture.warmUp()
            let display = DisplayInfo.containingMouse()
            guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { exit(1) }
            let editor = openEditor(cap.image, scale: display.scale)
            if CommandLine.arguments.contains("--rect") {
                editor.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 200, y: 200, width: 500, height: 300)), style: .default)))
                editor.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 900, y: 700), to: CGPoint(x: 720, y: 520)), style: .default)))
            }
            try? await Task.sleep(for: .milliseconds(900))
            guard let id = editor.window.map({ CGWindowID($0.windowNumber) }),
                  let shot = try? await capture.captureWindow(id: id, ignoreShadow: true),
                  let data = try? ImageEncoder.encode(shot, as: .png, downscaleTo1x: false, scale: 1) else { exit(2) }
            try? data.write(to: url)
            print("wrote \(url.path) \(shot.width)x\(shot.height)")
            exit(0)
        }
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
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
    #endif
}
