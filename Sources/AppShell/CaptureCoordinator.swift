import AppKit
import Annotations
import Capture
import Editor
import Imaging
import Overlay
import Pin
import Recognition
import ScrollCapture
import UniformTypeIdentifiers
import os

/// Runs a capture end to end: permission check → capture → copy/save → editor or thumbnail.
@MainActor
public final class CaptureCoordinator {
    // Internal for the all-in-one capture (CaptureCoordinator+AllInOne.swift).
    let settings: Settings
    let capture: CaptureService
    let overlay: OverlayController
    private var editors: [ObjectIdentifier: EditorWindowController] = [:]
    /// Restore Previous Capture's store (set by the app; tests and self-test builds leave it nil,
    /// so they never keep captures), and which entry each editor shows.
    var history: CaptureHistory?
    private var historyIDs: [ObjectIdentifier: String] = [:]
    /// Per-app styles (AppStyles.swift; set by the app, like `history`): nil in tests and self-test
    /// builds unless they bring their own store, so nothing they do is learned.
    var styles: AppStyles?
    /// Bumped by each Restore Previous or step load, and by Clear: a load that comes back after
    /// a newer one, or after the history was cleared, does nothing.
    private var historyGeneration = 0
    /// The store, while the setting to keep captures is on.
    /// With history off, just the newest capture is kept (one entry), so opening the app again can bring it back.
    var lastCapture: CaptureHistory?
    /// Where captures are kept: the history, or with it off, the last-capture store.
    private var keptHistory: CaptureHistory? { settings.keepCaptureHistory ? history : lastCapture }
    /// The store each capture id was kept in: turning history on or off doesn't move what's open,
    /// so an editor or card keeps writing to (and removing from) its own store.
    private var historyStores: [String: CaptureHistory] = [:]
    private func store(for id: String) -> CaptureHistory? { historyStores[id] ?? keptHistory }
    /// A capture is under way. When it ends, cards hidden for it come back (unless it left a new card, which did that).
    var busy = false { didSet { if !busy { ThumbnailPanel.restoreAfterCapture() } } }
    /// For Esc/Return while a scrolling capture runs.
    public var hotkeys: HotkeyCenter?
    /// Where Copy puts captures (the card, the after-capture copy, the editor); tests use their own.
    var pasteboard: NSPasteboard = .general
    #if SNAPLINE_SELFTEST
    /// Self-test: the last capture handed to the card or editor: its pixel size, scale and kind.
    private(set) var lastDeliveredForSelfTest: (size: CGSize, scale: CGFloat, kind: CaptureKind)?
    #endif
    private let log = Logger(subsystem: "dev.snapline.Snapline", category: "capture")

    public init(settings: Settings, capture: CaptureService, overlay: OverlayController) {
        self.settings = settings
        self.capture = capture
        self.overlay = overlay
    }

    // Seams: every capture passes through these, so tests can stand in for the screen.
    var screenCaptureGranted: @MainActor () -> Bool = { Permissions.screenCaptureGranted }
    /// The app under the middle of a captured rect (global CG points), for per-app styles.
    var sourceAppIn: @MainActor (CGRect) -> SourceApp? = { CaptureCoordinator.sourceApp(centredIn: $0) }
    var releaseHUDs: @MainActor () async -> Void = { await CaptureCoordinator.dismissHUDs() }
    /// Puts an editor on screen (at `frame` when restoring), or brings one already open forward;
    /// tests keep them off screen so they never take the keyboard from other tests.
    var presentEditor: @MainActor (_ editor: EditorWindowController, _ frame: CGRect?, _ alreadyOpen: Bool) -> Void = { editor, frame, open in
        guard open else { editor.show(restoringFrame: frame); return }
        // One kept off screen (a command-line editor) is shown properly: sized and placed if never shown, counted as open.
        guard editor.window?.isVisible == true else { editor.scriptShow(firstTime: true); return }
        editor.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    /// Window pixels and the scale ScreenCaptureKit rendered them at.
    lazy var captureWindow: @MainActor (_ id: CGWindowID, _ ignoreShadow: Bool, _ cursor: Bool) async throws(CaptureError) -> CapturedWindow
        = { [capture] id, shadow, cursor throws(CaptureError) in
            try await capture.captureWindowScaled(id: id, ignoreShadow: shadow, showsCursor: cursor)
        }
    /// The one way into the overlay.
    lazy var selectOnScreen: @MainActor (_ mode: OverlayMode, _ cursor: Bool, _ triggeredAt: ContinuousClock.Instant,
                              _ presentsBeneath: Bool) async -> OverlayResult = { [capture, overlay] mode, cursor, t, beneath in
        if mode == .window { await capture.prefetchShareableContent() }
        return await overlay.run(mode: mode, showsCursor: cursor, triggeredAt: t, presentsBeneath: beneath)
    }

    /// Our toast and cards must not end up in the capture, and a card's Return and Esc hot keys
    /// must not outlive it into the overlay (or the editor's Add Capture, or a countdown). The card
    /// stack steps off the screen and comes back once the capture is done, with the new card in front.
    static func dismissHUDs() async {
        let toast = Toast.hideNow()
        let cards = ThumbnailPanel.hideForCapture()
        if toast || cards { try? await Task.sleep(for: .milliseconds(80)) }
    }

    /// The start of every capture, whatever its kind or entry point: one at a time, with
    /// permission, and with the HUDs gone. The caller clears `busy` when it's done.
    func beginCapture() async -> Bool {
        guard !busy else { return false }
        guard screenCaptureGranted() else { OnboardingWindow.show(); return false }
        busy = true
        await releaseHUDs()
        return true
    }

    nonisolated static func showsCursor(_ setting: CaptureCursor, kind: CaptureKind) -> Bool {
        switch setting {
        case .include: true
        case .exclude: false
        case .auto: kind == .delayed
        }
    }

    public func perform(_ kind: CaptureKind, triggeredAt: ContinuousClock.Instant = .now) async {
        guard await beginCapture() else { return }
        defer { busy = false }
        let cursor = Self.showsCursor(settings.captureCursor, kind: kind)
        do {
            switch kind {
            case .fullscreen:
                let d = DisplayInfo.containingMouse()
                let cap = try await capture.captureDisplay(d, showsCursor: cursor)
                await deliver(cap.image, scale: d.scale, kind: kind, source: sourceAppIn(d.cgBounds), area: CaptureArea(rect: d.cgBounds, displayID: d.id))
            case .area, .anyWindow:
                await runOverlay(kind == .area ? .area : .window, kind: kind, cursor: cursor, triggeredAt: triggeredAt)
            case .activeWindow:
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
                guard let w = WindowHitTester.candidates().first(where: { $0.layer == 0 && $0.ownerPID == pid && $0.alpha > 0 }) else {
                    Toast.show("No active window to capture")
                    return
                }
                let shot = try await windowImage(w.id, kind: kind)
                await deliver(shot.image, scale: shot.scale, kind: kind, source: Self.sourceApp(pid: w.ownerPID),
                              area: CaptureArea(rect: .zero, displayID: 0, windowID: w.id))
            case .repeatArea:
                guard let last = settings.lastArea, let d = DisplayInfo.all().first(where: { $0.id == last.displayID }) else {
                    await runOverlay(.area, kind: .area, cursor: cursor, triggeredAt: triggeredAt)
                    return
                }
                let img = try await capture.captureRect(cgRect: last.cgRect, display: d, showsCursor: cursor)
                await deliver(img, scale: d.scale, kind: kind, source: sourceAppIn(last.cgRect), area: CaptureArea(rect: last.cgRect, displayID: d.id))
            case .scrolling, .scrollingUp, .manualScrolling:
                await runScrolling(kind, triggeredAt: triggeredAt)
            case .delayed:
                guard await countdown(3) else { return }   // Esc cancels
                let d = DisplayInfo.containingMouse()
                let cap = try await capture.captureDisplay(d, showsCursor: cursor)
                await deliver(cap.image, scale: d.scale, kind: kind, source: sourceAppIn(d.cgBounds))
            }
        } catch {
            handle(error)
        }
    }

    private func runOverlay(_ mode: OverlayMode, kind: CaptureKind, cursor: Bool, triggeredAt: ContinuousClock.Instant) async {
        switch await selectOnScreen(mode, cursor, triggeredAt, true) {
        case .area(let img, let d, let localRect, let end):
            // Read while the frozen screen (Inlay's own, so passed over) still covers the windows.
            let source = sourceAppIn(Self.globalRect(localRect, on: d))
            // The card or editor goes up under the frozen screen, which then leaves in one step.
            await deliver(img, scale: d.scale, kind: kind, anchor: CGPoint(x: end.x + d.appKitFrame.minX, y: end.y + d.appKitFrame.minY),
                          source: source, area: CaptureArea(rect: Self.globalRect(localRect, on: d), displayID: d.id))
            overlay.hidePanels()
            // Stored once the result is up: the write posts Settings.didChange, which others handle.
            let global = localRect.offsetBy(dx: d.appKitFrame.minX, dy: d.appKitFrame.minY)
            settings.lastArea = StoredArea(cgRect: ScreenGeometry.appKitToCG(global, primaryHeight: DisplayInfo.primaryHeight), displayID: d.id)
        case .window(let id):
            do {
                let shot = try await windowImage(id, kind: .anyWindow)
                await deliver(shot.image, scale: shot.scale, kind: .anyWindow, source: Self.sourceApp(ofWindow: id),
                              area: CaptureArea(rect: .zero, displayID: 0, windowID: id))
            } catch {
                handle(error)
            }
        case .cancelled:
            break
        case .failed(let e):
            handle(e)
        }
    }

    /// Select an area, then capture it while the page scrolls (Inlay scrolls in auto
    /// modes; the user does in manual mode). Esc cancels, Return finishes. Without Accessibility,
    /// auto modes fall back to manual scrolling, every time with the HUD saying why and offering
    /// to open the setting; once allowed, the next capture scrolls.
    private func runScrolling(_ kind: CaptureKind, triggeredAt: ContinuousClock.Instant) async {
        let requested: ScrollMode = switch kind {
        case .scrollingUp: .auto(.up)
        case .manualScrolling: .manual
        default: .auto(.down)
        }
        let (plan, help) = AccessibilityPrompt.scrollPlan(requested)
        let mode = plan.mode
        let d: DisplayInfo, localRect: CGRect
        switch await selectOnScreen(.area, false, triggeredAt, false) {
        case .area(_, let display, let rect, _): (d, localRect) = (display, rect)
        case .failed(let e): handle(e); return
        default: return
        }
        let global = localRect.offsetBy(dx: d.appKitFrame.minX, dy: d.appKitFrame.minY)
        let region = ScreenGeometry.appKitToCG(global, primaryHeight: DisplayInfo.primaryHeight)
        await runScrollSession(region, on: d, mode: mode, help: help, kind: mode == .manual && kind != .manualScrolling ? .manualScrolling : kind)
    }

    /// Films `region` (global CG points) while the page scrolls, then delivers the stitched image.
    /// Esc cancels, Return finishes; a capture that stopped short of the page's end says why.
    func runScrollSession(_ region: CGRect, on d: DisplayInfo, mode: ScrollMode, help: ScrollAccessibilityHelp?, kind: CaptureKind) async {
        // Let the overlay leave the screen before filming starts.
        try? await Task.sleep(for: .milliseconds(150))
        let session = ScrollSession(region: region, display: d, mode: mode, maxHeight: settings.scrollMaxHeight, speed: settings.scrollSpeed)
        session.accessibilityHelp = help
        let keys = [hotkeys?.registerTemporary(keyCode: 53) { session.cancel() },
                    hotkeys?.registerTemporary(keyCode: 36) { session.finish() }].compactMap { $0 }
        let outcome = await session.run()
        keys.forEach { hotkeys?.unregisterTemporary($0) }
        switch outcome {
        case .image(let img, let scale):
            await deliver(img, scale: scale, kind: kind, source: sourceAppIn(region))
            switch session.stopReason {
            case .maxHeight: Toast.show("Stopped at the \(settings.scrollMaxHeight.formatted()) px limit")
            case .lostTrack: Toast.show("Stopped where the page stopped lining up")
            case .reachedEnd, .pointerAway, .targetGone, nil: break
            }
        case .cancelled: break
        case .failed(let message): Toast.show(message, kind: .error)
        }
    }

    /// A window capture on the chosen background: transparent or trimmed as captured, or
    /// composed over the desktop picture or a solid colour (Shottr's window backgrounds). Composing
    /// keeps the window image's pixel size, so the capture's own scale carries through unchanged.
    func windowImage(_ id: CGWindowID, kind: CaptureKind) async throws(CaptureError) -> CapturedWindow {
        let bg = settings.windowBackground
        // Padding (Settings ▸ Capture) frames it on a canvas of its own; without, the shadow is macOS's or none.
        if let framed = try await framedWindowImage(id, kind: kind) { return framed }
        let shot = try await captureWindow(id, !windowFraming.wantsNativeShadow, Self.showsCursor(settings.captureCursor, kind: kind))
        let img = shot.image
        let solid = RGBA8(hex: settings.windowSolidColor) ?? RGBA8(r: 0xE9, g: 0xE9, b: 0xEB, a: 255)
        switch bg {
        case .solid:
            return CapturedWindow(image: WindowComposer.compose(window: img, fill: .solid(solid)) ?? img, scale: shot.scale)
        case .wallpaper:
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            let url = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
            let side = max(img.width, img.height)
            let wallpaper = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                return url.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
            }.value
            // Dynamic or aerial wallpapers aren't plain images: fall back to the solid colour.
            return CapturedWindow(image: WindowComposer.compose(window: img, fill: wallpaper.map { .image($0) } ?? .solid(solid)) ?? img,
                                  scale: shot.scale)
        case .transparent, .trimShadow:
            return shot
        }
    }

    /// Floats `image` above all windows (Shottr's Pin).
    func pin(_ image: CGImage, scale: CGFloat) {
        PinManager.shared.pin(image, scale: scale, actions: PinActions(
            edit: { [weak self] img, s in self?.openEditor(img, scale: s) },
            fileName: { [weak self] in self?.fileName() ?? "Inlay" }))
    }

    /// Recognize Text/QR: select an area, then copy its text (or QR payload).
    public func recognizeText() async {
        guard let (img, _) = await captureAreaOnly() else { return }
        await recognize(img)
    }

    /// Copies the text or QR payload in `image` and says what happened.
    func recognize(_ image: CGImage) async {
        Toast.show("Recognizing text…", kind: .progress)
        let result = await OCRProcess.recognize(image, language: settings.ocrLanguage)
        let m = OCRMessage.for(result, removeLineBreaks: settings.ocrRemoveLineBreaks)
        if let text = m.copy {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        Toast.show(m.toast)
    }

    /// An area selection whose image is returned instead of delivered (Add Capture, OCR).
    func captureAreaOnly() async -> (CGImage, CGFloat)? {
        guard await beginCapture() else { return nil }
        defer { busy = false }
        let cursor = Self.showsCursor(settings.captureCursor, kind: .area)
        switch await selectOnScreen(.area, cursor, .now, false) {
        case .area(let img, let d, _, _): return (img, d.scale)
        case .failed(let e): handle(e); return nil
        default: return nil
        }
    }

    func handle(_ error: Error) {
        if (error as? CaptureError) == .permissionDenied {
            OnboardingWindow.show()
        } else {
            log.error("capture failed: \(String(describing: error), privacy: .public)")
            Toast.show("Capture failed")
        }
    }

    // MARK: - After capture

    var outputConfig: OutputConfig {
        OutputConfig(folder: settings.saveFolder, template: settings.fileNameTemplate, format: settings.saveFormat,
                     downscaleTo1x: settings.downscaleRetina)
    }

    func fileName() -> String {
        FileNameTemplate.render(settings.fileNameTemplate, date: .now, timeZone: .current)
    }

    /// Copy/save work for a capture, sharing its one PNG encode; replaceable in tests.
    lazy var runOutputs: @MainActor (CGImage, CGFloat, AfterCapturePlan, SharedPNG) async -> Void = { [weak self] image, scale, plan, png in
        guard let self else { return }
        let copied = plan.copy ? await Output.copy(png, pasteboard: pasteboard) : true
        if plan.save { await Output.save(image, scale: scale, config: outputConfig, png: png, pasteboard: pasteboard) }
        if !copied { Toast.show("Couldn't copy the image", kind: .error) } else if plan.present == .none, plan.copy, !plan.save { Toast.show("Copied") }
    }

    /// Reads captures for sensitive info before an output (Settings ▸ Privacy); tests fake it.
    var sensitiveScanner: OutputRedaction.Scanner = OutputRedaction.ocr

    /// With "Redact before Copy or Save" on, a capture's outputs outside the editor (the automatic
    /// copy and save, the card's Copy, Save and drag-out) share one reading of it; nil when it's off,
    /// so a capture never waits on it then.
    func outputRedaction(_ image: CGImage, scale: CGFloat) -> OutputRedaction? {
        guard settings.redactBeforeOutput else { return nil }
        return OutputRedaction(image: image, scale: scale, preferences: settings.redaction, scanner: sensitiveScanner)
    }

    /// The automatic copy and save, redacted first when `redaction` is given. An image that
    /// couldn't be checked isn't copied or saved (a toast says so) rather than go out unredacted.
    func runAutomaticOutputs(_ image: CGImage, scale: CGFloat, plan: AfterCapturePlan, png: SharedPNG, redaction: OutputRedaction?) async {
        let run = runOutputs
        guard let redaction else { return await run(image, scale, plan, png) }
        let what = plan.copy && plan.save ? "copied or saved" : plan.copy ? "copied" : "saved"
        switch await redaction.outcome() {
        case .unchanged:
            await run(image, scale, plan, png)
        case .redacted(let redacted, let count):
            await run(redacted, scale, plan, SharedPNG(redacted))
            let done = plan.copy && plan.save ? "copied and saved" : plan.copy ? "copied" : "saved"
            Toast.show(OutputRedaction.redactedText(count, then: done), kind: .success)
        case .unreadable:
            Toast.show(OutputRedaction.unreadableText(what), kind: .error)
        }
    }

    /// `anchor`: where an area selection ended (global AppKit points); the thumbnail appears there.
    /// `source`: the app it was captured from, for per-app styles (CaptureCoordinator+Styles).
    /// `area`: what was captured, remembered for Capture After (CaptureAreas.swift).
    func deliver(_ image: CGImage, scale: CGFloat, kind: CaptureKind, anchor: CGPoint? = nil, source: SourceApp? = nil,
                 area: CaptureArea? = nil) async {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("deliver \(image.width)x\(image.height)")
        lastDeliveredForSelfTest = (CGSize(width: image.width, height: image.height), scale, kind)
        #endif
        let plan = AfterCapturePlan.resolve(kind, show: settings.afterCaptureShow, copy: settings.afterCaptureCopy,
                                            save: settings.afterCaptureSave, areaPresentation: settings.areaPresentation)
        // One PNG encode, made by whichever of history, Copy and Save gets to it first.
        let png = SharedPNG(image)
        let redaction = outputRedaction(image, scale: scale)
        // Only queues the write: encoding runs on the history's own background queue.
        let store = keptHistory
        let historyID = store?.add(image, scale: scale, png: png, source: source)
        if let historyID { historyStores[historyID] = store }
        // While a guide is on, the capture is also its next step (PublishSupport.swift).
        addToGuide(image, scale: scale)
        if let area { CaptureAreas.of(self).record(area, doc: nil, history: historyID) }
        // Present first; encoding for copy/save runs afterwards so it never delays the editor.
        defer {
            // After this turn, so loading the sound never holds up the card's first frame.
            if settings.captureSound { Task { @MainActor in CaptureSound.play() } }
            if plan.copy || plan.save {
                Task { await runAutomaticOutputs(image, scale: scale, plan: plan, png: png, redaction: redaction) }
            }
        }
        switch plan.present {
        case .editor:
            let editor = openEditor(image, scale: scale, historyID: historyID, source: source, redaction: redaction)
            autoApplyStyle(to: editor, announce: true)
            if kind.isScrolling { editor.beginTrim() }
        case .thumbnail:
            ThumbnailPanel.show(image: image, scale: scale, anchor: anchor, hide: settings.thumbnailHide, autoClose: settings.thumbnailAutoClose,
                                stacks: true, fileName: { [weak self] in self?.fileName() ?? "Inlay" },
                                actions: cardActions(image, scale: scale, historyID: historyID, png: png, used: plan.copy || plan.save,
                                                     trims: kind.isScrolling, source: source, redaction: redaction))
            // Read it now, so the card's Copy, Save or drag-out doesn't wait.
            redaction?.prefetch()
        case .none:
            break
        }
    }

    /// The card's buttons, sharing the capture's PNG encode. A card closed (Esc or its close badge)
    /// before anyone used the capture discards it from Restore Previous; `used` when it was already
    /// copied or saved automatically. Copy, Save, Recognize Text and a drag-out use it.
    /// `trims`: Edit opens the editor ready to trim the capture's ends (a scrolling capture).
    /// `redaction`: Copy, Save and a drag-out redact first (Settings ▸ Privacy); made here when
    /// not given and the setting is on.
    func cardActions(_ image: CGImage, scale: CGFloat, historyID: String?, png: SharedPNG? = nil, used: Bool = false,
                     trims: Bool = false, source: SourceApp? = nil, redaction: OutputRedaction? = nil) -> ThumbnailActions {
        let usedFlag = Flag()
        usedFlag.on = used
        let png = png ?? SharedPNG(image)
        if let redaction = redaction ?? outputRedaction(image, scale: scale) {
            return redactingCardActions(image, scale: scale, png: png, redaction: redaction,
                                        plain: cardActions(image, scale: scale, historyID: historyID, png: png, used: used, trims: trims,
                                                           source: source, usedFlag: usedFlag, redaction: redaction))
        }
        return cardActions(image, scale: scale, historyID: historyID, png: png, used: used, trims: trims, source: source, usedFlag: usedFlag)
    }

    /// `plain`'s Copy, Save and drag-out, each redacting first; nothing goes out when the image
    /// couldn't be checked.
    private func redactingCardActions(_ image: CGImage, scale: CGFloat, png: SharedPNG, redaction: OutputRedaction,
                                      plain: ThumbnailActions) -> ThumbnailActions {
        var actions = plain
        let markUsed = plain.dragOut
        actions.copy = { [pasteboard] in
            markUsed()
            Task {
                switch await redaction.outcome() {
                case .unchanged: Toast.show(await Output.copy(png, pasteboard: pasteboard) ? "Copied" : "Couldn't copy the image")
                case .redacted(let out, let count):
                    let ok = await Output.copy(out, pasteboard: pasteboard)
                    Toast.show(ok ? OutputRedaction.redactedText(count, then: "copied") : "Couldn't copy the image", kind: ok ? .success : .error)
                case .unreadable: Toast.show(OutputRedaction.unreadableText("copied"), kind: .error)
                }
            }
        }
        actions.save = { [weak self] in
            guard let self else { return }
            markUsed()
            let config = outputConfig, pasteboard = pasteboard
            Task {
                switch await redaction.outcome() {
                case .unchanged: await Output.save(image, scale: scale, config: config, png: png, pasteboard: pasteboard)
                case .redacted(let out, let count):
                    await Output.save(out, scale: scale, config: config, pasteboard: pasteboard) { message in
                        Toast.show(message == "Saved" ? OutputRedaction.redactedText(count, then: "saved") : message)
                    }
                case .unreadable: Toast.show(OutputRedaction.unreadableText("saved"), kind: .error)
                }
            }
        }
        actions.dragContent = {
            Task { @MainActor in
                switch await redaction.outcome() {
                case .unchanged: return image
                case .redacted(let out, _): return out
                case .unreadable:
                    Toast.show(OutputRedaction.unreadableText("dropped"), kind: .error)
                    return nil
                }
            }
        }
        actions.cancel = { redaction.cancel() }
        return actions
    }

    private func cardActions(_ image: CGImage, scale: CGFloat, historyID: String?, png: SharedPNG, used: Bool,
                             trims: Bool, source: SourceApp?, usedFlag: Flag, redaction: OutputRedaction? = nil) -> ThumbnailActions {
        ThumbnailActions(
            edit: { [weak self] in
                guard let self else { return }
                let editor = openEditor(image, scale: scale, historyID: historyID, source: source, redaction: redaction)
                autoApplyStyle(to: editor, announce: true)
                if trims { editor.beginTrim() }
            },
            copy: { [pasteboard] in
                usedFlag.on = true
                Task { Toast.show(await Output.copy(png, pasteboard: pasteboard) ? "Copied" : "Couldn't copy the image") }
            },
            save: { [weak self] in
                guard let self else { return }
                usedFlag.on = true
                let config = outputConfig, pasteboard = pasteboard
                Task { await Output.save(image, scale: scale, config: config, png: png, pasteboard: pasteboard) }
            },
            ocr: { [weak self] in usedFlag.on = true; Task { await self?.recognize(image) } },
            pin: { [weak self] in self?.pin(image, scale: scale) },
            dragOut: { usedFlag.on = true },
            close: { [weak self] in
                if !usedFlag.on, let historyID { self?.store(for: historyID)?.remove(historyID) }
            })
    }

    @discardableResult
    public func openEditor(_ image: CGImage, scale: CGFloat) -> EditorWindowController {
        openEditor(image, scale: scale, historyID: nil)
    }

    /// `historyID`: the Restore Previous Capture entry the editor shows, kept with its document on
    /// close; `restoring`: that document, brought back; `frame`: where its window last was.
    @discardableResult
    /// `source`: the app it was captured from (per-app styles; the caller applies the app's style).
    func openEditor(_ image: CGImage, scale: CGFloat, historyID: String?,
                    restoring: (EditorDocument.Snapshot, [UUID: CGImage])? = nil, frame: CGRect? = nil,
                    source: SourceApp? = nil, redaction: OutputRedaction? = nil) -> EditorWindowController {
        let actions = EditorActions(
            copy: { [pasteboard] png in PasteboardWriter.shared.write(png, to: pasteboard) },
            save: { [weak self] img in
                guard let self else { return nil }
                let config = outputConfig, pasteboard = pasteboard
                return Task { await Output.save(img, scale: scale, config: config, pasteboard: pasteboard) != nil }
            },
            saveAs: { [weak self] img in self?.saveAs(img, scale: scale) },
            pin: { [weak self] img in self?.pin(img, scale: scale) },
            closesAfterOutput: { [weak self] in self?.settings.closeEditorAfterOutput ?? false },
            fileName: { [weak self] in self?.fileName() ?? "Inlay" },
            addCapture: { [weak self] done in
                Task { @MainActor in done(await self?.captureAreaOnly()) }
            },
            backdropChanged: { [weak self] b in self?.settings.lastBackdrop = b },
            recognizeText: { [weak self] img in Task { await self?.recognize(img) } },
            stepHistory: { [weak self] editor, older in self?.stepHistory(from: editor, older: older) })
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("editor init begin")
        #endif
        let editor = EditorWindowController(image: image, scale: scale, preferences: settings.editorPreferences, actions: actions)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("editor init end")
        defer { FlowTrace.mark("editor show() returned") }
        #endif
        let key = ObjectIdentifier(editor)
        if let (document, images) = restoring { editor.restore(document, images: images) }
        historyIDs[key] = historyID
        trackStyles(editor, source: source)
        editor.onClose = { [weak self, weak editor] in
            guard let self else { return }
            if let editor { untrackStyles(editor) }
            editors[key] = nil
            if let id = historyIDs.removeValue(forKey: key), let editor { keep(editor, as: id) }
        }
        editors[key] = editor
        // The capture's own reading for sensitive info (its automatic outputs or card), shared so
        // the editor doesn't read the same image again.
        if let redaction { editor.shareSensitiveReading(of: image, kinds: redaction.lookingFor) { await redaction.findings() } }
        presentEditor(editor, frame, false)
        return editor
    }

    /// Writes what `editor` shows back into entry `id`.
    private func keep(_ editor: EditorWindowController, as id: String) {
        guard let history = store(for: id) else { return }
        let state = editor.historyState()
        history.save(id: id, document: state.document, images: state.images, base: editor.baseImageChanged ? editor.baseImage : nil,
                     frame: editor.window?.frame, source: editor.sourceApp)
    }

    // MARK: - Restore Previous Capture

    /// The status menu's Restore Previous Capture: the newest capture in an editor, as last edited.
    public func restorePreviousCapture() {
        guard let history = keptHistory else { Toast.show(history == nil ? "No previous capture" : "Capture history is off in Settings"); return }
        let generation = nextHistoryGeneration()
        history.load(.newest) { [weak self] entry in
            guard let self, historyLoadIsCurrent(generation, from: history) else { return }
            open(entry, from: history, empty: "No previous capture")
        }
    }

    /// Opening the app again: the newest capture in an editor (or its editor brought forward);
    /// `otherwise` runs when none is kept (history off, cleared or expired).
    public func reopenLastCapture(otherwise: @escaping @MainActor () -> Void) {
        guard let history = keptHistory else { otherwise(); return }
        let generation = nextHistoryGeneration()
        history.load(.newest) { [weak self] entry in
            guard let self, historyLoadIsCurrent(generation, from: history) else { return }
            guard let entry else { otherwise(); return }
            open(entry, from: history, empty: "No previous capture")
        }
    }

    private func nextHistoryGeneration() -> Int {
        historyGeneration += 1
        return historyGeneration
    }

    /// A load still wanted: no newer load or Clear since it was asked for, and the setting still on.
    private func historyLoadIsCurrent(_ generation: Int, from store: CaptureHistory) -> Bool {
        generation == historyGeneration && keptHistory === store
    }

    /// ⌘[ / ⌘] in an editor: the capture before or after the one it shows, in its place. An editor
    /// showing no capture (a file, the clipboard) stays open, edits and all: ⌘[ opens the newest
    /// capture beside it, and there's nothing after it.
    func stepHistory(from editor: EditorWindowController, older: Bool) {
        let key = ObjectIdentifier(editor)
        let current = historyIDs[key]
        let empty = older ? "No earlier capture" : "No later capture"
        guard let history = keptHistory, current != nil || older else { Toast.show(empty); return }
        let generation = nextHistoryGeneration()
        history.load(.neighbour(of: current, older: older)) { [weak self, weak editor] entry in
            // Nothing if the editor stepped from has closed, or shows another capture by now.
            guard let self, historyLoadIsCurrent(generation, from: history), let editor, editors[key] === editor, historyIDs[key] == current else { return }
            // An entry already open elsewhere comes forward; this editor stays.
            if let entry, current != nil, !historyIDs.values.contains(entry.id) { editor.close() }   // keeps its document first
            open(entry, from: history, empty: empty)
        }
    }

    /// The open editors, each with the entry it shows (for tests).
    var openEditors: [(editor: EditorWindowController, historyID: String?)] { editors.map { ($0.value, historyIDs[$0.key]) } }

    /// Opens `entry` in an editor, or brings forward the editor already showing it.
    private func open(_ entry: CaptureHistory.Entry?, from store: CaptureHistory, empty: String) {
        guard let entry else { Toast.show(empty); return }
        historyStores[entry.id] = store
        if let key = historyIDs.first(where: { $0.value == entry.id })?.key, let open = editors[key] {
            presentEditor(open, nil, true)
            return
        }
        openEditor(entry.image, scale: entry.scale, historyID: entry.id, restoring: entry.document.map { ($0, entry.images) }, frame: entry.frame,
                   source: entry.source)
    }

    /// Settings' and the status menu's Clear Capture History (and turning the setting off): every
    /// kept capture goes; editors open on them keep nothing back when they close.
    public func clearCaptureHistory() {
        history?.removeAll()
        lastCapture?.removeAll()
        historyIDs = [:]
        historyStores = [:]
        historyGeneration += 1
    }

    /// At quit: keeps what each open editor shows (while the setting is on), then waits up to a
    /// second for the history's queue, whatever the setting. A Clear or a turn-off just before
    /// quitting skips the writes queued ahead of it, so its deletion fits in that wait; if it
    /// doesn't, its marker has the next launch finish it.
    public func keepOpenEditorsForQuit() {
        if keptHistory != nil {
            for (key, id) in historyIDs { if let editor = editors[key] { keep(editor, as: id) } }
        }
        // Both stores share the second: a quit never waits longer.
        let clock = ContinuousClock(), end = clock.now + .seconds(1)
        for store in [history, lastCapture].compactMap({ $0 }) {
            let left = clock.now.duration(to: end)
            _ = store.drain(timeout: max(0, Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18))
        }
    }

    /// Save As uses the system save dialog (a system sheet, not app UI) with a kit format picker.
    /// The task is true once the file is written; nil when the panel was dismissed.
    private func saveAs(_ image: CGImage, scale: CGFloat) -> Task<Bool, Never>? {
        let panel = NSSavePanel()
        let formats: [SaveFormat] = [.png, .jpeg, .heic]
        let picker = SLDropdownAccessory(options: ["PNG", "JPEG", "HEIC"])
        panel.accessoryView = picker
        panel.nameFieldStringValue = fileName() + ".png"
        panel.allowedContentTypes = [.png]
        picker.onChange = { i in
            panel.allowedContentTypes = [formats[i].utType]
        }
        let downscale = settings.downscaleRetina
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let format = formats[picker.selectedIndex]
        return Task.detached {
            do {
                try ImageEncoder.write(image, as: format, downscaleTo1x: downscale, scale: scale, to: url)
                await MainActor.run { Toast.show("Saved") }
                return true
            } catch {
                await MainActor.run { Toast.show("Couldn't save the image") }
                return false
            }
        }
    }

    // MARK: - Open file / clipboard

    public func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .gif, .tiff]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        openEditor(img, scale: 1)
    }

    public func openFromClipboard() {
        guard let ns = NSImage(pasteboard: .general),
              let img = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            Toast.show("No image on the clipboard")
            return
        }
        openEditor(img, scale: 1)
    }
}

/// A flag shared by a card's actions.
@MainActor private final class Flag { var on = false }
