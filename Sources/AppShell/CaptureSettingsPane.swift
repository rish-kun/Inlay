import AppKit
import SnaplineUI

/// Settings → Capture: window captures (shadow and padding), hiding the desktop's icons, the
/// crosshair lines, and how the all-in-one capture works.
@MainActor
final class CaptureSettingsPane: NSView {
    private let settings: Settings
    let windowShadow = SLCheckbox(title: "Window shadow")
    let padding = SLSlider(value: 0, range: 0...100)
    let paddingValue = SLLabel("", style: .body)
    let paddingNote = SLLabel("Space around window captures, on the window background chosen in General.", style: .small)
    let hideIcons = SLCheckbox(title: "Hide desktop icons while capturing")
    let hideIconsNote = SLLabel("Screen and area captures show your wallpaper where the icons are. Your desktop itself doesn't change.",
                                style: .small)
    let crosshair = SLCheckbox(title: "Crosshair lines across the screen")
    let allInOneNote = SLLabel("", style: .small)
    /// Screen recording's rows (RecordingSettingsRows.swift).
    lazy var recording = RecordingSettingsRows(settings: settings)
    /// New pins' defaults (PinSettingsRows.swift).
    lazy var pins = PinSettingsRows(settings: settings)

    init(settings: Settings) {
        self.settings = settings
        super.init(frame: .zero)
        load()
        wire()
        layoutRows()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func load() {
        windowShadow.isOn = settings.windowShadow
        padding.value = Double(settings.windowPadding)
        paddingValue.text = Self.paddingText(settings.windowPadding)
        hideIcons.isOn = settings.hideDesktopIcons
        crosshair.isOn = settings.crosshairLines
        let key = settings.hotkeys[.allInOne]?.displayString
        allInOneNote.text = (key.map { "\($0) opens it. " } ?? "Give it a shortcut in Hotkeys. ")
            + "Drag for an area, or press 1–6 for Area, Window, Fullscreen, Scrolling, Text or Record; T sets a timer, R brings back the previous area."
    }

    static func paddingText(_ points: Int) -> String { points == 0 ? "None" : "\(points) pt" }

    private func wire() {
        let s = settings
        windowShadow.onChange = { s.windowShadow = $0 }
        padding.onChange = { [weak self] v, final in
            let pts = Int(v.rounded())
            self?.paddingValue.text = Self.paddingText(pts)
            if final { s.windowPadding = pts }
        }
        hideIcons.onChange = { s.hideDesktopIcons = $0 }
        crosshair.onChange = { s.crosshairLines = $0 }
    }

    private func layoutRows() {
        func label(_ t: String) -> SLLabel {
            let l = SLLabel(t)
            l.alignment = .right
            return l
        }
        let noteWidth = 520 - GeneralSettingsPane.sideInset * 2 - GeneralSettingsPane.labelColumn - 16
        for note in [paddingNote, hideIconsNote, allInOneNote] {
            note.color = SLTheme.info
            note.maxWidth = noteWidth
        }
        padding.widthAnchor.constraint(equalToConstant: 180).isActive = true
        paddingValue.color = SLTheme.info
        let paddingRow = NSStackView(views: [padding, paddingValue])
        paddingRow.spacing = 10
        let rows: [[NSView]] = [
            [label("Window capture"), windowShadow],
            [label("Padding"), paddingRow],
            [NSGridCell.emptyContentView, paddingNote],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Desktop"), hideIcons],
            [NSGridCell.emptyContentView, hideIconsNote],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Area selection"), crosshair],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("All-in-One"), allInOneNote],
        ] + recording.rows(label: label, noteWidth: noteWidth) + pins.rows(label: label, noteWidth: noteWidth)
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 12
        grid.columnSpacing = 16
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = GeneralSettingsPane.labelColumn
        for i in 0..<grid.numberOfRows {
            let row = grid.row(at: i)
            row.yPlacement = .center
            if let sepView = row.cell(at: 0).contentView as? SLSeparator {
                row.mergeCells(in: NSRange(location: 0, length: 2))
                row.topPadding = 6
                row.bottomPadding = 6
                sepView.widthAnchor.constraint(equalToConstant: 520 - GeneralSettingsPane.sideInset * 2).isActive = true
            }
        }
        // The all-in-one note starts level with its label.
        grid.row(at: rows.firstIndex { $0.last === allInOneNote } ?? 0).yPlacement = .top
        grid.row(at: rows.firstIndex { $0.last === recording.note } ?? 0).yPlacement = .top
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 520),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: GeneralSettingsPane.sideInset),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }
}
