import AppKit
import Pin
import SnaplineUI

/// Settings ▸ Capture ▸ Pins: how a new pin starts (its opacity, and whether clicks pass through
/// it). Each pin keeps its own after that. Rows for the Capture pane's grid; every control writes
/// straight to `Settings`.
@MainActor
final class PinSettingsRows {
    private let settings: Settings
    /// Percentages offered; a value set from the command line that isn't one of them is added.
    let percents: [Int]
    let opacity: SLDropdown
    let clickThrough = SLCheckbox(title: "Click-through")
    let note = SLLabel("", style: .small)

    init(settings: Settings) {
        self.settings = settings
        var p = [100, 80, 60, 50, 40, 30]
        if !p.contains(settings.pinOpacity) { p.append(settings.pinOpacity); p.sort(by: >) }
        percents = p
        opacity = SLDropdown(options: p.map { $0 == 100 ? "Opaque" : "\($0)% opacity" })
        opacity.select(p.firstIndex(of: settings.pinOpacity) ?? 0, fromUser: false)
        clickThrough.isOn = settings.pinClickThrough
        note.text = "Each pin keeps its own after that: 1 to 0 or ⌥-scroll over a pin sets its opacity. "
            + "A click-through pin comes back with \(PinWayBack.shortcutDisplay), by holding ⌘ over it, or from the menu bar."
        let s = settings, percents = p
        opacity.onChange = { s.pinOpacity = percents[$0] }
        clickThrough.onChange = { s.pinClickThrough = $0 }
    }

    /// The section's rows: a separator, then label and controls.
    func rows(label: (String) -> NSView, noteWidth: CGFloat) -> [[NSView]] {
        note.color = SLTheme.info
        note.maxWidth = noteWidth
        let row = NSStackView(views: [opacity, clickThrough])
        row.spacing = 18
        row.alignment = .centerY
        return [
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("New pins"), row],
            [NSGridCell.emptyContentView, note],
        ]
    }
}
