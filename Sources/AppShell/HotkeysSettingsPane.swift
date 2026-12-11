import AppKit
import SnaplineUI

/// Settings → Hotkeys: one kit-styled recorder per capture action.
@MainActor
final class HotkeysSettingsPane: NSView {
    private let settings: Settings
    private weak var hotkeys: HotkeyCenter?
    private var recorders: [HotkeyAction: ShortcutRecorderView] = [:]
    private var errorLabels: [HotkeyAction: SLLabel] = [:]
    private var localErrors: [HotkeyAction: HotkeyError] = [:]
    private var observer: NSObjectProtocol?

    static let actions: [(HotkeyAction, String)] = [
        (.allInOne, "All-in-One Capture"), (.fullscreen, "Fullscreen Screenshot"), (.area, "Area Capture"), (.repeatArea, "Repeat Area Capture"),
        (.activeWindow, "Capture Active Window"), (.anyWindow, "Capture Any Window"), (.delayed, "Delayed Screenshot (3s)"),
        (.ocr, "Recognize Text/QR"), (.scrolling, "Scrolling Capture"), (.scrollingUp, "Scrolling Capture (Up)"),
        (.manualScrolling, "Manual Scrolling Capture"), (.record, "Record Area or Window"),
    ]

    init(settings: Settings, hotkeys: HotkeyCenter?) {
        self.settings = settings
        self.hotkeys = hotkeys
        super.init(frame: .zero)
        build()
        observer = NotificationCenter.default.addObserver(forName: Settings.didChange, object: settings, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshErrors() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Assigns (or clears, with nil) a hotkey. Duplicates within Inlay are refused.
    @discardableResult
    func assign(_ hk: Hotkey?, to action: HotkeyAction) -> HotkeyError? {
        if let hk, settings.hotkeys.contains(where: { $0.key != action && $0.value == hk }) {
            localErrors[action] = .alreadyTaken
            recorders[action]?.hotkey = settings.hotkeys[action]
            refreshErrors()
            return .alreadyTaken
        }
        localErrors[action] = nil
        var all = settings.hotkeys
        all[action] = hk
        settings.hotkeys = all
        refreshErrors()
        return nil
    }

    func errorText(for action: HotkeyAction) -> String? {
        switch localErrors[action] ?? settings.hotkeyErrors[action] {
        case .alreadyTaken?: "Already in use"
        case .registrationFailed(let s)?: "Couldn't register (\(s))"
        case nil: nil
        }
    }

    private func refreshErrors() {
        for (action, label) in errorLabels {
            label.text = errorText(for: action) ?? ""
        }
    }

    private func build() {
        var rows: [[NSView]] = []
        for (action, title) in Self.actions {
            let l = SLLabel(title)
            l.alignment = .right
            let rec = ShortcutRecorderView()
            rec.hotkey = settings.hotkeys[action]
            rec.center = hotkeys
            rec.onChange = { [weak self] hk in self?.assign(hk, to: action) }
            rec.widthAnchor.constraint(equalToConstant: 216).isActive = true
            rec.heightAnchor.constraint(equalToConstant: 26).isActive = true
            let err = SLLabel("", style: .small)
            err.color = SLTheme.statusError
            recorders[action] = rec
            errorLabels[action] = err
            rows.append([l, rec, err])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 10
        grid.columnSpacing = 16
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = GeneralSettingsPane.labelColumn
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        let note1 = SLLabel("To use ⌘⇧3 / ⌘⇧4, first turn them off in System Settings → Keyboard → Keyboard Shortcuts → Screenshots.", style: .small)
        note1.maxWidth = 456
        let note2 = SLLabel("macOS can't tell Inlay when another app uses the same shortcut. If a shortcut does nothing, check other screenshot apps.", style: .small)
        note2.maxWidth = 456
        let notes = NSStackView(views: [note1, note2])
        notes.orientation = .vertical
        notes.alignment = .leading
        notes.spacing = 8
        let stack = NSStackView(views: [grid, notes])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: GeneralSettingsPane.sideInset),
            widthAnchor.constraint(equalToConstant: 520),
        ])
        refreshErrors()
    }
}
