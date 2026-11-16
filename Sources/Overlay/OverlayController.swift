import AppKit
import Capture
import Imaging
import os
import SnaplineUI

public enum OverlayMode: Sendable { case area, window }

public enum OverlayResult: Sendable {
    /// The selected region, copied out of the frozen capture (no second capture), and where
    /// the pointer was when it was committed (display-local points).
    case area(CGImage, DisplayInfo, localRect: CGRect, end: CGPoint)
    case window(CGWindowID)
    case cancelled
    case failed(CaptureError)
}

/// Runs the frozen-screen selection overlay across all displays.
@MainActor
public final class OverlayController {
    private let capture: CaptureService
    private let pool = OverlayPanelPool()
    private let perfLog = Logger(subsystem: "dev.snapline.Snapline", category: "perf")
    private var session: Session?
    /// The pool's panels are on screen: a run is up, or has finished and is held for its caller.
    private var panelsUp = false
    /// Reads the pixel under the pointer for the loupe's hex label.
    private let probe = PixelProbe()

    /// The loupe is shown (L toggles it); kept for the app's life, not saved.
    private static var loupeOn = true

    /// Latency of the most recent run, hotkey → frozen overlay committed (ms).
    public private(set) var lastLatencyMs: Double?

    private final class Session {
        var mode: OverlayMode
        let showsCursor: Bool
        var continuation: CheckedContinuation<OverlayResult, Never>?
        var screens: [CGDirectDisplayID: Screen] = [:]
        var activeID: CGDirectDisplayID?
        var windowList: [WindowCandidate] = []
        var hovered: WindowCandidate?
        var windowDownPoint: CGPoint?
        /// The pointer's last position, local to the active display.
        var lastPoint: CGPoint?
        /// A mouse button is down (Space then moves the selection rather than switching modes).
        var buttonDown = false
        /// Shift is held: a new selection stays square.
        var shift = false
        /// ⌘ is held: the pointer moves at reduced speed.
        var precision = PrecisionPointer()
        /// ⌘ as last seen. Starts as held when the capture hotkey's own ⌘ is still down, so
        /// precision waits for a press made in the overlay.
        var commandHeld: Bool
        /// Z is held: the frozen screen is shown magnified about the pointer.
        var zoomed = false
        /// The key whose release ends the zoom (the one that typed Z, on any layout).
        var zoomKey: UInt16?
        /// Observes the app losing focus while the overlay is up.
        var deactivation: NSObjectProtocol?
        #if SNAPLINE_SELFTEST
        var injectedLast: CGPoint?
        var injectedFlags: NSEvent.ModifierFlags = []
        #endif
        let primaryHeight: CGFloat
        let presentsBeneath: Bool

        init(mode: OverlayMode, showsCursor: Bool, primaryHeight: CGFloat, presentsBeneath: Bool, commandHeld: Bool) {
            self.mode = mode
            self.showsCursor = showsCursor
            self.primaryHeight = primaryHeight
            self.presentsBeneath = presentsBeneath
            self.commandHeld = commandHeld
        }
    }

    private struct Screen {
        let display: DisplayInfo
        let image: CGImage
        var selection: SelectionModel
        var bounds: CGRect { CGRect(origin: .zero, size: display.appKitFrame.size) }
    }

    public init(capture: CaptureService) {
        self.capture = capture
        pool.onRebuild = { [weak self] in self?.finish(.cancelled) }
        pool.rebuild()
    }

    public func rebuildPool() { pool.rebuild() }

    /// `presentsBeneath`: after an area result the frozen screen stays up until the caller has shown
    /// the result (thumbnail or editor) and calls `hidePanels()`, so one gives way to the other in a
    /// single step. Ordering out the key panel takes 8–14 ms; paid first, it held the card back.
    public func run(mode: OverlayMode, showsCursor: Bool, triggeredAt: ContinuousClock.Instant,
                    presentsBeneath: Bool = false) async -> OverlayResult {
        guard session == nil else { return .cancelled }
        if pool.panels.isEmpty { pool.rebuild() }
        let s = Session(mode: mode, showsCursor: showsCursor, primaryHeight: DisplayInfo.primaryHeight, presentsBeneath: presentsBeneath,
                        commandHeld: NSEvent.modifierFlags.contains(.command))
        if mode == .window { s.windowList = WindowHitTester.candidates() }
        session = s
        s.deactivation = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.keysLost() }
        }
        return await withCheckedContinuation { continuation in
            s.continuation = continuation
            Task { await self.present(s, triggeredAt: triggeredAt) }
        }
    }

    /// Ends the current run, if any, as cancelled.
    public func cancel() { finish(.cancelled) }

    #if SNAPLINE_SELFTEST
    /// Self-test: feeds pointer input to the active display as if the user moved/dragged.
    /// `kind` 0 = move, 1 = down, 2 = drag, 3 = up; `p` in the display's local points.
    /// The event carries `flags`, or else the keys last injected as held.
    public func injectForSelfTest(kind: Int, at p: CGPoint, flags: NSEvent.ModifierFlags? = nil) {
        guard let s = session, let id = s.activeID else { return }
        let delta = s.injectedLast.map { CGVector(dx: p.x - $0.x, dy: p.y - $0.y) } ?? .zero
        s.injectedLast = p
        let f = flags ?? s.injectedFlags
        let input: OverlayInput = switch kind {
        case 1: .down(p, flags: f)
        case 2: .dragged(p, flags: f, delta: delta)
        case 3: .up(p, flags: f)
        default: .moved(p, delta: delta, flags: f)
        }
        handle(input, displayID: id)
    }

    /// Self-test: the modifier keys now held (Shift, ⌘, ⌥), as if pressed or released.
    public func injectFlagsForSelfTest(_ flags: NSEvent.ModifierFlags) {
        guard let s = session, let id = s.activeID else { return }
        s.injectedFlags = flags
        handle(.flags(flags), displayID: id)
    }

    /// Self-test: as if the capture hotkey's ⌘ were still held when the overlay appeared.
    public func commandHeldAtStartForSelfTest() {
        session?.commandHeld = true
        session?.injectedFlags = .command
    }

    /// Self-test: the overlay's panel stops being key, as when another app takes the keyboard.
    public func resignForSelfTest() {
        guard let id = session?.activeID else { return }
        handle(.resigned, displayID: id)
    }

    /// Self-test: the active display's selection (local points), the pointer the overlay acts on, and the state of its keys.
    public var selectionForSelfTest: CGRect? { session.flatMap { s in s.activeID.flatMap { s.screens[$0]?.selection.rect } } }
    public var pointerForSelfTest: CGPoint? { session?.lastPoint }
    public var stateForSelfTest: String {
        guard let s = session else { return "no run" }
        return "mode=\(s.mode) zoomed=\(s.zoomed) loupe=\(Self.loupeOn) precision=\(s.precision.isEngaged)"
    }

    /// Self-test: a key going down (`up` false) or up on the active display, as if typed;
    /// `characters`: what it types (nil: none, so its US position decides).
    public func injectKeyForSelfTest(_ code: UInt16, characters: String? = nil, flags: NSEvent.ModifierFlags = [], up: Bool = false) {
        guard let id = session?.activeID else { return }
        handle(up ? .keyUp(code: code) : .key(code: code, characters: characters, flags: flags, isRepeat: false), displayID: id)
    }

    /// Self-test: the window window mode would capture now, if any.
    public var hoveredWindowForSelfTest: CGWindowID? { session?.hovered?.id }
    #endif

    // MARK: - Presenting

    private func present(_ s: Session, triggeredAt: ContinuousClock.Instant) async {
        let first = DisplayInfo.containingMouse()
        do {
            let cap = try await capture.captureDisplay(first, showsCursor: s.showsCursor)
            guard session === s else { return }
            show(cap, in: s, makeKey: true, triggeredAt: triggeredAt)
        } catch {
            if session === s { finish(.failed(error)) }
            return
        }
        // Remaining displays one at a time (parallel requests just queue up in the system).
        for d in DisplayInfo.all() where d.id != first.id {
            guard let cap = try? await capture.captureDisplay(d, showsCursor: s.showsCursor), session === s else { continue }
            show(cap, in: s, makeKey: false, triggeredAt: nil)
        }
    }

    private func show(_ cap: CapturedImage, in s: Session, makeKey: Bool, triggeredAt: ContinuousClock.Instant?) {
        guard let entry = pool.panels[cap.display.id] else { return }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("overlay show begin display \(cap.display.id)")
        defer { FlowTrace.mark("overlay show end") }
        #endif
        let screen = Screen(display: cap.display, image: cap.image, selection: SelectionModel(bounds: CGRect(origin: .zero, size: cap.display.appKitFrame.size)))
        s.screens[cap.display.id] = screen
        entry.panel.setFrame(cap.display.appKitFrame, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let triggeredAt {
            let log = perfLog
            CATransaction.setCompletionBlock { [weak self] in
                let d = ContinuousClock.now - triggeredAt
                let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
                #if SNAPLINE_SELFTEST
                FlowTrace.mark("overlay committed")
                #endif
                log.notice("overlay-latency-ms=\(ms, format: .fixed(precision: 1), privacy: .public)")
                MainActor.assumeIsolated { self?.lastLatencyMs = ms }
            }
        }
        entry.layers.setFrozen(cap.image, bounds: screen.bounds, scale: cap.display.scale)
        entry.layers.setZoom(cursor: nil, bounds: screen.bounds)
        refresh(cap.display.id, in: s)
        entry.layers.loupe.isHidden = true
        CATransaction.commit()

        entry.panel.overlayView.onInput = { [weak self] input in self?.handle(input, displayID: cap.display.id) }
        entry.panel.ignoresMouseEvents = false
        entry.panel.orderFrontRegardless()
        panelsUp = true
        if makeKey {
            entry.panel.makeKey()
            s.activeID = cap.display.id
            setCursor(in: s)
            let mouse = NSEvent.mouseLocation
            let local = CGPoint(x: mouse.x - cap.display.appKitFrame.minX, y: mouse.y - cap.display.appKitFrame.minY)
            handle(.moved(local, delta: .zero, flags: NSEvent.modifierFlags.intersection([.shift, .command, .option])), displayID: cap.display.id)
        }
    }

    // MARK: - Input

    private func handle(_ input: OverlayInput, displayID id: CGDirectDisplayID) {
        guard let s = session, s.screens[id] != nil else { return }
        #if SNAPLINE_SELFTEST
        switch input {
        case .down(let p, _): FlowTrace.mark("overlay input down(\(p)) on \(id)")
        case .up(let p, _): FlowTrace.mark("overlay input up(\(p)) on \(id)")
        case .key(let code, _, _, _): FlowTrace.mark("overlay input key(\(code)) on \(id)")
        case .keyUp(let code): FlowTrace.mark("overlay input keyUp(\(code)) on \(id)")
        default: break
        }
        #endif
        switch input {
        case .moved(let raw, let delta, let flags):
            focus(id, in: s)
            command(flags, in: s)
            s.shift = flags.contains(.shift)
            let p = pointer(raw, delta: delta, on: id, in: s)
            s.lastPoint = p
            if s.mode == .window { hover(p, on: id, in: s) }
            moveLoupe(to: p, on: id, in: s)
        case .down(let p, let flags):
            focus(id, in: s)
            command(flags, in: s)
            s.shift = flags.contains(.shift)
            s.lastPoint = p
            s.buttonDown = true
            if s.mode == .window {
                s.windowDownPoint = p
                hover(p, on: id, in: s)   // the window clicked, even if the pointer never moved
            } else {
                clearOtherSelections(except: id, in: s)
                s.screens[id]!.selection.mouseDown(at: p)
            }
        case .dragged(let raw, let flags, let delta):
            command(flags, in: s)
            let shift = flags.contains(.shift)
            let p = pointer(raw, delta: delta, on: id, in: s)
            s.shift = shift
            if s.mode == .window, let start = s.windowDownPoint, hypot(p.x - start.x, p.y - start.y) > SelectionModel.minimumDrag {
                // Dragging in window mode starts an area selection instead.
                s.mode = .area
                s.hovered = nil
                s.windowDownPoint = nil
                setCursor(in: s)
                clearOtherSelections(except: id, in: s)
                s.screens[id]!.selection.mouseDown(at: start)
            }
            s.lastPoint = p
            guard s.mode == .area else { return }
            s.screens[id]!.selection.mouseDragged(to: p, shift: shift)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            refresh(id, in: s)
            moveLoupe(to: p, on: id, in: s)
            CATransaction.commit()
        case .up(let raw, let flags):
            // While ⌘ slows the pointer, the release lands where the slowed pointer is.
            let p = s.precision.point ?? raw
            command(flags, in: s)
            s.buttonDown = false
            s.lastPoint = p
            if s.mode == .window {
                s.windowDownPoint = nil
                hover(p, on: id, in: s)
                if let w = s.hovered { finish(.window(w.id)) }
                return
            }
            s.screens[id]!.selection.mouseUp(at: p)
            if let rect = s.screens[id]!.selection.rect { finishArea(id, rect: rect, end: p, in: s) } else { refresh(id, in: s) }
        case .key(let code, let characters, let flags, let isRepeat):
            key(code, letter: SLKeys.letter(characters: characters, keyCode: code), flags: flags, isRepeat: isRepeat, in: s)
        case .keyUp(let code):
            if code == 49, let id = s.activeID, s.screens[id]?.selection.isMoving == true, let p = s.lastPoint {
                s.screens[id]!.selection.endMove(at: p)   // Space released: resizing again
            }
            if code == s.zoomKey { unzoom(in: s) }   // Z released: back to the plain screen
        case .flags(let f):
            modifiers(f, in: s)
        case .resigned:
            keysLost()
        }
    }

    /// The keyboard went elsewhere: ⌘ and Z count as released (their key-ups may never come),
    /// and ⌘ must be pressed again in the overlay to slow the pointer.
    private func keysLost() {
        guard let s = session else { return }
        s.precision.release()
        s.commandHeld = NSEvent.modifierFlags.contains(.command)
        unzoom(in: s)
    }

    /// Ends a held-Z zoom, if one is on.
    private func unzoom(in s: Session) {
        s.zoomKey = nil
        guard s.zoomed else { return }
        s.zoomed = false
        guard let id = s.activeID else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let screen = s.screens[id] { pool.panels[id]?.layers.setZoom(cursor: nil, bounds: screen.bounds) }
        if let p = s.lastPoint { moveLoupe(to: p, on: id, in: s) }
        refresh(id, in: s)
        CATransaction.commit()
    }

    /// ⌘ as an event has it. Precision engages only on a press seen after the overlay appeared
    /// (not the hotkey's ⌘ still held) and ends whenever an event shows ⌘ up, so a release
    /// missed while another window was key can't leave the pointer slowed.
    private func command(_ f: NSEvent.ModifierFlags, in s: Session) {
        let held = f.contains(.command)
        if !held {
            s.precision.release()
        } else if !s.commandHeld, !s.precision.isEngaged, let p = s.lastPoint {
            s.precision.engage(at: p)
        }
        s.commandHeld = held
    }

    /// Shift and ⌘ going down or up, without the pointer moving.
    private func modifiers(_ f: NSEvent.ModifierFlags, in s: Session) {
        guard let id = s.activeID else { return }
        command(f, in: s)
        let shift = f.contains(.shift)
        guard shift != s.shift else { return }
        s.shift = shift
        // Mid-drag, the selection squares (or unsquares) at once rather than on the next move.
        guard s.mode == .area, s.buttonDown, s.screens[id]?.selection.isDragging == true, let p = s.lastPoint else { return }
        s.screens[id]!.selection.mouseDragged(to: p, shift: shift)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        refresh(id, in: s)
        CATransaction.commit()
    }

    /// The point an event at `raw` acts on: `raw`, or while ⌘ is held the slowed pointer, onto
    /// which the cursor is moved. No events are posted; warping the cursor creates none.
    private func pointer(_ raw: CGPoint, delta: CGVector, on id: CGDirectDisplayID, in s: Session) -> CGPoint {
        guard s.precision.isEngaged, id == s.activeID, let screen = s.screens[id] else { return raw }
        let p = s.precision.track(raw, delta: delta, bounds: screen.bounds)
        #if !SNAPLINE_SELFTEST   // self-tests never move the user's pointer
        // Kept a hair inside the display's far edges, which belong to its neighbours.
        let inside = CGPoint(x: min(p.x, screen.bounds.maxX - 0.5), y: max(p.y, screen.bounds.minY + 0.5))
        CGWarpMouseCursorPosition(OverlayGeometry.cgPoint(local: inside, displayFrame: screen.display.appKitFrame, primaryHeight: s.primaryHeight))
        CGAssociateMouseAndMouseCursorPosition(1)   // no pause in pointer input after the warp
        #endif
        return p
    }

    /// The pointer for the mode: a drawn crosshair for an area, a camera for a window.
    private func setCursor(in s: Session) {
        let c = s.mode == .window ? SLCursor.window : SLCursor.crosshair
        for entry in pool.panels.values { entry.panel.overlayView.cursor = c }
        c.set()
    }

    /// `letter`: the letter the key types on the user's layout (`SLKeys.letter`).
    private func key(_ code: UInt16, letter: Character?, flags: NSEvent.ModifierFlags, isRepeat: Bool, in s: Session) {
        guard let id = s.activeID else { return }
        switch (code, letter) {
        case (53, _): finish(.cancelled)                                // Esc
        case (36, _), (76, _):                                           // Return, Enter
            if s.mode == .window {
                if let w = s.hovered ?? s.lastPoint.flatMap({ hitTest($0, on: id, in: s) }) { finish(.window(w.id)) }
            }
            else if let rect = s.screens[id]?.selection.rect, let frame = s.screens[id]?.display.appKitFrame {
                let mouse = NSEvent.mouseLocation
                finishArea(id, rect: rect, end: CGPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY), in: s)
            }
        case (49, _):                                                    // Space
            guard !isRepeat else { return }
            if s.buttonDown {
                // Mid-drag, Space moves the selection while it's held (as macOS's own tool does);
                // it never switches modes with a button down.
                if s.mode == .area, let p = s.lastPoint { s.screens[id]?.selection.beginMove(at: p) }
                return
            }
            s.mode = s.mode == .area ? .window : .area
            s.hovered = nil
            if s.mode == .window {
                if s.windowList.isEmpty { s.windowList = WindowHitTester.candidates() }
                // Highlight what's under the pointer now, not after it next moves.
                if let p = s.lastPoint { s.hovered = hitTest(p, on: id, in: s) }
            }
            setCursor(in: s)
            for other in s.screens.keys { refresh(other, in: s) }
        case (_, "l"):                                                   // L: loupe on or off
            guard !isRepeat else { return }
            Self.loupeOn.toggle()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if Self.loupeOn, let p = s.lastPoint { moveLoupe(to: p, on: id, in: s) } else { pool.panels[id]?.layers.loupe.isHidden = true }
            refresh(id, in: s)
            CATransaction.commit()
        case (_, "z"):                                                   // Z held: magnify
            guard !isRepeat, !s.zoomed, let p = s.lastPoint else { return }
            s.zoomed = true
            s.zoomKey = code
            CATransaction.begin(); CATransaction.setDisableActions(true)
            pool.panels[id]?.layers.loupe.isHidden = true
            moveLoupe(to: p, on: id, in: s)
            CATransaction.commit()
        default:
            // ← → ↓ ↑ and W A S D: 1 pt, or 10 pt with ⌥; Shift resizes (the right or top edge) instead of moving.
            guard let d = OverlayGeometry.nudgeDirection(keyCode: code, letter: letter) else { return }
            let step = SelectionModel.nudgeStep(option: flags.contains(.option))
            s.screens[id]?.selection.nudge(dx: d.dx * step, dy: d.dy * step, resize: flags.contains(.shift))
            refresh(id, in: s)
        }
    }

    private func focus(_ id: CGDirectDisplayID, in s: Session) {
        guard s.activeID != id, let entry = pool.panels[id] else { return }
        if let old = s.activeID {
            pool.panels[old]?.layers.loupe.isHidden = true
            pool.panels[old]?.layers.setZoom(cursor: nil, bounds: .zero)
        }
        s.precision.release()
        s.zoomed = false   // the zoom was the old display's
        s.zoomKey = nil
        s.activeID = id
        entry.panel.makeKey()
    }

    private func clearOtherSelections(except id: CGDirectDisplayID, in s: Session) {
        for other in s.screens.keys where other != id && s.screens[other]?.selection.rect != nil {
            s.screens[other]!.selection = SelectionModel(bounds: s.screens[other]!.bounds)
            refresh(other, in: s)
        }
    }

    private func hitTest(_ p: CGPoint, on id: CGDirectDisplayID, in s: Session) -> WindowCandidate? {
        guard let screen = s.screens[id] else { return nil }
        let cg = OverlayGeometry.cgPoint(local: p, displayFrame: screen.display.appKitFrame, primaryHeight: s.primaryHeight)
        return WindowHitTester.window(at: cg, in: s.windowList, excludingPID: getpid())
    }

    private func hover(_ p: CGPoint, on id: CGDirectDisplayID, in s: Session) {
        let w = hitTest(p, on: id, in: s)
        guard w != s.hovered else { return }
        s.hovered = w
        for other in s.screens.keys { refresh(other, in: s) }
    }

    /// The loupe follows the pointer; while Z is held, the magnified screen does instead.
    private func moveLoupe(to p: CGPoint, on id: CGDirectDisplayID, in s: Session) {
        guard let screen = s.screens[id], let entry = pool.panels[id] else { return }
        if s.zoomed {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            entry.layers.setZoom(cursor: p, bounds: screen.bounds)
            CATransaction.commit()
            return
        }
        guard Self.loupeOn else { return }
        let d = screen.display
        let pixel = CGPoint(x: (p.x * d.scale).rounded(.down), y: ((screen.bounds.height - p.y) * d.scale).rounded(.down))
        let hex = Self.loupeHex(screen.image, at: pixel, probe: probe)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        entry.layers.loupe.isHidden = false
        entry.layers.loupe.frame = OverlayGeometry.loupeFrame(cursor: p, size: LoupeLayer.size, bounds: screen.bounds, safeTop: d.safeTopInset)
        entry.layers.loupe.show(pixel: pixel, hex: hex)
        CATransaction.commit()
    }

    /// The loupe's label for `pixel` (top-left image pixels): the real overlay and the self-test's mock both read it here.
    static func loupeHex(_ image: CGImage, at pixel: CGPoint, probe: PixelProbe) -> String {
        probe.color(image, at: pixel).map { ColorFormat.hex.string($0) } ?? ""
    }

    private func refresh(_ id: CGDirectDisplayID, in s: Session) {
        guard let screen = s.screens[id], let entry = pool.panels[id] else { return }
        if s.mode == .window {
            var local: CGRect?
            if let w = s.hovered {
                let r = ScreenGeometry.cgToAppKit(w.cgFrame, primaryHeight: s.primaryHeight)
                    .offsetBy(dx: -screen.display.appKitFrame.minX, dy: -screen.display.appKitFrame.minY)
                    .intersection(screen.bounds)
                local = r.isNull ? nil : r
            }
            entry.layers.update(bounds: screen.bounds, selection: local, pixelSize: nil, highlight: true)
        } else {
            let rect = screen.selection.rect
            let px = rect.map { ScreenGeometry.pixelRect(forLocal: $0, in: screen.display).size }
            // The size label sits by the corner under the pointer, clear of the loupe beside it.
            let cursor = id == s.activeID ? s.lastPoint : nil
            let safeTop = screen.display.safeTopInset
            let loupe = Self.loupeOn && !s.zoomed ? cursor.map { OverlayGeometry.loupeFrame(cursor: $0, size: LoupeLayer.size, bounds: screen.bounds, safeTop: safeTop) } : nil
            entry.layers.update(bounds: screen.bounds, selection: rect, pixelSize: px, highlight: false,
                                cursor: cursor, safeTop: safeTop, avoid: loupe)
        }
    }

    // MARK: - Finishing

    private func finishArea(_ id: CGDirectDisplayID, rect: CGRect, end: CGPoint, in s: Session) {
        guard let screen = s.screens[id] else { return finish(.cancelled) }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("finishArea begin")
        defer { FlowTrace.mark("finishArea end") }
        #endif
        let px = ScreenGeometry.pixelRect(forLocal: rect, in: screen.display)
        guard let copy = ImageCopy.region(screen.image, pixelRect: px) else { return finish(.cancelled) }
        finish(.area(copy, screen.display, localRect: rect, end: end))
    }

    private func finish(_ result: OverlayResult) {
        guard let s = session else { return }
        #if SNAPLINE_SELFTEST
        // One line per result: a CGImage's description runs to several and names the display's colour profile.
        let summary = switch result {
        case .area(let img, let d, _, _): "area \(img.width)x\(img.height) on display \(d.id)"
        case .window(let id): "window \(id)"
        case .cancelled: "cancelled"
        case .failed(let e): "failed \(e)"
        }
        FlowTrace.mark("overlay finish: \(summary)")
        #endif
        session = nil
        if let o = s.deactivation { NotificationCenter.default.removeObserver(o) }
        for entry in pool.panels.values {
            entry.panel.ignoresMouseEvents = true
            entry.panel.overlayView.onInput = nil
            entry.layers.setZoom(cursor: nil, bounds: .zero)   // a held frozen screen shows unmagnified
        }
        s.screens = [:]
        probe.reset()
        let held: Bool
        if case .area = result { held = s.presentsBeneath } else { held = false }
        if !held { hidePanels() }
        s.continuation?.resume(returning: result)
        s.continuation = nil
        // Dropping the frozen screens from the layers costs a commit of several ms. Pay it
        // once the editor or thumbnail is up, not between mouse-up and showing it.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.hidePanels()   // a no-op unless a caller holding them forgot
            self?.releaseFrozenImages()
        }
    }

    /// Takes the overlay off screen once a run has finished.
    public func hidePanels() {
        guard session == nil, panelsUp else { return }   // a new run has put up its own
        panelsUp = false
        for entry in pool.panels.values { entry.panel.orderOut(nil) }
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("overlay hidden")
        #endif
    }

    private func releaseFrozenImages() {
        guard session == nil else { return }   // a new run has put up its own
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for entry in pool.panels.values { entry.layers.setFrozen(nil, bounds: .zero, scale: 1) }
        CATransaction.commit()
    }
}

#if SNAPLINE_SELFTEST
extension OverlayController {
    /// What a `mockWindow` shows: a drag in progress, the pointer before any drag, a window
    /// highlighted in window mode, a selection dragged into the screen's corner, or Z held.
    public enum MockScene: String, CaseIterable, Sendable { case drag, idle, window, edge, zoom }

    /// Self-test (`make uxshots`): the overlay's layers over a drawn mock image, in a window of
    /// their own (never over real screen content), laid out as the live overlay lays them out.
    public static func mockWindow(image: CGImage, scale: CGFloat, on screen: NSScreen, scene: MockScene = .drag) -> NSWindow {
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let vf = screen.visibleFrame
        let panel = OverlayPanel(frame: CGRect(x: (vf.midX - size.width / 2).rounded(), y: (vf.midY - size.height / 2).rounded(),
                                               width: size.width, height: size.height))
        panel.level = .floating
        let layers = OverlayLayers(root: panel.overlayView.layer!, scale: scale)
        let bounds = CGRect(origin: .zero, size: size)
        let display = DisplayInfo(id: 0, appKitFrame: bounds, scale: scale, safeTopInset: 0)
        var sel: CGRect?, cursor: CGPoint, highlight = false
        switch scene {
        case .drag:
            let r = CGRect(x: size.width * 0.2, y: size.height * 0.35, width: size.width * 0.43, height: size.height * 0.4)
            sel = r; cursor = CGPoint(x: r.maxX, y: r.minY)
        case .idle:
            cursor = CGPoint(x: size.width * 0.27, y: size.height * 0.12)    // the blue button's edge
        case .window:
            sel = CGRect(x: size.width * 0.22, y: 0, width: size.width * 0.78, height: size.height); highlight = true
            cursor = CGPoint(x: size.width * 0.55, y: size.height * 0.6)
        case .edge:
            let r = CGRect(x: size.width * 0.55, y: 0, width: size.width * 0.45, height: size.height * 0.3)
            sel = r; cursor = CGPoint(x: r.maxX, y: r.minY)
        case .zoom:
            cursor = CGPoint(x: size.width * 0.538, y: size.height * 0.105)  // the blue button's rounded corner
        }
        let pixel = CGPoint(x: (min(cursor.x, size.width - 1) * scale).rounded(.down),
                            y: ((size.height - max(cursor.y, 0.5)) * scale).rounded(.down))
        let loupe = OverlayGeometry.loupeFrame(cursor: cursor, size: LoupeLayer.size, bounds: bounds, safeTop: 0)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layers.setFrozen(image, bounds: bounds, scale: scale)
        let px = highlight ? nil : sel.map { ScreenGeometry.pixelRect(forLocal: $0, in: display).size }
        layers.update(bounds: bounds, selection: sel, pixelSize: px, highlight: highlight, cursor: cursor, avoid: loupe)
        if scene == .zoom {
            layers.loupe.isHidden = true
            layers.setZoom(cursor: cursor, bounds: bounds)
        } else {
            layers.loupe.frame = loupe
            layers.loupe.show(pixel: pixel, hex: loupeHex(image, at: pixel, probe: PixelProbe()))
        }
        CATransaction.commit()
        panel.orderFrontRegardless()
        return panel
    }
}
#endif
