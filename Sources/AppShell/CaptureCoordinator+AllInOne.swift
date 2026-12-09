import AppKit
import Capture
import Editor
import Imaging
import Overlay
import ScrollCapture

/// The all-in-one capture (CleanShot X's): one hotkey opens the frozen screen with a mode bar at
/// the bottom; Area draws at once, and Window, Fullscreen, Scrolling and Text are a key (1–5) or a
/// click away, with a self-timer (T) and the previous area (R). Each mode hands off to the capture
/// path of its own; the bar's mode is remembered for next time.
extension CaptureCoordinator {
    public func performAllInOne(triggeredAt: ContinuousClock.Instant = .now) async {
        guard await beginCapture() else { return }
        defer { busy = false }
        let cursor = Self.showsCursor(settings.captureCursor, kind: .area)
        let run = await overlay.runAllInOne(mode: settings.allInOneMode, previous: previousArea(), showsCursor: cursor,
                                            triggeredAt: triggeredAt, presentsBeneath: true)
        let seconds = run.timer.rawValue
        switch run.result {
        case .cancelled:
            break
        case .failed(let e):
            handle(e)
        case .window(let id):
            if seconds > 0, !(await countdown(seconds)) { break }
            do {
                let shot = try await windowImage(id, kind: .anyWindow)
                await deliver(shot.image, scale: shot.scale, kind: .anyWindow)
            } catch {
                handle(error)
            }
        case .area(let frozen, let d, let localRect, let end):
            let global = localRect.offsetBy(dx: d.appKitFrame.minX, dy: d.appKitFrame.minY)
            let region = ScreenGeometry.appKitToCG(global, primaryHeight: DisplayInfo.primaryHeight)
            let anchor = CGPoint(x: end.x + d.appKitFrame.minX, y: end.y + d.appKitFrame.minY)
            switch run.mode {
            case .scrolling:
                overlay.hidePanels()
                if seconds > 0, !(await countdown(seconds, on: d)) { break }
                await scroll(region, on: d)
            case .text:
                overlay.hidePanels()
                if seconds > 0 {
                    guard await countdown(seconds, on: d) else { break }
                    do { await recognize(try await capture.captureRect(cgRect: region, display: d, showsCursor: false)) } catch { handle(error) }
                } else {
                    await recognize(frozen)
                }
            case .fullscreen, .area, .window:
                let kind: CaptureKind = run.mode == .fullscreen ? .fullscreen : .area
                if seconds > 0 {
                    // The timer captures the screen as it is when the count runs out, not the frozen one.
                    overlay.hidePanels()
                    guard await countdown(seconds, on: d) else { break }
                    do {
                        let img = kind == .fullscreen ? try await capture.captureDisplay(d, showsCursor: cursor).image
                            : try await capture.captureRect(cgRect: region, display: d, showsCursor: cursor)
                        await deliver(img, scale: d.scale, kind: kind)
                    } catch {
                        handle(error)
                    }
                } else {
                    // As an area capture: the result goes up under the frozen screen, which then leaves in one step.
                    await deliver(frozen, scale: d.scale, kind: kind, anchor: anchor)
                    overlay.hidePanels()
                }
                if kind == .area { settings.lastArea = StoredArea(cgRect: region, displayID: d.id) }
            }
        }
        overlay.hidePanels()   // whatever happened, the frozen screen is gone by now
        // Stored once the result is up: the write posts Settings.didChange.
        if settings.allInOneMode != run.mode { settings.allInOneMode = run.mode }
    }

    /// The last area captured, on its display (if that display is still connected), in its local points.
    func previousArea() -> PreviousArea? {
        guard let last = settings.lastArea, let d = DisplayInfo.all().first(where: { $0.id == last.displayID }) else { return nil }
        let global = ScreenGeometry.cgToAppKit(last.cgRect, primaryHeight: DisplayInfo.primaryHeight)
        return PreviousArea(displayID: d.id, rect: global.offsetBy(dx: -d.appKitFrame.minX, dy: -d.appKitFrame.minY))
    }

    /// The self-timer: counts down on `display` (the pointer's when nil). False when Esc cancelled it.
    func countdown(_ seconds: Int, on display: DisplayInfo? = nil) async -> Bool {
        let screen = display.flatMap { d in NSScreen.screens.first { $0.frame == d.appKitFrame } }
        return await CountdownHUD.run(seconds: seconds, hotkeys: hotkeys, on: screen)
    }

    /// A scrolling capture of `region` (global CG points): Snapline scrolls when it may (Accessibility),
    /// otherwise the user does. Esc cancels, Return finishes.
    private func scroll(_ region: CGRect, on d: DisplayInfo) async {
        let mode: ScrollMode = AccessibilityPrompt.isTrusted ? .auto(.down) : .manual
        // Let the overlay leave the screen before filming starts.
        try? await Task.sleep(for: .milliseconds(150))
        let session = ScrollSession(region: region, display: d, mode: mode, maxHeight: settings.scrollMaxHeight, speed: settings.scrollSpeed)
        let keys = [hotkeys?.registerTemporary(keyCode: 53) { session.cancel() },
                    hotkeys?.registerTemporary(keyCode: 36) { session.finish() }].compactMap { $0 }
        let outcome = await session.run()
        keys.forEach { hotkeys?.unregisterTemporary($0) }
        switch outcome {
        case .image(let img, let scale): await deliver(img, scale: scale, kind: mode == .manual ? .manualScrolling : .scrolling)
        case .cancelled: break
        case .failed(let message): Toast.show(message, kind: .error)
        }
    }

    // MARK: - Window captures with padding

    /// Settings ▸ Capture's window options for the current background.
    var windowFraming: WindowFraming.Options {
        WindowFraming.Options(shadow: settings.windowShadow, padding: CGFloat(settings.windowPadding), trimmed: settings.windowBackground == .trimShadow)
    }

    /// A window capture on a padded canvas (Settings ▸ Capture ▸ Padding): the window without macOS's
    /// shadow, centred with the padding all round over the window background, with a drawn shadow
    /// when the shadow is on. Nil without padding (or for the trimmed background): captured as before.
    func framedWindowImage(_ id: CGWindowID, kind: CaptureKind) async throws(CaptureError) -> CapturedWindow? {
        let options = windowFraming
        guard options.framed else { return nil }
        let shot = try await captureWindow(id, true, Self.showsCursor(settings.captureCursor, kind: kind))
        let solid = RGBA8(hex: settings.windowSolidColor) ?? RGBA8(r: 0xE9, g: 0xE9, b: 0xEB, a: 255)
        let size = WindowFraming.canvasSize(window: CGSize(width: shot.image.width, height: shot.image.height), padding: options.padding,
                                            scale: shot.scale)
        let fill: WindowComposer.Fill? = switch settings.windowBackground {
        case .solid: .solid(solid)
        case .wallpaper: await Self.desktopPicture(fitting: Int(max(size.width, size.height))).map { .image($0) } ?? .solid(solid)
        case .transparent, .trimShadow: nil
        }
        let framed = WindowFraming.compose(window: shot.image, scale: shot.scale, options: options, fill: fill) ?? shot.image
        return CapturedWindow(image: framed, scale: shot.scale)
    }

    /// The desktop picture of the screen with the pointer, scaled to about `side` pixels; nil for
    /// pictures that aren't plain images (dynamic or aerial ones).
    static func desktopPicture(fitting side: Int) async -> CGImage? {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let url = screen.flatMap({ NSWorkspace.shared.desktopImageURL(for: $0) }) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
        }.value
    }
}

/// Keeps the capture service and the overlay in step with Settings ▸ Capture (hide desktop icons,
/// crosshair lines). Updated on each settings change; nothing runs in between.
@MainActor
final class CaptureOptionsSync {
    private static var current: CaptureOptionsSync?
    private var observer: NSObjectProtocol?

    static func start(settings: Settings, capture: CaptureService, overlay: OverlayController) {
        let sync = CaptureOptionsSync()
        apply(settings, capture, overlay)
        sync.observer = NotificationCenter.default.addObserver(forName: Settings.didChange, object: settings, queue: .main) {
            [weak settings, weak overlay] _ in
            MainActor.assumeIsolated {
                guard let settings, let overlay else { return }
                apply(settings, capture, overlay)
            }
        }
        current = sync
    }

    private static func apply(_ settings: Settings, _ capture: CaptureService, _ overlay: OverlayController) {
        capture.options.hidesDesktopIcons = settings.hideDesktopIcons
        overlay.showsCrosshairLines = settings.crosshairLines
    }
}
