import AppKit
import Editor
import Imaging
import SnaplineUI

/// Settings → Advanced: colour picking, the extended canvas, text recognition, the scrolling
/// permission and Restore Previous Capture's history.
@MainActor
final class AdvancedSettingsPane: NSView {
    private let settings: Settings
    let colorFormat = SLDropdown(options: ["HEX  #FFC200", "HEX  FFC200", "CSS  rgba(255, 194, 0, 1)", "RGB  255, 194, 0", "OKLCH  oklch(84.6% 0.173 85.6)"])
    let contrast = SLRadioGroup(options: ["WCAG 2", "APCA"])
    let convertToSRGB = SLCheckbox(title: "Convert colors to sRGB")
    /// In `ExtendedCanvas.allCases` order.
    let extendedCanvas = SLRadioGroup(options: ["Image background", "Transparent"])
    let extendedNote = SLLabel("Shown past the image's edges.", style: .small)
    let ocrLanguage: SLDropdown
    let removeLineBreaks = SLCheckbox(title: "Remove line breaks")
    let accessibilityStatus = SLLabel("", style: .body)
    let openAccessibility = SLButton(title: "Allow in Settings…")
    let keepHistory = SLCheckbox(title: "Keep recent captures")
    let historyNote = SLLabel("The last 5 captures, kept unredacted in Caches for up to 7 days.", style: .small)
    let clearHistory = SLButton(title: "Clear Capture History…")
    /// Where Clear Capture History asks first.
    let confirmation = SLPopover()
    private let clearCaptureHistory: () -> Void

    /// Vision's accurate-model languages (macOS 15+). Listed here rather than asked from
    /// Vision, which would load it into the app just to show this menu.
    static let languages = ["en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR", "zh-Hans", "zh-Hant", "yue-Hans", "yue-Hant",
                            "ko-KR", "ja-JP", "ru-RU", "uk-UA", "th-TH", "vi-VT", "ar-SA", "ars-SA", "tr-TR", "id-ID",
                            "cs-CZ", "da-DK", "nl-NL", "no-NO", "nn-NO", "nb-NO", "ms-MY", "pl-PL", "ro-RO", "sv-SE"]

    init(settings: Settings, clearHistory: @escaping () -> Void = {}) {
        self.settings = settings
        clearCaptureHistory = clearHistory
        let names = ["Automatic"] + Self.languages.map { Locale.current.localizedString(forIdentifier: $0) ?? $0 }
        ocrLanguage = SLDropdown(options: names)
        super.init(frame: .zero)
        load()
        wire()
        layoutRows()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func load() {
        colorFormat.select(ColorFormat.allCases.firstIndex(of: settings.colorFormat) ?? 0, fromUser: false)
        contrast.select(ContrastMode.allCases.firstIndex(of: settings.contrastMode) ?? 0, fromUser: false)
        convertToSRGB.isOn = settings.convertToSRGB
        extendedCanvas.select(ExtendedCanvas.allCases.firstIndex(of: settings.extendedCanvas) ?? 0, fromUser: false)
        ocrLanguage.select(settings.ocrLanguage.flatMap { Self.languages.firstIndex(of: $0) }.map { $0 + 1 } ?? 0, fromUser: false)
        removeLineBreaks.isOn = settings.ocrRemoveLineBreaks
        keepHistory.isOn = settings.keepCaptureHistory
        clearHistory.isEnabled = settings.keepCaptureHistory
        refreshAccessibility()
    }

    private func wire() {
        let s = settings
        colorFormat.onChange = { s.colorFormat = ColorFormat.allCases[$0] }
        contrast.onChange = { s.contrastMode = ContrastMode.allCases[$0] }
        convertToSRGB.onChange = { s.convertToSRGB = $0 }
        extendedCanvas.onChange = { s.extendedCanvas = ExtendedCanvas.allCases[$0] }
        ocrLanguage.onChange = { s.ocrLanguage = $0 == 0 ? nil : Self.languages[$0 - 1] }
        removeLineBreaks.onChange = { s.ocrRemoveLineBreaks = $0 }
        // Turning it off forgets what's kept.
        keepHistory.onChange = { [clearCaptureHistory, clearHistory] on in
            s.keepCaptureHistory = on
            clearHistory.isEnabled = on
            if !on { clearCaptureHistory() }
        }
        clearHistory.onPress = { [weak self, clearCaptureHistory] in
            guard let self else { return }
            ClearHistoryConfirmation.show(in: confirmation, relativeTo: clearHistory) {
                clearCaptureHistory()
                Toast.show("Capture history cleared")
            }
        }
        openAccessibility.onPress = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    private var keyObserver: NSObjectProtocol?

    /// Re-read when the window comes back (the user may have just changed it).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        guard let window else { return }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccessibility() }
        }
    }

    private func refreshAccessibility() {
        let ok = AccessibilityPrompt.isTrusted
        accessibilityStatus.text = ok ? "Can scroll for you" : "Not allowed"
        accessibilityStatus.color = ok ? SLTheme.label : SLTheme.info
        openAccessibility.isHidden = ok
    }

    private func layoutRows() {
        func label(_ t: String) -> SLLabel {
            let l = SLLabel(t)
            l.alignment = .right
            return l
        }
        colorFormat.widthAnchor.constraint(equalToConstant: 216).isActive = true
        ocrLanguage.widthAnchor.constraint(equalToConstant: 216).isActive = true
        for note in [historyNote, extendedNote] {
            note.color = SLTheme.info
            note.maxWidth = 520 - GeneralSettingsPane.sideInset * 2 - GeneralSettingsPane.labelColumn - 16
        }
        let access = NSStackView(views: [accessibilityStatus, openAccessibility])
        access.spacing = 10
        let rows: [[NSView]] = [
            [label("Color format"), colorFormat],
            [label("Contrast"), contrast],
            [label("Color space"), convertToSRGB],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Extended canvas"), extendedCanvas],
            [NSGridCell.emptyContentView, extendedNote],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Text recognition"), ocrLanguage],
            [NSGridCell.emptyContentView, removeLineBreaks],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Scrolling capture"), access],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Restore Previous"), keepHistory],
            [NSGridCell.emptyContentView, historyNote],
            [NSGridCell.emptyContentView, clearHistory],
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
