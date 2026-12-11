import AppKit
import Editor
import Recognition
import SnaplineUI

/// Settings → Privacy: what Redact Sensitive Info looks for, how it hides it, and whether the
/// editor's Copy and Save redact first. Every control writes straight to `Settings`.
@MainActor
final class PrivacySettingsPane: NSView {
    private let settings: Settings
    /// One checkbox per kind, in `SensitiveKind.allCases` order.
    let kinds: [SensitiveKind: SLCheckbox] = Dictionary(uniqueKeysWithValues: SensitiveKind.allCases.map { ($0, SLCheckbox(title: PrivacySettingsPane.title($0))) })
    /// nil (the Blur tool's mode) first, then each style.
    static let styles: [RedactionStyle?] = [nil] + RedactionStyle.allCases.map { $0 }
    let style = SLDropdown(options: PrivacySettingsPane.styles.map { $0?.title ?? "Same as the Blur tool" })
    let beforeOutput = SLCheckbox(title: "Redact before Copy or Save")
    let kindsNote = SLLabel("Names are off at first: many ordinary capitalised words look like names.", style: .small)
    let outputNote = SLLabel("", style: .small)

    /// The settings' label for a kind: singular where the list reads better that way.
    static func title(_ kind: SensitiveKind) -> String {
        switch kind {
        case .email: "Email addresses"
        default: kind.title
        }
    }

    init(settings: Settings) {
        self.settings = settings
        super.init(frame: .zero)
        load()
        wire()
        layoutRows()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func load() {
        let on = settings.redactKinds
        for (kind, box) in kinds { box.isOn = on.contains(kind) }
        style.select(Self.styles.firstIndex(of: settings.redactStyle) ?? 0, fromUser: false)
        beforeOutput.isOn = settings.redactBeforeOutput
        outputNote.text = "Covers the editor, the copy or save right after a capture, and dragging a capture out. Image ▸ Redact Sensitive Info (⇧⌘B) does it any time. Inlay reads the text on this Mac; nothing is sent anywhere."
    }

    private func wire() {
        let s = settings
        for (kind, box) in kinds {
            box.onChange = { on in
                var set = s.redactKinds
                if on { set.insert(kind) } else { set.remove(kind) }
                s.redactKinds = set
            }
        }
        style.onChange = { s.redactStyle = Self.styles[$0] }
        beforeOutput.onChange = { s.redactBeforeOutput = $0 }
    }

    private func layoutRows() {
        func label(_ t: String) -> SLLabel {
            let l = SLLabel(t)
            l.alignment = .right
            return l
        }
        let noteWidth = 520 - GeneralSettingsPane.sideInset * 2 - GeneralSettingsPane.labelColumn - 16
        for note in [kindsNote, outputNote] {
            note.color = SLTheme.info
            note.maxWidth = noteWidth
        }
        // The kinds in one column, most common first, names (opt-in) last.
        let list = NSStackView(views: SensitiveKind.allCases.compactMap { kinds[$0] })
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 8
        let rows: [[NSView]] = [
            [label("Redact finds"), list],
            [NSGridCell.emptyContentView, kindsNote],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Hide them with"), style],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Editor"), beforeOutput],
            [NSGridCell.emptyContentView, outputNote],
        ]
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
        // The list's label sits level with its first checkbox.
        grid.row(at: 0).yPlacement = .top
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
