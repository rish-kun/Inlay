import AppKit
import Editor
import Imaging
import InlayProtocol
import SnaplineUI

/// Settings → Advanced: colour picking, the extended canvas, text recognition, the scrolling
/// permission, Restore Previous Capture's history and the `inlay` command line.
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
    /// What uses the network: only Unsplash backgrounds, and only when asked for.
    let networkNote = SLLabel("Inlay goes online only to browse and download Unsplash backgrounds, when you open that tab in a backdrop's backgrounds or an agent asks for one.",
                              style: .small)
    /// Where Clear Capture History asks first.
    let confirmation = SLPopover()
    private let clearCaptureHistory: () -> Void

    // Command line (spec §6): the gate, the symlink and the PATH hint.
    let allowCommandLine = SLCheckbox(title: "Allow command-line control")
    let commandLineNote = SLLabel("Lets the inlay command and your agents capture and edit in the background.",
                                  style: .small)
    /// Off by default: the menu-bar icon's dot is the only sign while a command runs.
    let notifyOnCommandLineCapture = SLCheckbox(title: "Notify when the command line captures")
    /// On by default: the app installs the agent skill for the agents it finds, and refreshes it.
    let keepAgentSkill = SLCheckbox(title: "Keep the agent skill installed")
    /// Which agents have it, as the PATH line says where the link is.
    let agentSkillNote = SLLabel("", style: .small)
    let installCLI = SLButton(title: "Install Command-Line Tool")
    let uninstallCLI = SLButton(title: "Uninstall")
    let cliStatus = SLLabel("", style: .small)
    /// `export PATH=…` for ~/.zprofile, shown when the link's folder isn't on the login shell's PATH.
    let pathLine = SLLabel("", style: .small)
    let copyPathLine = SLButton(title: "Copy Line")
    /// MCP clients (Claude Desktop, Cursor, …) start `inlay mcp` themselves, from their own config;
    /// this copies the entry they need, pointing at the CLI inside this app.
    let mcpLabel = SLLabel("Use with MCP clients", style: .body)
    let copyMCPConfig = SLButton(title: "Copy Config")
    let mcpNote = SLLabel("Paste into your MCP client's settings.", style: .small)
    private let cliInstaller: CLIInstaller
    private let skillInstaller: SkillInstaller
    /// The login shell's PATH, once read (nil until then, or if it can't be).
    private(set) var loginPath: String?
    /// Run once, the first time Settings is the key window (never in tests, whose windows aren't key).
    private var readLoginPath: (@Sendable () async -> String?)?

    /// Vision's accurate-model languages (macOS 15+). Listed here rather than asked from
    /// Vision, which would load it into the app just to show this menu.
    static let languages = ["en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR", "zh-Hans", "zh-Hant", "yue-Hans", "yue-Hant",
                            "ko-KR", "ja-JP", "ru-RU", "uk-UA", "th-TH", "vi-VT", "ar-SA", "ars-SA", "tr-TR", "id-ID",
                            "cs-CZ", "da-DK", "nl-NL", "no-NO", "nn-NO", "nb-NO", "ms-MY", "pl-PL", "ro-RO", "sv-SE"]

    /// `readLoginPath` nil skips reading the login shell's PATH (tests set it with `applyLoginPath`).
    /// The skill installer defaults to the same bundle and home folder as `cliInstaller`, so a test's
    /// temporary home is never mixed with the real one.
    init(settings: Settings, clearHistory: @escaping () -> Void = {}, cliInstaller: CLIInstaller = CLIInstaller(),
         skillInstaller: SkillInstaller? = nil,
         readLoginPath: (@Sendable () async -> String?)? = { await CLIInstaller.loginShellPath() }) {
        self.settings = settings
        clearCaptureHistory = clearHistory
        self.cliInstaller = cliInstaller
        let contents = cliInstaller.helper.deletingLastPathComponent().deletingLastPathComponent()
        self.skillInstaller = skillInstaller
            ?? SkillInstaller(resources: contents.appendingPathComponent("Resources", isDirectory: true), home: cliInstaller.home)
        let names = ["Automatic"] + Self.languages.map { Locale.current.localizedString(forIdentifier: $0) ?? $0 }
        ocrLanguage = SLDropdown(options: names)
        super.init(frame: .zero)
        load()
        wire()
        layoutRows()
        self.readLoginPath = readLoginPath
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
        refreshCommandLine()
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
            NSWorkspace.shared.open(AccessibilityPrompt.settingsURL)
        }
        allowCommandLine.onChange = { s.allowCommandLine = $0 }
        notifyOnCommandLineCapture.onChange = { s.notifyOnCommandLineCapture = $0 }
        // The app delegate installs it when this turns on; off, nothing installed is removed.
        keepAgentSkill.onChange = { [weak self] on in
            s.keepAgentSkill = on
            self?.refreshCommandLine()
        }
        installCLI.onPress = { [weak self] in self?.installCommandLineTool() }
        uninstallCLI.onPress = { [weak self] in self?.uninstallCommandLineTool() }
        copyPathLine.onPress = { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pathLine.text, forType: .string)
            Toast.show("Copied")
        }
        copyMCPConfig.onPress = { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Self.mcpConfig(command: cliInstaller.helper.path), forType: .string)
            Toast.show("Copied")
        }
    }

    // MARK: - Command line

    /// Folders, besides ~/.local/bin, to look in for an existing link: the login shell's PATH once
    /// it's read. (The app's own PATH is launchd's, which knows nothing about the user's folders.)
    private var searchPath: [URL] {
        (loginPath ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: String($0), isDirectory: true) }
    }

    func applyLoginPath(_ path: String?) {
        loginPath = path
        refreshCommandLine()
    }

    /// Install links `~/.local/bin/inlay` and turns the gate on (the CLI can't turn it on itself).
    func installCommandLineTool() {
        // Re-point a link that's elsewhere on PATH (from `inlay install --dir`); otherwise ~/.local/bin.
        let dir = cliInstaller.findInstalled(searchPath: searchPath)?.directory ?? cliInstaller.defaultDirectory
        do {
            try cliInstaller.install(into: dir)
        } catch {
            refreshCommandLine(error: error.description)
            return
        }
        settings.allowCommandLine = true
        // The skill comes with the tool: two small files, for the agents that are set up.
        if settings.keepAgentSkill { skillInstaller.refresh() }
        refreshCommandLine()
        Toast.show("Command-line tool installed")
    }

    /// Removes the link only if it points into an Inlay bundle; the gate stays as it is.
    func uninstallCommandLineTool() {
        guard let found = cliInstaller.findInstalled(searchPath: searchPath) else { return refreshCommandLine() }
        do {
            try cliInstaller.uninstall(from: found.directory)
        } catch {
            refreshCommandLine(error: error.description)
            return
        }
        refreshCommandLine()
        Toast.show("Command-line tool removed")
    }

    func refreshCommandLine(error: String? = nil) {
        allowCommandLine.isOn = settings.allowCommandLine
        notifyOnCommandLineCapture.isOn = settings.notifyOnCommandLineCapture
        keepAgentSkill.isOn = settings.keepAgentSkill
        agentSkillNote.text = agentSkillStatus
        let home = cliInstaller.home
        func short(_ url: URL) -> String { CLIInstaller.abbreviate(url.path, home: home) }
        var status: String
        var linkDir: URL?
        var installed = false
        if !cliInstaller.helperExists {
            status = "This copy of Inlay has no command-line tool."
            installCLI.isEnabled = false
        } else if let found = cliInstaller.findInstalled(searchPath: searchPath) {
            let link = short(cliInstaller.linkURL(in: found.directory))
            linkDir = found.directory
            if found.state == .installed {
                status = "Installed at \(link)"
                installed = true
            } else {
                status = "\(link) is linked to another copy of Inlay."
            }
            installCLI.isEnabled = true
        } else if cliInstaller.state(in: cliInstaller.defaultDirectory) == .foreign {
            status = "\(short(cliInstaller.linkURL(in: cliInstaller.defaultDirectory))) exists and isn't Inlay's."
            installCLI.isEnabled = false
        } else {
            status = "Not installed"
            installCLI.isEnabled = true
        }
        installCLI.isHidden = installed
        uninstallCLI.isHidden = linkDir == nil
        cliStatus.text = error ?? status
        cliStatus.color = error == nil ? SLTheme.info : SLTheme.statusError
        copyMCPConfig.isEnabled = cliInstaller.helperExists
        // The PATH hint, once the login shell's PATH is known and the folder isn't on it.
        if let linkDir, let loginPath, !CLIInstaller.isOnPath(linkDir, pathValue: loginPath, home: home) {
            pathLine.text = CLIInstaller.pathLine(for: linkDir, home: home)
            cliStatus.text = (error ?? status) + " \(short(linkDir)) isn't on your PATH; add this line to ~/.zprofile:"
            showsPathHint = true
        } else {
            showsPathHint = false
        }
        syncCommandLineRows()
    }

    private var showsPathHint = false

    /// The `mcpServers` entry for an MCP client's config. The bundled CLI's own path, not the
    /// ~/.local/bin link: clients don't expand `~`, and the link may not exist.
    static func mcpConfig(command: String) -> String {
        """
        {
          "mcpServers": {
            "inlay": {
              "command": \(JSON.string(command).serialized()),
              "args": ["mcp"]
            }
          }
        }
        """
    }

    private var agentSkillStatus: String {
        guard skillInstaller.hasSkill else { return "This copy of Inlay has no agent skill." }
        guard settings.keepAgentSkill else { return "Off: agents' skill folders are left as they are." }
        let agents = skillInstaller.setUpAgents
        if agents.isEmpty { return "Installs itself once Claude Code or Codex is set up." }
        return "Installed for \(SkillInstaller.names(agents))."
    }

    /// The hint rows take no room while hidden. (The grid sets its views' `isHidden` from their
    /// rows', so both are set here, after the grid exists.)
    private func syncCommandLineRows() {
        for v in [pathLine, copyPathLine] {
            grid?.cell(for: v)?.row?.isHidden = !showsPathHint
            v.isHidden = !showsPathHint
        }
    }

    private var keyObserver: NSObjectProtocol?
    private var grid: NSGridView?

    /// Re-read when the window comes back (the user may have just changed it).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        guard let window else { return }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshAccessibility()
                self?.refreshCommandLine()
                self?.startReadingLoginPath()
            }
        }
        if window.isKeyWindow { startReadingLoginPath() }
    }

    private func startReadingLoginPath() {
        guard let read = readLoginPath else { return }
        readLoginPath = nil
        Task { [weak self] in
            let path = await read()
            self?.applyLoginPath(path)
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
        for note in [historyNote, extendedNote, networkNote, commandLineNote, agentSkillNote, cliStatus, pathLine, mcpNote] {
            note.color = SLTheme.info
            note.maxWidth = 520 - GeneralSettingsPane.sideInset * 2 - GeneralSettingsPane.labelColumn - 16
        }
        let access = NSStackView(views: [accessibilityStatus, openAccessibility])
        access.spacing = 10
        // One above the other: side by side, Install Command-Line Tool and Uninstall (both shown
        // when the link points at another copy) are wider than the column and were cut off.
        let cliButtons = NSStackView(views: [installCLI, uninstallCLI])
        cliButtons.orientation = .vertical
        cliButtons.alignment = .leading
        cliButtons.spacing = 8
        cliButtons.detachesHiddenViews = true
        pathLine.color = SLTheme.label
        let mcp = NSStackView(views: [mcpLabel, copyMCPConfig])
        mcp.spacing = 10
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
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Network"), networkNote],
            [SLSeparator(), NSGridCell.emptyContentView],
            [label("Command line"), allowCommandLine],
            [NSGridCell.emptyContentView, commandLineNote],
            [NSGridCell.emptyContentView, notifyOnCommandLineCapture],
            [NSGridCell.emptyContentView, keepAgentSkill],
            [NSGridCell.emptyContentView, agentSkillNote],
            [NSGridCell.emptyContentView, cliButtons],
            [NSGridCell.emptyContentView, cliStatus],
            [NSGridCell.emptyContentView, pathLine],
            [NSGridCell.emptyContentView, copyPathLine],
            [NSGridCell.emptyContentView, mcp],
            [NSGridCell.emptyContentView, mcpNote],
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
        self.grid = grid
        syncCommandLineRows()
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 520),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: GeneralSettingsPane.sideInset),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }
}
