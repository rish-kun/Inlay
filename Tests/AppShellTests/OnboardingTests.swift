import AppKit
import Testing
@testable import AppShell
@testable import SnaplineUI

@MainActor private func freshSettings() -> Settings { Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!) }

// MARK: Steps and navigation

@Test func onboardingFlowStepsForwardAndBack() {
    var f = OnboardingFlow()
    #expect(f.step == .welcome && !f.canGoBack && !f.isLast && f.index == 0 && f.count == 4)
    var moved = f.goBack()
    #expect(!moved && f.step == .welcome)
    moved = f.advance()
    #expect(moved && f.step == .screenRecording && f.canGoBack)
    moved = f.advance()
    #expect(moved && f.step == .optionalPermissions)
    moved = f.advance()
    #expect(moved && f.step == .shortcuts && f.isLast && f.index == 3)
    moved = f.advance()
    #expect(!moved && f.step == .shortcuts)
    moved = f.goBack()
    #expect(moved && f.step == .optionalPermissions)
    f.jump(to: .screenRecording)
    #expect(f.step == .screenRecording && OnboardingFlow(start: .shortcuts).isLast)
}

// MARK: When it shows

@Test func onboardingOpensAtWelcomeOnAFirstLaunchOnly() {
    // A first launch: Welcome, whatever the permission.
    #expect(OnboardingSchedule.atLaunch(completed: false, resume: nil, screenGranted: false, usedBefore: false)
            == .init(step: .welcome))
    // Seen it: only while Screen Recording is off, at that step.
    #expect(OnboardingSchedule.atLaunch(completed: true, resume: nil, screenGranted: true, usedBefore: true) == .init(step: nil))
    #expect(OnboardingSchedule.atLaunch(completed: true, resume: nil, screenGranted: false, usedBefore: true)
            == .init(step: .screenRecording))
}

@Test func onboardingResumesAfterItsRelaunch() {
    #expect(OnboardingSchedule.atLaunch(completed: false, resume: .optionalPermissions, screenGranted: true, usedBefore: true)
            == .init(step: .optionalPermissions))
    // Finished since: no resuming.
    #expect(OnboardingSchedule.atLaunch(completed: true, resume: .optionalPermissions, screenGranted: true, usedBefore: true)
            == .init(step: nil))
}

@Test func onboardingSkipsWelcomeForSomeoneWhoUsedInlayBefore() {
    // Upgraded from a version without the guide: recorded as seen, no Welcome.
    #expect(OnboardingSchedule.atLaunch(completed: false, resume: nil, screenGranted: true, usedBefore: true)
            == .init(step: nil, markCompleted: true))
    #expect(OnboardingSchedule.atLaunch(completed: false, resume: nil, screenGranted: false, usedBefore: true)
            == .init(step: .screenRecording, markCompleted: true))
}

@Test func onboardingStepForEachTrigger() {
    #expect(OnboardingSchedule.step(for: .launch) == .welcome)
    #expect(OnboardingSchedule.step(for: .menu) == .welcome)
    #expect(OnboardingSchedule.step(for: .permissionMissing) == .screenRecording)
}

// MARK: Permissions

@Test func screenRecordingAllowedWhileRunningNeedsARelaunch() {
    #expect(PermissionState.screenRecording(granted: false, grantedAtLaunch: false) == .off)
    #expect(PermissionState.screenRecording(granted: true, grantedAtLaunch: false) == .onAfterRelaunch)
    #expect(PermissionState.screenRecording(granted: true, grantedAtLaunch: true) == .on)
    #expect(PermissionState.onAfterRelaunch.isGranted && !PermissionState.off.isGranted)
}

@Test func onlyPermissionsTurningGreenCount() {
    let before: [OnboardingPermission: PermissionState] = [.screenRecording: .off, .accessibility: .on]
    #expect(PermissionState.newlyGranted(from: before, to: [.screenRecording: .onAfterRelaunch, .accessibility: .on]) == [.screenRecording])
    #expect(PermissionState.newlyGranted(from: before, to: before).isEmpty)
    // Turned off again, or a row that wasn't shown before: neither counts.
    #expect(PermissionState.newlyGranted(from: before, to: [.screenRecording: .off, .accessibility: .off]).isEmpty)
    #expect(PermissionState.newlyGranted(from: [:], to: [.microphone: .on]).isEmpty)
}

// MARK: Shortcuts

@Test @MainActor func onboardingListsTheUsersOwnShortcuts() {
    let s = freshSettings()
    let rows = OnboardingShortcuts.rows(s.hotkeys)
    #expect(rows.first?.title == "Area Capture" && rows.first?.keys == s.hotkeys[.area]?.displayString)
    #expect(rows.count <= 5 && rows.map(\.title).contains("All-in-One Capture"))
    // Changed or cleared in Settings: the guide shows what's there now.
    var hk = s.hotkeys
    hk[.area] = Hotkey(keyCode: 0x14, modifiers: NSEvent.ModifierFlags([.command, .option]).rawValue)
    hk[.allInOne] = nil
    s.hotkeys = hk
    let now = OnboardingShortcuts.rows(s.hotkeys)
    #expect(now.first?.keys == "⌥⌘3" && !now.map(\.title).contains("All-in-One Capture"))
    #expect(OnboardingShortcuts.rows([:]).isEmpty)
}

// MARK: The window (built, never put on screen)

@MainActor private final class Box { var screen = false, access = false, visible = false, taps = 0, sounds = 0, captures = 0 }

@MainActor private func controller(_ s: Settings, _ box: Box, at step: OnboardingStep = .welcome) -> OnboardingController {
    OnboardingController(settings: s, start: step,
                         probe: PermissionProbe(screenRecording: { box.screen }, accessibility: { box.access }, microphone: { .notDetermined }))
}

@Test @MainActor func onboardingWindowNavigatesAndMarksItselfSeen() {
    let s = freshSettings()
    let box = Box()
    let c = controller(s, box)
    c.onTakeCapture = { box.captures += 1 }
    #expect(c.flow.step == .welcome && c.current?.mark != nil)
    c.goForward()
    #expect(c.flow.step == .screenRecording && c.rows.keys.sorted { $0.rawValue < $1.rawValue } == [.screenRecording])
    c.goForward()
    // No microphone row unless recordings ask for the microphone.
    #expect(c.flow.step == .optionalPermissions && Set(c.rows.keys) == [.accessibility])
    c.goBack()
    s.recordAudio = .mic
    c.goForward()
    #expect(Set(c.rows.keys) == [.accessibility, .microphone])
    c.go(to: .shortcuts)
    #expect(c.flow.step == .shortcuts && c.rows.isEmpty && !c.isPolling)
    #expect(!s.onboardingCompleted)
    c.finish()
    #expect(s.onboardingCompleted && box.captures == 0)
}

@Test @MainActor func takeACaptureClosesTheGuideAndStartsAnAreaCapture() async {
    let s = freshSettings()
    let box = Box()
    let c = controller(s, box, at: .shortcuts)
    c.onTakeCapture = { box.captures += 1 }
    c.takeCapture()
    #expect(s.onboardingCompleted && box.captures == 0)   // not until the window is off the screen
    try? await Task.sleep(for: .milliseconds(400))
    #expect(box.captures == 1)
}

/// A permission turning green: the badge, the sound and the haptic once, when the window can be
/// seen; not again while it stays green.
@Test @MainActor func permissionTurningGreenCelebratesOnce() {
    let (play, perform, enabled) = (SuccessSound.play, SLHaptics.perform, SLHaptics.isEnabled)
    defer { SuccessSound.play = play; SLHaptics.perform = perform; SLHaptics.isEnabled = enabled }
    let box = Box()
    SuccessSound.play = { box.sounds += 1 }
    SLHaptics.perform = { box.taps += 1 }
    SLHaptics.isEnabled = true
    let s = freshSettings()
    let c = controller(s, box, at: .screenRecording)
    c.canCelebrate = { _ in box.visible }
    #expect(c.shown[.screenRecording] == .off && c.rows[.screenRecording]?.badge.granted == false)
    c.refreshPermissions()
    #expect(box.sounds == 0 && box.taps == 0)
    // Allowed while the window is hidden behind System Settings: it waits.
    box.screen = true
    c.refreshPermissions()
    #expect(c.shown[.screenRecording] == .off && box.sounds == 0)
    // Seen again: green now, with one sound and one tap.
    box.visible = true
    c.refreshPermissions()
    let state = PermissionState.screenRecording(granted: true, grantedAtLaunch: OnboardingWindow.screenGrantedAtLaunch)
    #expect(c.shown[.screenRecording] == state && c.rows[.screenRecording]?.badge.granted == true)
    #expect(box.sounds == 1 && box.taps == 1)
    c.refreshPermissions()
    #expect(box.sounds == 1 && box.taps == 1)
    // Haptic feedback off: the sound still plays, no tap.
    SLHaptics.isEnabled = false
    c.goForward()
    box.access = true
    c.refreshPermissions()
    #expect(c.shown[.accessibility] == .on && box.sounds == 2 && box.taps == 1)
    c.finish()
}

/// One primary button at a time: the Screen Recording step's own while that still needs doing,
/// Continue once it's done.
@Test @MainActor func screenRecordingStepHasOnePrimaryButton() {
    let atLaunch = OnboardingWindow.screenGrantedAtLaunch
    defer { OnboardingWindow.screenGrantedAtLaunch = atLaunch }
    func primaries(_ c: OnboardingController) -> [String] {
        func buttons(_ v: NSView) -> [SLButton] { (v as? SLButton).map { [$0] } ?? v.subviews.flatMap(buttons) }
        return (buttons(c.current!) + buttons(c.footer)).filter { $0.style == .primary }.map(\.title)
    }
    let box = Box()
    OnboardingWindow.screenGrantedAtLaunch = false
    let off = controller(freshSettings(), box, at: .screenRecording)
    #expect(primaries(off) == ["Open System Settings"])
    box.screen = true
    off.canCelebrate = { _ in true }
    off.refreshPermissions()
    #expect(primaries(off) == ["Relaunch Inlay"])
    OnboardingWindow.screenGrantedAtLaunch = true
    let on = controller(freshSettings(), box, at: .screenRecording)
    #expect(primaries(on) == ["Continue"])
}

// MARK: Settings

@Test @MainActor func onboardingAndHapticSettings() {
    let d = UserDefaults(suiteName: "t-\(UUID())")!
    let s = Settings(defaults: d)
    #expect(s.hapticFeedback && !s.onboardingCompleted && s.onboardingResumeStep == nil)
    s.hapticFeedback = false
    s.onboardingCompleted = true
    s.onboardingResumeStep = .optionalPermissions
    let t = Settings(defaults: d)
    #expect(!t.hapticFeedback && t.onboardingCompleted && t.onboardingResumeStep == .optionalPermissions)
    t.onboardingResumeStep = nil
    #expect(Settings(defaults: d).onboardingResumeStep == nil)
}

@Test @MainActor func generalPaneHasTheHapticToggle() {
    let s = freshSettings()
    let pane = GeneralSettingsPane(settings: s)
    #expect(pane.hapticFeedback.isOn)
    pane.hapticFeedback.performPress()
    #expect(!s.hapticFeedback)
    s.hapticFeedback = false
    #expect(!GeneralSettingsPane(settings: s).hapticFeedback.isOn)
}

@Test @MainActor func statusMenuOpensTheWelcomeGuide() {
    _ = NSApplication.shared
    let settings = freshSettings()
    var opened = 0
    let menu = StatusMenu(settings: settings, perform: { _ in },
                          commands: .init(recognizeText: {}, openFile: {}, openFromClipboard: {}, showSettings: {}, welcomeGuide: { opened += 1 }))
    defer { menu.remove() }
    menu.popover.isAppActive = { false }
    guard let button = menu.item.button, let action = button.action else { Issue.record("no status item button"); return }
    NSApp.sendAction(action, to: button.target, from: button)
    let panel = menu.popover.window?.contentView?.subviews.first as? SLMenuPanel
    guard let row = panel?.row(titled: "Welcome Guide…") else { Issue.record("no Welcome Guide… row"); return }
    panel?.activate(row: row)
    #expect(opened == 1 && !menu.popover.isShown)
}
