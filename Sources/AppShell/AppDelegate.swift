import AppKit
import Annotations
import Capture
import Editor
import Imaging
import Layouts
import Overlay
import SnaplineUI
import os

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = Settings.shared
    let capture = CaptureService()
    private(set) var overlay: OverlayController?
    private(set) var coordinator: CaptureCoordinator?
    let hotkeys = HotkeyCenter()
    private var statusMenu: StatusMenu?
    private var observers: [NSObjectProtocol] = []
    /// The `inlay` command line's socket, while Allow command-line control is on.
    private var cliServer: CLIServer?
    private var cliSessions: CLISessions?

    override public init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        // Allowed after this, Screen Recording needs a relaunch (the welcome guide says so).
        OnboardingWindow.screenGrantedAtLaunch = Permissions.screenCaptureGranted
        SLHaptics.isEnabled = settings.hapticFeedback
        #if !SNAPLINE_SELFTEST
        // The editor's tool options are remembered across editors and launches (self-test runs start from the defaults).
        ToolStyleMemory.shared = ToolStyleMemory(store: .standard)
        #endif
        let overlay = OverlayController(capture: capture)
        self.overlay = overlay
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: overlay)
        coordinator?.hotkeys = hotkeys
        CaptureOptionsSync.start(settings: settings, capture: capture, overlay: overlay)
        // Files behind copies from runs that ended without handing them over (a crash, say).
        var staleCopies = [SharedPNG.directory]
        #if !SNAPLINE_SELFTEST
        // Where versions before the Clipboard folder put them.
        staleCopies.append(FileManager.default.temporaryDirectory)
        #endif
        DispatchQueue.global(qos: .background).async { [staleCopies] in SharedPNG.sweepStaleFiles(in: staleCopies) }
        #if !SNAPLINE_SELFTEST
        // Self-test builds capture the real screen: they never keep captures.
        let history = CaptureHistory(directory: CaptureHistory.standardDirectory)
        coordinator?.history = history
        // With history off, the newest capture alone is kept, so opening Inlay again brings it back.
        let lastCapture = CaptureHistory(directory: CaptureHistory.lastCaptureDirectory, limit: 1)
        coordinator?.lastCapture = lastCapture
        // Per-app styles: self-test builds leave them off too, so they never learn from (or change) the user's.
        let styles = AppStyles(file: AppStyles.standardFile)
        coordinator?.styles = styles
        SettingsWindowController.appStyles = styles
        // Background photos a style or a kept capture still uses are never pruned.
        BackgroundStore.references.register("styles", styles.photoSource)
        BackgroundStore.references.register("history") { [history, lastCapture] in history.photoIDs().union(lastCapture.photoIDs()) }
        // Expired captures go at launch; with the setting off, the history left from before goes too
        // (the last capture stays), and with it on, the last-capture store isn't used.
        if settings.keepCaptureHistory {
            history.prune()
            lastCapture.removeAll()
        } else {
            history.removeAll()
            lastCapture.prune()
        }
        #endif
        SettingsWindowController.clearCaptureHistory = { [weak self] in self?.coordinator?.clearCaptureHistory() }
        ThumbnailPanel.prepare()
        // The card never takes key focus; it holds Return and Esc as hot keys while it wants them.
        ThumbnailPanel.keyGrab = ThumbnailKeyGrab(
            grab: { [weak self] code, action in self?.hotkeys.registerTemporary(keyCode: code, action) },
            release: { [weak self] id in self?.hotkeys.unregisterTemporary(id) })
        // Pins: Settings' defaults, the click-through way-back shortcut, Difference's screen snapshot.
        PinSupport.install(hotkeys: hotkeys, settings: settings)
        // Combine… on a fanned-out stack: its captures in the layout window.
        ThumbnailPanel.onCombine = { [weak self] captures in
            self?.coordinator?.showLayout(captures.map { LayoutImage(image: $0.image, scale: $0.scale) })
        }
        // Compare on a fanned-out pair: older card as before, newer as after, in the Compare window.
        ThumbnailPanel.onCompare = { [weak self] pair in
            self?.coordinator?.openCompare(before: CompareInput(image: pair.before.image, scale: pair.before.scale),
                                           after: CompareInput(image: pair.after.image, scale: pair.after.scale))
        }
        warmUpCapture()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.warmUpCapture() }
        })

        #if SNAPLINE_SELFTEST
        if runSelfTestIfRequested() { return }
        #endif

        hotkeys.onTrigger = { [weak self] action in self?.hotkeyFired(action) }
        registerHotkeys()
        coordinator?.recorder.onRecordingChanged = { [weak self] in self?.updateStatusItem() }
        updateStatusItem()
        appliedHotkeys = settings.hotkeys
        appliedHideIcon = settings.hideMenuBarIcon
        updateCommandLine()
        // A new or updated copy of the app refreshes the agent skill it ships (off the main thread);
        // only an installed copy does this by itself, never a build run from a build folder.
        appliedKeepAgentSkill = settings.keepAgentSkill
        if appliedKeepAgentSkill, SkillInstaller.isInstalledApp(Bundle.main.bundleURL) { refreshAgentSkill() }
        observers.append(NotificationCenter.default.addObserver(forName: Settings.didChange, object: settings, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        })

        // The welcome guide on a first launch, or at Screen Recording while that's off. It asks for
        // the permission through the system's prompt itself, from its Open System Settings button.
        OnboardingWindow.settings = settings
        OnboardingWindow.onTakeCapture = { [weak self] in Task { await self?.coordinator?.perform(.area) } }
        OnboardingWindow.showAtLaunchIfNeeded()
    }

    /// Open editors keep what they show for Restore Previous Capture, as they would on close; a
    /// copy still promised to the clipboard is handed over, so it pastes after Inlay quits.
    public func applicationWillTerminate(_ notification: Notification) {
        cliServer?.stop()
        coordinator?.keepOpenEditorsForQuit()
        PasteboardWriter.shared.fulfillForQuit()
    }

    /// Opening the app again (from Spotlight, Finder or the Dock) with no window showing brings
    /// back the last capture in an editor, as last edited; with no capture kept, it opens Settings.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        guard let coordinator else { showSettings(nil); return true }
        coordinator.reopenLastCapture { [weak self] in self?.showSettings(nil) }
        return true
    }

    private var appliedHotkeys: [HotkeyAction: Hotkey] = [:]
    private var appliedHideIcon = false

    private func settingsChanged() {
        SLHaptics.isEnabled = settings.hapticFeedback
        if settings.hotkeys != appliedHotkeys {
            appliedHotkeys = settings.hotkeys
            registerHotkeys()
        }
        if settings.hideMenuBarIcon != appliedHideIcon {
            appliedHideIcon = settings.hideMenuBarIcon
            updateStatusItem()
        }
        if commandLineWanted != appliedCommandLine { updateCommandLine() }
        // Turned back on (in Settings or by `inlay settings set`): install it now, not at next launch.
        if settings.keepAgentSkill != appliedKeepAgentSkill {
            appliedKeepAgentSkill = settings.keepAgentSkill
            if appliedKeepAgentSkill { refreshAgentSkill() }
        }
    }

    private var appliedKeepAgentSkill = true

    private func refreshAgentSkill() {
        #if !SNAPLINE_SELFTEST
        // Self-test builds run on the developer's own account: they never touch real agent folders.
        SkillInstaller().refreshInBackground()
        #endif
    }

    // MARK: - Command line

    private var appliedCommandLine = false
    private var commandLineWanted: Bool { CLIServer.enabledOverride ?? settings.allowCommandLine }

    /// The socket exists only while the setting is on: off, the command line costs nothing.
    private func updateCommandLine() {
        appliedCommandLine = commandLineWanted
        guard appliedCommandLine, let coordinator else {
            cliServer?.stop()
            cliServer = nil
            return
        }
        guard cliServer == nil else { return }
        let sessions = cliSessions ?? CLISessions(coordinator: coordinator)
        cliSessions = sessions
        cliServer = CLIServer.startForApp(coordinator: coordinator, settings: settings, sessions: sessions)
        cliServer?.onActivity = { [weak self] active in self?.statusMenu?.setCommandLineActive(active) }
    }

    // MARK: - Hotkeys and menu

    private func registerHotkeys() {
        var errors: [HotkeyAction: HotkeyError] = [:]
        for action in HotkeyAction.allCases { hotkeys.unregister(action) }
        for (action, hk) in settings.hotkeys {
            if let e = hotkeys.register(hk, for: action) { errors[action] = e }
        }
        settings.hotkeyErrors = errors
    }

    private func hotkeyFired(_ action: HotkeyAction) {
        let t = ContinuousClock.now
        let kind: CaptureKind
        switch action {
        case .fullscreen: kind = .fullscreen
        case .area: kind = .area
        case .repeatArea: kind = .repeatArea
        case .activeWindow: kind = .activeWindow
        case .anyWindow: kind = .anyWindow
        case .delayed: kind = .delayed
        case .scrolling: kind = .scrolling
        case .scrollingUp: kind = .scrollingUp
        case .manualScrolling: kind = .manualScrolling
        case .ocr:
            Task { await coordinator?.recognizeText() }
            return
        case .allInOne:
            Task { await coordinator?.performAllInOne(triggeredAt: t) }
            return
        case .record:
            coordinator?.recorder.hotkey()
            return
        }
        if kind == .activeWindow || kind == .anyWindow { Task { await capture.prefetchShareableContent() } }
        Task { await coordinator?.perform(kind, triggeredAt: t) }
    }

    /// The menu-bar icon, unless Settings hides it; while anything records it shows regardless
    /// (taken away again when the recording ends), so a recording is never invisible.
    private func updateStatusItem() {
        let recording = coordinator?.recorder.isRecording ?? false
        if !RecordingController.menuBarIconShows(hiddenInSettings: settings.hideMenuBarIcon, recording: recording) {
            statusMenu?.remove()
            statusMenu = nil
        } else if statusMenu == nil {
            statusMenu = StatusMenu(settings: settings,
                                    perform: { [weak self] kind in Task { await self?.coordinator?.perform(kind) } },
                                    commands: .init(recognizeText: { [weak self] in Task { await self?.coordinator?.recognizeText() } },
                                                    openFile: { [weak self] in self?.openImageFile(nil) },
                                                    openFromClipboard: { [weak self] in self?.openFromClipboard(nil) },
                                                    showSettings: { [weak self] in self?.showSettings(nil) },
                                                    restorePrevious: { [weak self] in self?.coordinator?.restorePreviousCapture() },
                                                    clearHistory: { [weak self] in
                                                        self?.coordinator?.clearCaptureHistory()
                                                        Toast.show("Capture history cleared")
                                                    },
                                                    allInOne: { [weak self] in Task { await self?.coordinator?.performAllInOne() } },
                                                    newLayout: { [weak self] in self?.coordinator?.showLayout([]) },
                                                    record: { [weak self] in Task { await self?.coordinator?.recorder.recordInteractively() } },
                                                    recordFullScreen: { [weak self] in Task { await self?.coordinator?.recorder.recordScreen() } },
                                                    captureAfter: { [weak self] in Task { await self?.coordinator?.captureAfter() } },
                                                    compareLastTwo: { [weak self] in Task { await self?.coordinator?.compareLastTwo() } },
                                                    guideRows: { [weak self] in StatusMenu.guideRows(self?.coordinator) },
                                                    storeImages: { [weak self] in self?.coordinator?.showStoreImages() },
                                                    welcomeGuide: { OnboardingWindow.show(.menu) }))
            if let statusMenu { coordinator?.recorder.attach(statusMenu) }
        }
    }

    /// The first ScreenCaptureKit call in a process is slow; pay it at launch and after wake.
    private func warmUpCapture() {
        guard Permissions.screenCaptureGranted else { return }
        Task { await capture.warmUp() }
    }

    // MARK: - Menu actions (nil-targeted from MainMenu)

    @objc func openImageFile(_ sender: Any?) { coordinator?.openFile() }
    @objc func openFromClipboard(_ sender: Any?) { coordinator?.openFromClipboard() }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.show(hotkeys: hotkeys) }
}
