import AppKit
import Carbon.HIToolbox
import SnaplineUI

/// A click-to-record shortcut field. While recording, global hotkeys are paused
/// so the combo being typed doesn't trigger a capture.
@MainActor
public final class ShortcutRecorderView: NSControl {
    public var hotkey: Hotkey? { didSet { needsDisplay = true } }
    public var onChange: ((Hotkey?) -> Void)?
    public weak var center: HotkeyCenter?

    private var isRecording = false { didSet { needsDisplay = true } }

    public override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 22) }
    public override var acceptsFirstResponder: Bool { true }

    public override func mouseDown(with event: NSEvent) {
        if isRecording { stop() } else { start() }
    }

    public override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        record(event)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    public override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    func beginRecording() { start() }

    private var windowObservers: [NSObjectProtocol] = []

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        stop()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // Closing the window or switching apps doesn't resign first responder, so stop
        // recording explicitly; otherwise global hotkeys would stay paused.
        for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
    }

    private func start() {
        guard window?.makeFirstResponder(self) == true else { return }
        isRecording = true
        center?.pauseAll()
    }

    private func stop() {
        guard isRecording else { return }
        isRecording = false
        center?.resumeAll()
    }

    private func record(_ event: NSEvent) {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if code == kVK_Escape && flags.isEmpty {
            stop()
            return
        }
        if (code == kVK_Delete || code == kVK_ForwardDelete) && flags.isEmpty {
            hotkey = nil
            stop()
            onChange?(nil)
            return
        }
        // A global shortcut needs at least one of ⌘⌃⌥.
        guard !flags.intersection([.command, .control, .option]).isEmpty else {
            NSSound.beep()
            return
        }
        let new = Hotkey(keyCode: UInt32(code), modifiers: flags.rawValue)
        hotkey = new
        stop()
        onChange?(new)
    }

    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius)
        (isRecording ? SLTheme.controlAccent.withAlphaComponent(0.18) : SLTheme.fieldBackground).setFill()
        path.fill()
        (isRecording ? SLTheme.controlAccent : SLTheme.separator).setStroke()
        path.lineWidth = isRecording ? 1.5 : 1
        path.stroke()

        let text: String
        let color: NSColor
        if isRecording {
            text = "Type shortcut…"
            color = SLTheme.info
        } else if let hotkey {
            text = hotkey.displayString
            color = SLTheme.label
        } else {
            text = "Record Shortcut"
            color = SLTheme.info
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.bodyFont, .foregroundColor: color]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
    }
}
