import AppKit
import Annotations
import Capture
import Editor
import Imaging
import InlayProtocol
import Overlay
import ScrollCapture
import SnaplineUI

// Captures and editors for the `inlay` command line (spec §8, WP2). An agent may be driving the
// CLI while the user works, so a capture that isn't interactive is invisible: no overlay, card,
// sound, toast, countdown, window or activation; the pointer and focus stay where they are; Inlay's
// own windows (cards, toasts, editors) stay on screen and are left out of the pixels instead. The
// menu-bar icon's dot shows that a command is running (and, with Settings ▸ Advanced ▸ "Notify on
// command-line captures", a toast says so). The after-capture plan never runs: `--then` asks.
// Only `--interactive` (and All-in-One, manual scrolling) put the human in the loop.

/// What to capture. Screen rects are global points, top-left of the main display, y down; with a
/// `display`, `rect` is relative to that display's top-left instead.
struct CLICaptureRequest: Sendable {
    enum Kind: String, Sendable { case area, window, fullscreen, previous, scroll, pick }
    enum WindowTarget: Equatable, Sendable {
        case id(CGWindowID)
        /// The frontmost window whose app name (or bundle id) contains `app` and whose title contains `title`
        /// (either may be nil, not both).
        case match(app: String?, title: String?)
        /// The frontmost app's frontmost window.
        case active
    }
    enum DisplayTarget: Equatable, Sendable {
        case main, mouse
        /// An index from 1 (`displays list` order) or, past the number of displays, a CGDirectDisplayID.
        case number(Int)
    }

    var kind: Kind
    var rect: CGRect? = nil
    var interactive = false
    var display: DisplayTarget? = nil
    var window: WindowTarget? = nil
    var delay: Double = 0
    /// Nil: Settings ▸ Capture.
    var cursor: Bool? = nil
    /// Keep it in capture history (when that setting is on).
    var history = true
    /// `--delay` shows the countdown only with `--show`; otherwise it waits silently.
    var showCountdown = false
    // Window captures; nil: Settings ▸ Capture.
    var shadow: Bool? = nil
    var background: WindowBackground? = nil
    var padding: Int? = nil
    // Scrolling captures.
    var direction: ScrollDirection = .down
    var manual = false
    var maxHeight: Int? = nil
    var speed: Int? = nil
    /// All-in-One's preselected mode.
    var mode: CaptureMode? = nil
}

/// A capture's pixels and where they came from.
struct CLICaptured {
    var image: CGImage
    var scale: CGFloat
    /// Its capture-history entry, if it was kept.
    var historyID: String? = nil
    var display: CGDirectDisplayID
    /// What was captured, in global points (a window's frame for window captures).
    var rect: CGRect
    /// The rect asked for reached past its display and was cut to it.
    var clipped = false
    var window: CLIWindowInfo? = nil
    /// The All-in-One mode the human ended in; `.text` means `image` is to be recognized, not kept.
    var mode: CaptureMode? = nil
}

/// Cancels whatever a command-line capture is waiting on: the overlay, a countdown, a scrolling session.
@MainActor
final class CLICancel {
    private(set) var cancelled = false
    private var action: (() -> Void)?

    /// What cancelling does from now on; runs at once if it's already cancelled.
    func onCancel(_ action: @escaping () -> Void) {
        if cancelled { action() } else { self.action = action }
    }

    func clear() { action = nil }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        let a = action
        action = nil
        a?()
    }
}

extension CaptureCoordinator {
    // MARK: - Capture

    /// Captures as `request` says. Throws `busy` during another capture, `permission_denied` without
    /// Screen Recording (no window opens: the reply's hint says what to do), `cancelled` on Esc or
    /// when the task is cancelled (`inlay cancel`, the client hanging up, the deadline). Never runs
    /// the after-capture plan; keeps the capture in history only if `request.history`.
    func cliCapture(_ request: CLICaptureRequest) async throws(CLIError) -> CLICaptured {
        guard !busy else { throw .busy() }
        guard screenCaptureGranted() else { throw .permissionDenied(.screenRecording) }
        busy = true
        defer { busy = false }
        let cancel = CLICancel()
        let result: Result<CLICaptured, CLIError> = await withTaskCancellationHandler {
            do throws(CLIError) {
                return .success(try await cliRun(request, cancel: cancel))
            } catch {
                return .failure(error)
            }
        } onCancel: {
            Task { @MainActor in cancel.cancel() }
        }
        var captured = try result.get()
        if Task.isCancelled || cancel.cancelled { throw .cancelled }
        if request.history, captured.mode != .text, settings.keepCaptureHistory, let history {
            captured.historyID = history.add(captured.image, scale: captured.scale)
        }
        if settings.notifyOnCommandLineCapture { Toast.show("Captured by command line") }
        return captured
    }

    private func cliRun(_ request: CLICaptureRequest, cancel: CLICancel) async throws(CLIError) -> CLICaptured {
        let cursor = request.cursor ?? Self.showsCursor(settings.captureCursor, kind: request.delay > 0 ? .delayed : .area)
        if request.delay > 0 {
            guard await cliWait(request.delay, visible: request.showCountdown, cancel: cancel) else { throw .cancelled }
        }
        switch request.kind {
        case .area:
            if request.interactive { return try await cliSelectArea(cursor: cursor, cancel: cancel) }
            let (rect, d, clipped) = try Self.cliRegion(request.rect, display: request.display, displays: DisplayInfo.all(),
                                                       mouse: DisplayInfo.containingMouse)
            return CLICaptured(image: try await cliShoot(rect, on: d, cursor: cursor), scale: d.scale, display: d.id, rect: rect, clipped: clipped)

        case .fullscreen:
            let d = try Self.cliDisplay(request.display ?? .mouse, displays: DisplayInfo.all(), mouse: DisplayInfo.containingMouse)
            return CLICaptured(image: try await cliShoot(d.cgBounds, on: d, cursor: cursor), scale: d.scale, display: d.id, rect: d.cgBounds)

        case .previous:
            if let last = settings.lastArea, let d = DisplayInfo.all().first(where: { $0.id == last.displayID }) {
                let rect = last.cgRect.intersection(d.cgBounds)
                guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { throw .notFound("The previous area is off its display.") }
                return CLICaptured(image: try await cliShoot(rect, on: d, cursor: cursor), scale: d.scale, display: d.id, rect: rect)
            }
            guard request.interactive else {
                throw .notFound("There's no previous area.", hint: "inlay capture area --interactive")
            }
            return try await cliSelectArea(cursor: cursor, cancel: cancel)

        case .window:
            return try await cliWindow(request, cursor: cursor, cancel: cancel)

        case .scroll:
            if !request.manual, !AccessibilityPrompt.isTrusted { throw .permissionDenied(.accessibility) }
            let region: CGRect, d: DisplayInfo
            if request.interactive {
                await releaseHUDs()
                cancel.onCancel { [overlay] in overlay.cancel() }
                let picked = await selectOnScreen(.area, false, .now, false)
                cancel.clear()
                switch picked {
                case .area(_, let display, let local, _):
                    (region, d) = (Self.globalRect(local, on: display), display)
                case .cancelled, .window: throw .cancelled
                case .failed(let e): throw Self.cliError(e)
                }
                // Let the overlay leave the screen before filming starts.
                try? await Task.sleep(for: .milliseconds(150))
            } else {
                (region, d, _) = try Self.cliRegion(request.rect, display: request.display, displays: DisplayInfo.all(),
                                                    mouse: DisplayInfo.containingMouse)
            }
            return try await cliScroll(region, on: d, mode: request.manual ? .manual : .auto(request.direction),
                                       maxHeight: request.maxHeight, speed: request.speed,
                                       visible: request.interactive || request.manual, cancel: cancel)

        case .pick:
            return try await cliPick(request, cursor: cursor, cancel: cancel)
        }
    }

    // MARK: Pieces

    /// The screen (without Inlay's own windows) in `rect`, global points on `d`.
    private func cliShoot(_ rect: CGRect, on d: DisplayInfo, cursor: Bool) async throws(CLIError) -> CGImage {
        do {
            if let fake = CLIScreenCapture.taskRegion { return fake(rect, d) }   // a test's own fake screen
            return try await CLIScreenCapture.region(rect, d, cursor, settings.hideDesktopIcons)
        } catch {
            throw Self.cliError(error)
        }
    }

    /// The human drags an area in the frozen overlay (they asked to take part: `--interactive`).
    private func cliSelectArea(cursor: Bool, cancel: CLICancel) async throws(CLIError) -> CLICaptured {
        await releaseHUDs()
        cancel.onCancel { [overlay] in overlay.cancel() }
        let picked = await selectOnScreen(.area, cursor, .now, false)
        cancel.clear()
        switch picked {
        case .area(let img, let d, let local, _):
            let rect = Self.globalRect(local, on: d)
            // The human chose it, so Capture Previous Area picks it up, as after any area capture.
            settings.lastArea = StoredArea(cgRect: rect, displayID: d.id)
            return CLICaptured(image: img, scale: d.scale, display: d.id, rect: rect)
        case .cancelled, .window: throw .cancelled
        case .failed(let e): throw Self.cliError(e)
        }
    }

    private func cliWindow(_ request: CLICaptureRequest, cursor: Bool, cancel: CLICancel) async throws(CLIError) -> CLICaptured {
        var info: CLIWindowInfo?
        if request.interactive {
            await releaseHUDs()
            cancel.onCancel { [overlay] in overlay.cancel() }
            let picked = await selectOnScreen(.window, cursor, .now, false)
            cancel.clear()
            switch picked {
            case .window(let id): info = CLIWindowList.windows(allLayers: true).first { $0.id == id }
                if info == nil { throw .notFound("That window has gone.") }
            case .area, .cancelled: throw .cancelled
            case .failed(let e): throw Self.cliError(e)
            }
        } else {
            info = try Self.cliFindWindow(request.window ?? .active, in: CLIWindowList.windows(allLayers: true),
                                          frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        }
        guard let info else { throw .notFound("No such window.", hint: "inlay windows list") }
        let shot: CapturedWindow
        do {
            shot = try await cliWindowImage(info.id, shadow: request.shadow ?? settings.windowShadow,
                                            background: request.background ?? settings.windowBackground,
                                            padding: request.padding ?? settings.windowPadding, cursor: cursor)
        } catch where error.code == .internal && info.state != .visible && info.state != .occluded {
            // ScreenCaptureKit's own words ("audio/video capture failure") don't say why.
            throw Self.cliUnusableWindow(info.state, detail: error.message)
        }
        if info.state != .visible, info.state != .occluded, CaptureService.isLikelyUnpainted(shot.image) {
            throw Self.cliUnusableWindow(info.state, detail: "macOS gave back an empty image")
        }
        let d = info.display ?? CGMainDisplayID()
        return CLICaptured(image: shot.image, scale: shot.scale, display: d, rect: info.frame, window: info)
    }

    /// A window's pixels on the given background, as `windowImage` makes them from Settings ▸ Capture,
    /// with each option given. Captured in the background, whatever covers it.
    func cliWindowImage(_ id: CGWindowID, shadow: Bool, background: WindowBackground, padding: Int,
                        cursor: Bool) async throws(CLIError) -> CapturedWindow {
        let options = WindowFraming.Options(shadow: shadow, padding: CGFloat(padding), trimmed: background == .trimShadow)
        let solid = RGBA8(hex: settings.windowSolidColor) ?? RGBA8(r: 0xE9, g: 0xE9, b: 0xEB, a: 255)
        let shot: CapturedWindow
        do {
            shot = try await CLIScreenCapture.window(id, options.framed || !options.wantsNativeShadow, cursor)
        } catch {
            throw Self.cliError(error)
        }
        if options.framed {
            let size = WindowFraming.canvasSize(window: CGSize(width: shot.image.width, height: shot.image.height), padding: options.padding,
                                                scale: shot.scale)
            let fill: WindowComposer.Fill? = switch background {
            case .solid: .solid(solid)
            case .wallpaper: await Self.desktopPicture(fitting: Int(max(size.width, size.height))).map { .image($0) } ?? .solid(solid)
            case .transparent, .trimShadow: nil
            }
            return CapturedWindow(image: WindowFraming.compose(window: shot.image, scale: shot.scale, options: options, fill: fill) ?? shot.image,
                                  scale: shot.scale)
        }
        switch background {
        case .solid:
            return CapturedWindow(image: WindowComposer.compose(window: shot.image, fill: .solid(solid)) ?? shot.image, scale: shot.scale)
        case .wallpaper:
            let wallpaper = await Self.desktopPicture(fitting: max(shot.image.width, shot.image.height))
            return CapturedWindow(image: WindowComposer.compose(window: shot.image, fill: wallpaper.map { .image($0) } ?? .solid(solid)) ?? shot.image,
                                  scale: shot.scale)
        case .transparent, .trimShadow:
            return shot
        }
    }

    /// A scrolling capture of `region`. Automatic scrolling has to move the pointer into the region
    /// (scroll events go to the window under it); Esc/Return are held only while the human is
    /// involved (manual, or the region was picked interactively).
    private func cliScroll(_ region: CGRect, on d: DisplayInfo, mode: ScrollMode, maxHeight: Int?, speed: Int?, visible: Bool,
                           cancel: CLICancel) async throws(CLIError) -> CLICaptured {
        let session = ScrollSession(region: region, display: d, mode: mode, maxHeight: maxHeight ?? settings.scrollMaxHeight,
                                    speed: speed ?? settings.scrollSpeed)
        session.showsHUD = visible
        // As area and fullscreen captures: editors, cards, pins and toasts over the region stay out.
        session.excludesOwnWindows = true
        let keys = visible ? [hotkeys?.registerTemporary(keyCode: 53) { session.cancel() },
                              hotkeys?.registerTemporary(keyCode: 36) { session.finish() }].compactMap { $0 } : []
        cancel.onCancel { session.cancel() }
        let outcome = await session.run()
        cancel.clear()
        keys.forEach { hotkeys?.unregisterTemporary($0) }
        switch outcome {
        case .image(let img, let scale): return CLICaptured(image: img, scale: scale, display: d.id, rect: region)
        case .cancelled: throw .cancelled
        case .failed(let message): throw .internal(message)
        }
    }

    /// All-in-One: the human picks the mode and the area or window in the overlay.
    private func cliPick(_ request: CLICaptureRequest, cursor: Bool, cancel: CLICancel) async throws(CLIError) -> CLICaptured {
        await releaseHUDs()
        cancel.onCancel { [overlay] in overlay.cancel() }
        let run = await overlay.runAllInOne(mode: request.mode ?? settings.allInOneMode, previous: previousArea(), showsCursor: cursor,
                                            triggeredAt: .now, presentsBeneath: false)
        cancel.clear()
        defer { overlay.hidePanels() }
        let seconds = Double(run.timer.rawValue)
        switch run.result {
        case .cancelled:
            throw .cancelled
        case .failed(let e):
            throw Self.cliError(e)
        case .window(let id):
            if seconds > 0, !(await cliWait(seconds, visible: true, cancel: cancel)) { throw .cancelled }
            let info = CLIWindowList.windows(allLayers: true).first { $0.id == id }
            let shot = try await cliWindowImage(id, shadow: settings.windowShadow, background: settings.windowBackground,
                                                padding: settings.windowPadding, cursor: cursor)
            return CLICaptured(image: shot.image, scale: shot.scale, display: info?.display ?? CGMainDisplayID(),
                               rect: info?.frame ?? .zero, window: info, mode: .window)
        case .area(let frozen, let d, let local, _):
            let region = Self.globalRect(local, on: d)
            if seconds > 0, !(await cliWait(seconds, visible: true, on: d, cancel: cancel)) { throw .cancelled }
            switch run.mode {
            case .scrolling:
                try? await Task.sleep(for: .milliseconds(150))
                var shot = try await cliScroll(region, on: d, mode: AccessibilityPrompt.isTrusted ? .auto(.down) : .manual,
                                               maxHeight: request.maxHeight, speed: request.speed, visible: true, cancel: cancel)
                shot.mode = .scrolling
                return shot
            case .fullscreen:
                let img = seconds > 0 ? try await cliShoot(d.cgBounds, on: d, cursor: cursor) : frozen
                return CLICaptured(image: img, scale: d.scale, display: d.id, rect: d.cgBounds, mode: .fullscreen)
            case .area, .window, .text, .record:
                // The timer captures the screen as it is when the count runs out, not the frozen one.
                // (Record, picked by the human here, is taken as an area: `capture pick` returns an image.)
                let img = seconds > 0 ? try await cliShoot(region, on: d, cursor: run.mode == .text ? false : cursor) : frozen
                if run.mode != .text { settings.lastArea = StoredArea(cgRect: region, displayID: d.id) }
                return CLICaptured(image: img, scale: d.scale, display: d.id, rect: region, mode: run.mode == .text ? .text : .area)
            }
        }
    }

    /// Waits `seconds`, showing the self-timer's countdown only if `visible` (the human is taking part).
    /// False when cancelled: Esc (visible only), `inlay cancel`, the client hanging up.
    private func cliWait(_ seconds: Double, visible: Bool, on display: DisplayInfo? = nil, cancel: CLICancel) async -> Bool {
        // The table caps --delay at 60 s; clamped again here so no value can overflow a conversion.
        let seconds = Self.cliClampedSeconds(seconds)
        guard visible else {
            let end = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
            while ContinuousClock.now < end {
                if cancel.cancelled || Task.isCancelled { return false }
                try? await Task.sleep(for: min(.milliseconds(100), end - ContinuousClock.now))
            }
            return !(cancel.cancelled || Task.isCancelled)
        }
        // CountdownHUD.run can't be cancelled from outside; this is the same HUD, cancellable.
        var remaining = Int(seconds.rounded(.up))
        let hud = CountdownView(total: remaining)
        let panel = CountdownHUD.makePanel(hud)
        let screen = display.flatMap { d in NSScreen.screens.first { $0.frame == d.appKitFrame } }
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let f = screen?.frame ?? .zero
        panel.setFrameOrigin(NSPoint(x: (f.midX - panel.frame.width / 2).rounded(), y: (f.midY - panel.frame.height / 2).rounded()))
        let esc = hotkeys?.registerTemporary(keyCode: 53) { cancel.cancel() }
        defer { if let esc { hotkeys?.unregisterTemporary(esc) } }
        let tick = NSSound(named: "Tink")?.copy() as? NSSound
        tick?.volume = 0.18
        let motion = !SLCaptureSurface.reduceMotion
        hud.start(motion: motion)
        panel.orderFrontRegardless()
        counting: while remaining > 0 {
            hud.show(remaining, motion: motion)
            tick?.stop()
            tick?.play()
            for _ in 0..<10 {
                if cancel.cancelled || Task.isCancelled { break counting }
                try? await Task.sleep(for: .milliseconds(100))
            }
            remaining -= 1
        }
        guard remaining == 0, !cancel.cancelled, !Task.isCancelled else {
            hud.disappear(motion: motion) { panel.orderOut(nil) }
            return false
        }
        panel.orderOut(nil)
        // Let the window server remove the HUD before the screen is captured.
        try? await Task.sleep(for: .milliseconds(80))
        return true
    }

    // MARK: - After a capture

    /// `--then`: the after-capture actions asked for (copy, save, pin, card; `edit` is the caller's
    /// `show`). Quiet: no toasts. Returns what each did: `saved` is the file saved, if any.
    func cliRunThen(_ actions: [String], image: CGImage, scale: CGFloat, historyID: String?) async -> (copied: Bool?, saved: URL?) {
        var copied: Bool?, saved: URL?
        let png = SharedPNG(image)
        // Each action is a side effect: none starts once the command is cancelled.
        if actions.contains("copy"), !Task.isCancelled { copied = await Output.copy(png, pasteboard: pasteboard) }
        if actions.contains("save"), !Task.isCancelled {
            saved = await Output.save(image, scale: scale, config: outputConfig, png: png, pasteboard: pasteboard, notify: { _ in })
        }
        if actions.contains("pin"), !Task.isCancelled { pin(image, scale: scale) }
        if actions.contains("card"), !Task.isCancelled {
            ThumbnailPanel.show(image: image, scale: scale, hide: settings.thumbnailHide, autoClose: settings.thumbnailAutoClose,
                                stacks: true, fileName: { [weak self] in self?.fileName() ?? "Inlay" },
                                actions: cardActions(image, scale: scale, historyID: historyID, png: png,
                                                     used: actions.contains("copy") || actions.contains("save")))
        }
        return (copied, saved)
    }

    // MARK: - Editors and history, for documents

    /// An editor for `image`, as `openEditor` makes it (the same actions; closing it keeps it in
    /// capture history under `historyID`), on screen only if `present`. Hidden editors are never
    /// ordered in, so nothing is activated or animated.
    @discardableResult
    func cliOpenEditor(image: CGImage, scale: CGFloat, historyID: String?,
                       restoring: (EditorDocument.Snapshot, [UUID: CGImage])? = nil, present: Bool) -> EditorWindowController {
        guard !present else { return openEditor(image, scale: scale, historyID: historyID, restoring: restoring) }
        let shown = presentEditor
        presentEditor = { _, _, _ in }
        defer { presentEditor = shown }
        return openEditor(image, scale: scale, historyID: historyID, restoring: restoring)
    }

    /// Every open editor (the human's and the CLI's) with the history entry it shows.
    var cliOpenEditors: [(editor: EditorWindowController, historyID: String?)] { openEditors }

    /// The kept capture `ref` names: an entry id, `latest` or `latest~N`. `not_found` when history is
    /// off, or there's no such entry, or it can't be read.
    func cliLoadHistory(_ ref: String) async throws(CLIError) -> CaptureHistory.Entry {
        guard settings.keepCaptureHistory, let history else {
            throw .notFound("Capture history is off.", hint: "inlay settings set keep-capture-history true")
        }
        let id = try Self.cliResolveHistory(ref, ids: await CLIHistoryStore.ids(history))
        // `load` reads the first readable entry older than the id given; just past `id` that's `id` itself.
        let entry: CaptureHistory.Entry? = await withCheckedContinuation { done in
            history.load(.neighbour(of: id + "~", older: true)) { done.resume(returning: $0) }
        }
        guard let entry, entry.id == id else { throw .notFound("Capture \(id) can't be read.", hint: "inlay history list") }
        return entry
    }

    // MARK: - Pure helpers (unit-tested)

    /// `latest`, `latest~N` or an id, against ids newest first.
    nonisolated static func cliResolveHistory(_ ref: String, ids: [String]) throws(CLIError) -> String {
        if ref == "latest" || ref.hasPrefix("latest~") {
            let n = ref == "latest" ? 0 : Int(ref.dropFirst("latest~".count)) ?? -1
            guard n >= 0 else { throw .usage("\(ref) isn't latest or latest~N.") }
            guard n < ids.count else {
                throw .notFound(ids.isEmpty ? "There are no kept captures." : "There are only \(ids.count) kept captures.",
                                hint: "inlay history list")
            }
            return ids[n]
        }
        guard ids.contains(ref) else { throw .notFound("No kept capture \(ref).", hint: "inlay history list") }
        return ref
    }

    /// A wait in seconds made safe to convert: NaN and negatives are 0, anything past an hour is an hour.
    nonisolated static func cliClampedSeconds(_ seconds: Double) -> Double {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return min(seconds, 3600)
    }

    /// The display a target names. Numbers up to the display count are indexes from 1; larger ones are display ids.
    static func cliDisplay(_ target: CLICaptureRequest.DisplayTarget, displays: [DisplayInfo],
                           mouse: () -> DisplayInfo) throws(CLIError) -> DisplayInfo {
        switch target {
        case .main:
            guard let d = displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first else { throw .notFound("No display.") }
            return d
        case .mouse:
            return mouse()
        case .number(let n):
            if n >= 1, n <= displays.count { return displays[n - 1] }
            if let d = displays.first(where: { $0.id == CGDirectDisplayID(clamping: n) }) { return d }
            throw .notFound("No display \(n).", hint: "inlay displays list")
        }
    }

    /// The region of an area or scrolling capture: `rect` in global points (or relative to
    /// `display` when one is given), cut to the display that holds its centre. Returns the global
    /// rect, the display and whether it was cut.
    static func cliRegion(_ rect: CGRect?, display: CLICaptureRequest.DisplayTarget?, displays: [DisplayInfo],
                          mouse: () -> DisplayInfo) throws(CLIError) -> (CGRect, DisplayInfo, Bool) {
        guard let rect, rect.width > 0, rect.height > 0 else { throw .usage("Give --rect x,y,w,h with a positive width and height.") }
        let d: DisplayInfo, global: CGRect
        if let display {
            d = try cliDisplay(display, displays: displays, mouse: mouse)
            global = rect.offsetBy(dx: d.cgBounds.minX, dy: d.cgBounds.minY)
        } else {
            guard let found = CLIWindowList.display(containing: rect, in: displays) else {
                // Formatted, never converted to Int: any finite number (however large) prints.
                let text = [rect.minX, rect.minY, rect.width, rect.height].map { JSON.text(Double($0)) }.joined(separator: ",")
                throw .notFound("The rect \(text) isn't on any display.", hint: "inlay displays list")
            }
            (d, global) = (found, rect)
        }
        let cut = global.intersection(d.cgBounds)
        guard !cut.isNull, cut.width >= 1, cut.height >= 1 else {
            throw .usage("The rect lies outside its display.", hint: "inlay displays list")
        }
        return (cut, d, cut != global)
    }

    /// The window a target names: the frontmost match.
    static func cliFindWindow(_ target: CLICaptureRequest.WindowTarget, in windows: [CLIWindowInfo],
                              frontmostPID: pid_t?) throws(CLIError) -> CLIWindowInfo {
        switch target {
        case .id(let id):
            guard let w = windows.first(where: { $0.id == id }) else { throw .notFound("No window \(id).", hint: "inlay windows list") }
            return w
        case .match(let app, let title):
            let normal = windows.filter { $0.layer == 0 }
            let matches = CLIWindowList.filter(normal, app: app, title: title)
            // On-screen windows first, then the rest, each front to back.
            guard let w = matches.first(where: \.onScreen) ?? matches.first else {
                let titled = title.map { "titled “\($0)”" }
                let of = app.map { "of an app matching “\($0)”" }
                throw .notFound("No window \([titled, of].compactMap { $0 }.joined(separator: " ")).",
                                hint: app.map { "inlay windows list --app \"\($0)\"" } ?? "inlay windows list")
            }
            return w
        case .active:
            guard let pid = frontmostPID,
                  let w = windows.first(where: { $0.pid == pid && $0.layer == 0 && $0.onScreen }) else {
                throw .notFound("The frontmost app has no window to capture.", hint: "inlay windows list")
            }
            return w
        }
    }

    /// A window macOS couldn't draw for us, by its `windows list` state.
    nonisolated static func cliUnusableWindow(_ state: CLIWindowInfo.State, detail: String) -> CLIError {
        let why = switch state {
        case .minimized: "is minimized"
        case .hidden: "belongs to a hidden app"
        default: "is off every display or on another Space"
        }
        return CLIError(.invalidState, "macOS can't capture this window: it \(why) (\(detail)).",
                        hint: "Ask the user to bring it on screen; Inlay never unhides, raises or activates apps")
    }

    /// A rect in a display's local AppKit points as global CG points.
    static func globalRect(_ local: CGRect, on d: DisplayInfo) -> CGRect {
        ScreenGeometry.appKitToCG(local.offsetBy(dx: d.appKitFrame.minX, dy: d.appKitFrame.minY), primaryHeight: DisplayInfo.primaryHeight)
    }

    nonisolated static func cliError(_ e: CaptureError) -> CLIError {
        switch e {
        case .permissionDenied: .permissionDenied(.screenRecording)
        case .windowNotFound: .notFound("The window has gone.", hint: "inlay windows list")
        case .failed(let m): .internal("The capture failed: \(m)")
        }
    }
}
