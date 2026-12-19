import AppKit
import AVFoundation
import Capture
import SnaplineUI

/// The welcome guide: one window of four short steps with Back and Continue (Onboarding.swift has
/// the steps and when it opens). Kit-built. It opens by itself on a first launch, at Screen Recording
/// whenever a capture needs that permission, and from Welcome Guide… in the menu-bar menu.
///
/// While it's open it checks the permissions it shows when Inlay becomes active and, while one of
/// them on the current step is still off, every couple of seconds; the timer stops when they're all
/// on, on the other steps, and when the window closes. Once a step has come in, nothing runs.
@MainActor
enum OnboardingWindow {
    /// Where the guide keeps its state, and what it reads the shortcuts from.
    static var settings = Settings.shared
    /// Starts an area capture (Take a Capture, on the last step).
    static var onTakeCapture: @MainActor () -> Void = {}
    /// Screen Recording was allowed when Inlay started: allowed later, it needs a relaunch.
    static var screenGrantedAtLaunch = false
    /// Set by every Inlay that asked for Screen Recording through the system's prompt, the guide
    /// included (it does on the first Open System Settings); its presence also marks someone who
    /// used Inlay before the guide existed.
    static let didRequestScreenCaptureKey = "didRequestScreenCaptureAccess"

    private(set) static var controller: OnboardingController?

    /// Opens the guide for `trigger`, or brings it forward. Already open, a capture without
    /// permission takes it to the Screen Recording step; the menu leaves it where it is.
    static func show(_ trigger: OnboardingTrigger = .permissionMissing) {
        if let controller {
            if trigger == .permissionMissing { controller.go(to: .screenRecording) }
            controller.present()
            return
        }
        show(at: OnboardingSchedule.step(for: trigger))
    }

    /// Opens the guide at `step` (or brings it forward there).
    static func show(at step: OnboardingStep) {
        if let controller { controller.go(to: step); controller.present(); return }
        let c = OnboardingController(settings: settings, start: step)
        c.onTakeCapture = { onTakeCapture() }
        c.onClose = { controller = nil }
        controller = c
        c.present()
    }

    /// At launch: opens the guide if it should (OnboardingSchedule.atLaunch).
    static func showAtLaunchIfNeeded() {
        let defaults = UserDefaults.standard
        let resume = settings.onboardingResumeStep
        settings.onboardingResumeStep = nil
        let decision = OnboardingSchedule.atLaunch(completed: settings.onboardingCompleted, resume: resume,
                                                   screenGranted: screenGrantedAtLaunch,
                                                   usedBefore: defaults.bool(forKey: didRequestScreenCaptureKey) || screenGrantedAtLaunch)
        if decision.markCompleted { settings.onboardingCompleted = true }
        if let step = decision.step { show(at: step) }
    }

    static func relaunchApp() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// Reads the permissions the guide shows (tests answer for the system).
struct PermissionProbe {
    var screenRecording: @MainActor () -> Bool = { Permissions.screenCaptureGranted }
    var accessibility: @MainActor () -> Bool = { AccessibilityPrompt.isTrusted }
    var microphone: @MainActor () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
}

/// The guide's window and its steps.
@MainActor
final class OnboardingController {
    static let size = NSSize(width: 480, height: 348)
    static let inset: CGFloat = 40
    /// How often a permission that's still off is read again, while its step shows.
    static let pollInterval: TimeInterval = 2

    let window: NSWindow
    private let settings: Settings
    let probe: PermissionProbe
    /// Whether a green permission can be shown turning green now; otherwise that waits until it can
    /// (the window hidden behind System Settings, say). Tests say yes.
    var canCelebrate: @MainActor (NSWindow) -> Bool = { w in NSApp.isActive || w.occlusionState.contains(.visible) }
    var onTakeCapture: () -> Void = {}
    var onClose: () -> Void = {}

    private(set) var flow: OnboardingFlow
    private let content = ContentView()
    private let stage = NSView()
    private(set) var current: StepView?
    /// The step on its way out, until its fade ends.
    private var leaving: StepView?
    private let dots = PageDots()
    /// Back, then Continue (or Done and Take a Capture).
    let footer = NSStackView()
    /// The permission rows on the current step, and how each stands as shown.
    private(set) var rows: [OnboardingPermission: PermissionRow] = [:]
    private(set) var shown: [OnboardingPermission: PermissionState] = [:]
    private var screenButtons: NSStackView?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// Relaunch Inlay closes the window by quitting: it isn't the guide being finished.
    private var relaunching = false
    private var entranceDone = false

    init(settings: Settings, start: OnboardingStep, probe: PermissionProbe = PermissionProbe()) {
        self.settings = settings
        self.probe = probe
        flow = OnboardingFlow(start: start)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Welcome to Inlay"
        window.isReleasedWhenClosed = false
        window.contentView = content
        content.wantsLayer = true
        content.onKey = { [weak self] key in self?.key(key) ?? false }
        build()
        show(flow.step, direction: 0, animated: false)
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closed() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        })
    }

    /// Puts the window in front, with the keyboard. The first time, the step comes in (the mark on Welcome).
    func present() {
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(content)
        NSApp.activate()
        if !entranceDone {
            entranceDone = true
            current?.mark?.playEntrance(motion: !SLFloatingSurface.reduceMotion())
        }
        refreshPermissions()
    }

    private func build() {
        stage.wantsLayer = true
        dots.count = flow.count
        footer.spacing = 10
        for v in [stage, dots, footer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            stage.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stage.topAnchor.constraint(equalTo: content.topAnchor),
            stage.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -16),
            dots.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.inset),
            dots.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.inset),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            footer.heightAnchor.constraint(equalToConstant: SLTheme.controlHeight),
        ])
    }

    // MARK: Navigation

    func goForward() {
        if flow.isLast { finish(); return }
        var next = flow
        next.advance()
        move(to: next, direction: 1)
    }

    func goBack() {
        var previous = flow
        guard previous.goBack() else { return }
        move(to: previous, direction: -1)
    }

    /// Straight to `step`, sliding the way it lies.
    func go(to step: OnboardingStep) {
        guard step != flow.step else { return }
        var next = flow
        next.jump(to: step)
        move(to: next, direction: step.rawValue > flow.step.rawValue ? 1 : -1)
    }

    private func move(to next: OnboardingFlow, direction: Int) {
        flow = next
        show(flow.step, direction: direction, animated: window.isVisible)
        refreshPermissions()
    }

    /// Done: closes the guide.
    func finish() {
        window.close()
    }

    /// Take a Capture: the guide closes, and once it's off the screen an area capture starts.
    func takeCapture() {
        let capture = onTakeCapture
        window.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { capture() }
    }

    /// Return presses the one primary button showing (Continue, Take a Capture, or the Screen
    /// Recording step's own action while it leads); Esc closes.
    private func key(_ code: UInt16) -> Bool {
        switch code {
        case 36, 76:
            if let primary = screenButtons?.arrangedSubviews.compactMap({ $0 as? SLButton }).first(where: { $0.style == .primary }) {
                primary.performPress()
            } else {
                flow.isLast ? takeCapture() : goForward()
            }
            return true
        case 53: window.close(); return true
        default: return false
        }
    }

    private func closed() {
        timer?.invalidate()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if !relaunching { settings.onboardingCompleted = true }
        onClose()
    }

    // MARK: Steps

    /// The step's view in place of the one showing. Forward, the old one slides a little left as it
    /// fades and the new one comes in from the right (back, the other way); under Reduce Motion they
    /// only cross-fade. The old one leaves faster than the new one arrives. A change mid-transition
    /// starts from what's on screen: the step still leaving goes at once.
    private func show(_ step: OnboardingStep, direction: Int, animated: Bool) {
        rows = [:]
        shown = [:]
        screenButtons = nil
        let view = makeStep(step)
        view.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: Self.inset),
            view.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -Self.inset),
            view.topAnchor.constraint(equalTo: stage.topAnchor, constant: 48),
        ])
        stage.layoutSubtreeIfNeeded()
        leaving?.removeFromSuperview()
        leaving = nil
        let old = current
        current = view
        updateFooter()
        guard let old else { return }
        guard animated else { old.removeFromSuperview(); return }
        let motion = !SLFloatingSurface.reduceMotion()
        let travel: CGFloat = 20 * CGFloat(direction)
        // Out: from wherever it is now.
        old.isLeaving = true
        leaving = old
        if let layer = old.layer {
            let opacity = layer.presentation()?.opacity ?? layer.opacity
            let x = (layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
            layer.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self, weak old] in
                MainActor.assumeIsolated {
                    old?.removeFromSuperview()
                    if self?.leaving === old { self?.leaving = nil }
                }
            }
            layer.opacity = 0
            SLFloatingSurface.animate(layer, "opacity", from: opacity, SLFloatingSurface.disappearDuration, SLFloatingSurface.easeIn)
            if motion {
                let slide = CABasicAnimation(keyPath: "transform.translation.x")
                slide.fromValue = x
                slide.toValue = -travel
                slide.duration = SLFloatingSurface.disappearDuration
                slide.timingFunction = SLFloatingSurface.easeIn
                slide.fillMode = .forwards
                slide.isRemovedOnCompletion = false
                layer.add(slide, forKey: "slide")
            }
            CATransaction.commit()
        } else {
            old.removeFromSuperview()
        }
        // In: a beat after the old one starts to go, so the two never smear together.
        if let layer = view.layer {
            SLFloatingSurface.animate(layer, "opacity", from: 0, SLFloatingSurface.appearDuration, after: 0.06)
            if motion { SLFloatingSurface.animate(layer, "transform.translation.x", from: travel, SLFloatingSurface.appearDuration, after: 0.06) }
        }
        NSAccessibility.post(element: window, notification: .layoutChanged)
    }

    /// While Screen Recording still needs doing (off, or allowed but waiting for a relaunch), the
    /// step's own button is the one primary button and Continue steps back to secondary.
    private var stepActionLeads: Bool {
        flow.step == .screenRecording && shown[.screenRecording].map { $0 != .on } ?? false
    }

    private func updateFooter() {
        dots.current = flow.index
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if flow.canGoBack {
            let back = SLButton(title: "Back")
            back.onPress = { [weak self] in self?.goBack() }
            footer.addArrangedSubview(back)
        }
        if flow.isLast {
            let done = SLButton(title: "Done")
            done.onPress = { [weak self] in self?.finish() }
            let take = SLButton(title: "Take a Capture", style: .primary)
            take.onPress = { [weak self] in self?.takeCapture() }
            footer.addArrangedSubview(done)
            footer.addArrangedSubview(take)
        } else {
            let next = SLButton(title: "Continue", style: stepActionLeads ? .secondary : .primary)
            next.onPress = { [weak self] in self?.goForward() }
            footer.addArrangedSubview(next)
        }
    }

    private func makeStep(_ step: OnboardingStep) -> StepView {
        let width = Self.size.width - Self.inset * 2
        func body(_ text: String) -> SLLabel {
            let l = SLLabel(text)
            l.maxWidth = width
            return l
        }
        let v = StepView()
        switch step {
        case .welcome:
            let mark = OnboardingMark()
            mark.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([mark.widthAnchor.constraint(equalToConstant: 48), mark.heightAnchor.constraint(equalToConstant: 48)])
            v.mark = mark
            v.arrange([mark, SLLabel("Welcome to Inlay", style: .title),
                       body("Inlay takes screenshots, lets you mark them up, and copies or saves the result. It lives in the menu bar and stays out of your way. Nothing leaves your Mac.")],
                      after: [0: 18])
        case .screenRecording:
            let row = PermissionRow(name: "Screen Recording")
            rows[.screenRecording] = row
            let buttons = NSStackView()
            buttons.spacing = 10
            screenButtons = buttons
            v.arrange([SLLabel("Inlay needs Screen Recording access", style: .title),
                       body("Turn on Inlay in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch. macOS may ask again about once a month — that's normal for screenshot apps."),
                       row, buttons],
                      after: [1: 20, 2: 20])
            row.widthAnchor.constraint(equalToConstant: width).isActive = true
        case .optionalPermissions:
            let access = PermissionRow(name: "Accessibility")
            rows[.accessibility] = access
            var views: [NSView] = [SLLabel("Optional permissions", style: .title),
                                   body("Inlay works without these. Allow them when you want what they add."), access]
            if settings.recordAudio.microphone {
                let mic = PermissionRow(name: "Microphone")
                rows[.microphone] = mic
                views.append(mic)
            }
            v.arrange(views, after: [1: 20], spacing: 16)
            for row in rows.values { row.widthAnchor.constraint(equalToConstant: width).isActive = true }
        case .shortcuts:
            let list = OnboardingShortcuts.rows(settings.hotkeys)
            var views: [NSView] = [SLLabel("Your shortcuts", style: .title),
                                   body("Press one from any app. You can change them in Settings\u{00A0}▸\u{00A0}Hotkeys, and everything is in the menu-bar menu too.")]
            if list.isEmpty {
                let none = SLLabel("No shortcuts are set yet.")
                none.color = SLTheme.info
                views.append(none)
            } else {
                views.append(ShortcutList(rows: list, width: width))
            }
            v.arrange(views, after: [1: 18])
        }
        for (kind, row) in rows { apply(state(of: kind), to: kind, row: row, animated: false) }
        return v
    }

    // MARK: Permissions

    /// How `kind` stands right now.
    func state(of kind: OnboardingPermission) -> PermissionState {
        switch kind {
        case .screenRecording:
            PermissionState.screenRecording(granted: probe.screenRecording(), grantedAtLaunch: OnboardingWindow.screenGrantedAtLaunch)
        case .accessibility: probe.accessibility() ? .on : .off
        case .microphone: probe.microphone() == .authorized ? .on : .off
        }
    }

    /// Reads the permissions on the current step again. One that turned green shows it with a soft
    /// mark, the success sound and a haptic tap, once, when the window can be seen; until then it
    /// waits (and the timer keeps reading). Polls only while one of them is still off.
    func refreshPermissions() {
        guard !rows.isEmpty else { updatePolling(); return }
        let now = Dictionary(uniqueKeysWithValues: rows.keys.map { ($0, state(of: $0)) })
        let newlyGranted = PermissionState.newlyGranted(from: shown, to: now)
        if !newlyGranted.isEmpty, !canCelebrate(window) { updatePolling(); return }
        var changed = false
        for (kind, row) in rows where now[kind] != shown[kind] {
            apply(now[kind]!, to: kind, row: row, animated: newlyGranted.contains(kind))
            changed = true
        }
        if changed { updateFooter() }
        if !newlyGranted.isEmpty {
            SuccessSound.play()
            SLHaptics.snap()
            let names = newlyGranted.compactMap { rows[$0]?.name.text }.joined(separator: " and ")
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(names) allowed", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        updatePolling()
    }

    private func apply(_ state: PermissionState, to kind: OnboardingPermission, row: PermissionRow, animated: Bool) {
        shown[kind] = state
        row.badge.set(granted: state.isGranted, animated: animated, motion: !SLFloatingSurface.reduceMotion())
        switch kind {
        case .screenRecording:
            row.detail.text = switch state {
            case .off: "Not allowed yet. Every capture needs it."
            case .onAfterRelaunch: "Allowed. Relaunch Inlay to start capturing."
            case .on: "Allowed."
            }
            updateScreenButtons(state)
        case .accessibility:
            row.detail.text = state.isGranted ? "Allowed. Scrolling capture scrolls by itself." : "Lets scrolling capture scroll by itself."
            row.setButton(state.isGranted ? nil : "Open Settings") { AccessibilityPrompt.openSettings() }
        case .microphone:
            row.detail.text = state.isGranted ? "Allowed. Recordings can include your voice." : "Adds your voice to screen recordings."
            // Not asked yet: the system's prompt. Asked and refused: the Settings pane.
            let undecided = probe.microphone() == .notDetermined
            row.setButton(state.isGranted ? nil : undecided ? "Allow…" : "Open Settings") { [weak self] in
                guard let self else { return }
                guard probe.microphone() == .notDetermined else { RecordingController.openMicrophoneSettings(); return }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, let row = self.rows[.microphone] else { return }
                            // Refused: the button now opens Settings. Allowed: it turns green as usual.
                            if self.state(of: .microphone) == .off { self.apply(.off, to: .microphone, row: row, animated: false) }
                            self.refreshPermissions()
                        }
                    }
                }
            }
        }
    }

    /// Off: Open System Settings leads. Allowed while running: Relaunch leads. They keep their
    /// places either way, so nothing moves under the pointer. Allowed from the start: nothing to
    /// do, so no buttons.
    private func updateScreenButtons(_ state: PermissionState) {
        guard let buttons = screenButtons else { return }
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let open = SLButton(title: "Open System Settings", style: state == .off ? .primary : .secondary)
        open.onPress = { Self.openScreenRecordingSettings() }
        let relaunch = SLButton(title: "Relaunch Inlay", style: state == .onAfterRelaunch ? .primary : .secondary)
        relaunch.onPress = { [weak self] in self?.relaunch() }
        if state != .on { [relaunch, open].forEach(buttons.addArrangedSubview) }
    }

    /// The first time, the system's own prompt (which also puts Inlay in the list and offers to
    /// open the pane); after that, straight to the pane.
    static func openScreenRecordingSettings() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: OnboardingWindow.didRequestScreenCaptureKey), !Permissions.screenCaptureGranted {
            defaults.set(true, forKey: OnboardingWindow.didRequestScreenCaptureKey)
            Permissions.requestScreenCapture()
            return
        }
        Permissions.openScreenCaptureSettings()
    }

    /// Relaunch Inlay: the guide comes back after it at the step after this one.
    private func relaunch() {
        relaunching = true
        var next = flow
        next.advance()
        settings.onboardingResumeStep = next.step
        OnboardingWindow.relaunchApp()
    }

    /// The timer runs only while a permission on this step is still off (or waiting to be shown on).
    private func updatePolling() {
        let waiting = rows.keys.contains { shown[$0]?.isGranted != true }
        if waiting, window.isVisible {
            guard timer == nil else { return }
            let t = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPermissions() }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    var isPolling: Bool { timer != nil }

    // MARK: Views

    /// One step's content, top-aligned. While it leaves, it takes no clicks.
    final class StepView: NSView {
        var isLeaving = false
        var mark: OnboardingMark?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { isLeaving ? nil : super.hitTest(point) }

        func arrange(_ views: [NSView], after extra: [Int: CGFloat] = [:], spacing: CGFloat = 10) {
            let stack = NSStackView(views: views)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = spacing
            for (i, gap) in extra where i < views.count { stack.setCustomSpacing(gap, after: views[i]) }
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    /// The window's background, and the keys it takes.
    final class ContentView: NSView {
        var onKey: ((UInt16) -> Bool)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if onKey?(event.keyCode) != true { super.keyDown(with: event) }
        }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) { SLTheme.barBackground.setFill(); bounds.fill() }
    }
}
