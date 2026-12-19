#if SNAPLINE_SELFTEST
import AppKit

/// `make uxshots ONLY=onboarding`: the welcome guide's four steps, light and dark, with the
/// permissions off; then Screen Recording allowed while running (Relaunch leads) and every
/// permission on (with the Microphone row, as when recordings ask for it). The guide runs on a
/// throwaway settings store, so the user's own "seen it" stays as it was.
extension AppDelegate {
    func snapOnboarding(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let suite = "ux-onboarding-\(UUID())"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: store)
        // Silent, and as if Screen Recording was off at launch (so allowing it asks for a relaunch).
        let (play, atLaunch) = (SuccessSound.play, OnboardingWindow.screenGrantedAtLaunch)
        SuccessSound.play = {}
        OnboardingWindow.screenGrantedAtLaunch = false
        defer { SuccessSound.play = play; OnboardingWindow.screenGrantedAtLaunch = atLaunch }
        func shot(_ c: OnboardingController, _ name: String) async {
            try? await Task.sleep(for: .milliseconds(700))   // past every step's and the mark's motion
            if let img = try? await capture.captureWindow(id: CGWindowID(c.window.windowNumber), ignoreShadow: false, showsCursor: false) {
                write(img, name)
                note("\(name) frame=\(c.window.frame) step=\(c.flow.step) polling=\(c.isPolling)")
            }
        }
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            for step in OnboardingStep.allCases {
                let c = OnboardingController(settings: settings, start: step,
                                             probe: PermissionProbe(screenRecording: { false }, accessibility: { false }, microphone: { .notDetermined }))
                c.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                c.present()
                await shot(c, "onboarding-\(step.rawValue + 1)-\(step)-\(look).png")
                c.window.close()
            }
            // Allowed while Inlay runs: the badge turns green, Relaunch Inlay leads.
            @MainActor final class Flag { var on = false }
            let granted = Flag()
            let c = OnboardingController(settings: settings, start: .screenRecording,
                                         probe: PermissionProbe(screenRecording: { granted.on }, accessibility: { true }, microphone: { .authorized }))
            c.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            c.present()
            granted.on = true
            c.refreshPermissions()
            await shot(c, "onboarding-2-granted-\(look).png")
            settings.recordAudio = .both
            c.goForward()
            await shot(c, "onboarding-3-granted-\(look).png")
            settings.recordAudio = .none
            c.window.close()
        }
    }
}
#endif
