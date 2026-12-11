import AppKit
import Recording
import SnaplineUI

/// Settings ▸ Capture ▸ Recording: frame rate and format, what the video shows (pointer, clicks,
/// keystrokes), sound, and the GIF export's defaults. Rows for the Capture pane's grid; every
/// control writes straight to `Settings`.
@MainActor
final class RecordingSettingsRows {
    private let settings: Settings
    let fps = SLDropdown(options: RecordingOptions.frameRates.map { "\($0) fps" })
    let codec = SLDropdown(options: ["H.264 (plays everywhere)", "HEVC (smaller files)"])
    let cursor = SLCheckbox(title: "Pointer")
    let clicks = SLCheckbox(title: "Clicks")
    let keys = SLCheckbox(title: "Keystrokes")
    let keysNote = SLLabel("", style: .small)
    let keysButton = SLButton(title: "Open Settings")
    static let audioChoices: [RecordingAudio] = [.none, .mic, .system, .both]
    let audio = SLDropdown(options: ["No sound", "Microphone", "System audio", "System audio and microphone"])
    let gifFPS = SLDropdown(options: GIFOptions.frameRates.map { "\($0) fps" })
    let gifWidth = SLDropdown(options: GIFOptions.widths.map { $0.map { "\($0) px wide" } ?? "Original width" })
    let note = SLLabel("", style: .small)
    private let trusted: () -> Bool

    init(settings: Settings, trusted: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.settings = settings
        self.trusted = trusted
        load()
        wire()
    }

    private func load() {
        fps.select(RecordingOptions.frameRates.firstIndex(of: settings.recordFPS) ?? 0, fromUser: false)
        codec.select(settings.recordCodec == .hevc ? 1 : 0, fromUser: false)
        cursor.isOn = settings.recordCursor
        clicks.isOn = settings.recordClicks
        keys.isOn = settings.recordKeys
        audio.select(Self.audioChoices.firstIndex(of: settings.recordAudio) ?? 0, fromUser: false)
        gifFPS.select(GIFOptions.frameRates.firstIndex(of: settings.gifFPS) ?? 1, fromUser: false)
        gifWidth.select(GIFOptions.widths.firstIndex(of: settings.gifWidth) ?? 0, fromUser: false)
        let key = settings.hotkeys[.record]?.displayString
        note.text = (key.map { "\($0) records an area you drag, or a window after Space. " } ?? "Give Record a shortcut in Hotkeys. ")
            + "Stop from the pill, the menu bar or the shortcut again. Recordings go to the save folder."
        updateKeysNote()
    }

    /// Keystrokes need Accessibility: said beside the box, with a way to it, while it's missing.
    func updateKeysNote() {
        let missing = keys.isOn && !trusted()
        keysNote.text = missing ? "Showing keystrokes needs Accessibility permission." : "Shortcuts only, such as ⌘C; never typed text."
        keysButton.isHidden = !missing
    }

    private func wire() {
        let s = settings
        fps.onChange = { s.recordFPS = RecordingOptions.frameRates[$0] }
        codec.onChange = { s.recordCodec = $0 == 1 ? .hevc : .h264 }
        cursor.onChange = { s.recordCursor = $0 }
        clicks.onChange = { s.recordClicks = $0 }
        keys.onChange = { [weak self] on in
            s.recordKeys = on
            self?.updateKeysNote()
        }
        keysButton.onPress = { AccessibilityPrompt.openSettings() }
        audio.onChange = { s.recordAudio = Self.audioChoices[$0] }
        gifFPS.onChange = { s.gifFPS = GIFOptions.frameRates[$0] }
        gifWidth.onChange = { s.gifWidth = GIFOptions.widths[$0] }
    }

    /// The section's rows: a separator, then label and controls.
    func rows(label: (String) -> NSView, noteWidth: CGFloat) -> [[NSView]] {
        for n in [keysNote, note] {
            n.color = SLTheme.info
            n.maxWidth = noteWidth
        }
        func row(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
            let r = NSStackView(views: views)
            r.spacing = spacing
            r.alignment = .centerY
            return r
        }
        let keysRow = row([keysNote, keysButton], spacing: 10)
        return [
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Recording"), row([fps, codec])],
            [label("Show"), row([cursor, clicks, keys], spacing: 18)],
            [NSGridCell.emptyContentView, keysRow],
            [label("Sound"), audio],
            [label("GIF export"), row([gifFPS, gifWidth])],
            [NSGridCell.emptyContentView, note],
        ]
    }
}
