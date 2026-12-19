import Foundation

/// The welcome guide's steps, in order (OnboardingWindow.swift shows them).
enum OnboardingStep: Int, CaseIterable, Sendable {
    /// The app's mark comes in, with a line on what Inlay is.
    case welcome
    /// Screen Recording, which every capture needs, with its live status.
    case screenRecording
    /// Accessibility (scrolling capture scrolls by itself) and, when recordings ask for it, the microphone.
    case optionalPermissions
    /// The user's capture shortcuts and a first capture.
    case shortcuts
}

/// Where the guide is, and where Back and Continue go.
struct OnboardingFlow: Equatable {
    private(set) var step: OnboardingStep

    init(start: OnboardingStep = .welcome) {
        step = start
    }

    var canGoBack: Bool { step != OnboardingStep.allCases.first }
    var isLast: Bool { step == OnboardingStep.allCases.last }
    /// The step's place, from 0, and how many there are (the page dots).
    var index: Int { step.rawValue }
    var count: Int { OnboardingStep.allCases.count }

    /// To the next step; false, staying put, on the last.
    @discardableResult mutating func advance() -> Bool {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else { return false }
        step = next
        return true
    }

    /// To the step before; false, staying put, on the first.
    @discardableResult mutating func goBack() -> Bool {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return false }
        step = previous
        return true
    }

    /// Straight to `target` (a capture without permission opens the guide at Screen Recording).
    mutating func jump(to target: OnboardingStep) {
        step = target
    }
}

/// When the guide opens, and at which step.
enum OnboardingTrigger: Equatable {
    /// Inlay just started.
    case launch
    /// A capture or recording needs Screen Recording, which isn't allowed.
    case permissionMissing
    /// Welcome Guide… in the menu-bar menu.
    case menu
}

enum OnboardingSchedule {
    /// What happens at launch: the step the guide opens at (nil: it stays closed), and whether
    /// to record it as seen without showing it.
    struct LaunchDecision: Equatable {
        var step: OnboardingStep?
        var markCompleted = false
    }

    /// At launch:
    /// - after the guide's own Relaunch Inlay, it picks up where it was (`resume`);
    /// - on a first launch, it opens at Welcome;
    /// - someone who used Inlay before the guide existed (`usedBefore`) never gets Welcome: it's
    ///   recorded as seen, and like everyone else they see the guide only while Screen Recording is
    ///   off, at that step.
    static func atLaunch(completed: Bool, resume: OnboardingStep?, screenGranted: Bool, usedBefore: Bool) -> LaunchDecision {
        if !completed, let resume { return LaunchDecision(step: resume) }
        if !completed, !usedBefore { return LaunchDecision(step: .welcome) }
        return LaunchDecision(step: screenGranted ? nil : .screenRecording, markCompleted: !completed)
    }

    /// The step the guide opens at for `trigger` once Inlay is running.
    static func step(for trigger: OnboardingTrigger) -> OnboardingStep {
        switch trigger {
        case .launch, .menu: .welcome
        case .permissionMissing: .screenRecording
        }
    }
}

/// A permission the guide shows a live status for.
enum OnboardingPermission: String, CaseIterable, Sendable {
    case screenRecording, accessibility, microphone
}

/// How a permission stands.
enum PermissionState: Equatable, Sendable {
    /// Not allowed (or not asked yet).
    case off
    /// Allowed, and working.
    case on
    /// Allowed while Inlay was running: ScreenCaptureKit sees it only after a relaunch.
    case onAfterRelaunch

    /// Shown green.
    var isGranted: Bool { self != .off }

    /// Screen Recording: `granted` now, and whether it already was when Inlay started.
    static func screenRecording(granted: Bool, grantedAtLaunch: Bool) -> PermissionState {
        guard granted else { return .off }
        return grantedAtLaunch ? .on : .onAfterRelaunch
    }

    /// The permissions that turned green between two readings: the moments for the success mark,
    /// sound and haptic. One that was already green, or isn't in both, never counts.
    static func newlyGranted(from old: [OnboardingPermission: PermissionState],
                             to new: [OnboardingPermission: PermissionState]) -> [OnboardingPermission] {
        OnboardingPermission.allCases.filter { kind in
            guard let before = old[kind], let now = new[kind] else { return false }
            return !before.isGranted && now.isGranted
        }
    }
}

@MainActor
enum OnboardingShortcuts {
    /// The guide lists the shortcuts most worth learning first.
    static let priority: [HotkeyAction] = [.area, .allInOne, .fullscreen, .anyWindow, .activeWindow, .ocr, .scrolling, .record,
                                           .repeatArea, .delayed, .scrollingUp, .manualScrolling]

    /// The user's own shortcuts as (action, its key combination), in `priority` order, at most
    /// `limit`; actions without one are left out.
    static func rows(_ hotkeys: [HotkeyAction: Hotkey], limit: Int = 5) -> [(title: String, keys: String)] {
        let titles = Dictionary(uniqueKeysWithValues: HotkeysSettingsPane.actions)
        return priority.compactMap { action in
            hotkeys[action].map { (titles[action] ?? action.rawValue, $0.displayString) }
        }.prefix(limit).map { $0 }
    }
}
