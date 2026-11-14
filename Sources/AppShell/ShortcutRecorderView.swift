import AppKit
import Carbon.HIToolbox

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

    public override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.stroke()

        let text: String
        let color: NSColor
        if isRecording {
            text = "Type shortcut…"
            color = .secondaryLabelColor
        } else if let hotkey {
            text = hotkey.displayString
            color = .labelColor
        } else {
            text = "Record Shortcut"
            color = .tertiaryLabelColor
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
    }
}
