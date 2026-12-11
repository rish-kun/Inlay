import AppKit
import ApplicationServices
import Capture
import InlayProtocol
import ScreenCaptureKit

// Windows and screen pixels for the command line, captured without disturbing the user: nothing is
// activated, raised, unhidden or hidden, and Inlay's own windows (cards, toasts, editors) are left
// out of screen captures instead of being taken off the screen.

/// One window as `windows list` reports it. Frames are global points, top-left of the main display,
/// y down (CG space), like every screen coordinate the CLI takes or gives.
struct CLIWindowInfo: Equatable, Sendable {
    enum State: String, Sendable {
        /// On screen, nothing in front of it.
        case visible
        /// On screen, partly or wholly covered by other windows (it still captures whole).
        case occluded
        /// In the Dock (needs Accessibility to tell; otherwise `off_screen`).
        case minimized
        /// Its app is hidden (⌘H).
        case hidden
        /// Not on the current Space's screen: on another Space, or minimized when that can't be told.
        case offScreen = "off_screen"
    }

    var id: CGWindowID
    var app: String
    var bundleID: String?
    var pid: pid_t
    var title: String
    var frame: CGRect
    var display: CGDirectDisplayID?
    var layer: Int
    var onScreen: Bool
    var frontmost: Bool
    var state: State
    /// How much of it shows (0…1); 1 for windows off the screen, whose pixels capture anyway when they can.
    var visibleFraction: Double
    /// Minimized can be told from "on another Space" (it needs Accessibility).
    var minimizedKnown = true

    /// `windows list`'s `minimized`: nil when it can't be told.
    var minimized: Bool? {
        if state == .minimized { return true }
        return onScreen || minimizedKnown ? false : nil
    }

    /// `current` (on this Space's screen) or `other`; nil when it can't be told (minimized, or a hidden app).
    var space: String? {
        switch state {
        case .visible, .occluded: "current"
        case .offScreen: onScreen ? nil : minimizedKnown ? "other" : nil
        case .minimized, .hidden: nil
        }
    }
}

/// What one CGWindowList row says, before the app-level facts are added (pure input for tests).
struct CLIWindowRow: Equatable, Sendable {
    var id: CGWindowID
    var pid: pid_t
    var owner: String
    var title: String
    var frame: CGRect
    var layer: Int
    var alpha: Double
    var onScreen: Bool
}

@MainActor
enum CLIWindowList {
    /// Every window the window server knows, front to back (on-screen ones first).
    static func rows() -> [CLIWindowRow] {
        guard let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return CLIWindowRow(id: id, pid: w[kCGWindowOwnerPID as String] as? pid_t ?? 0,
                                owner: w[kCGWindowOwnerName as String] as? String ?? "",
                                title: w[kCGWindowName as String] as? String ?? "",
                                frame: frame, layer: w[kCGWindowLayer as String] as? Int ?? 0,
                                alpha: w[kCGWindowAlpha as String] as? Double ?? 1,
                                onScreen: w[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }

    /// The windows an agent can capture, front to back: normal windows (layer 0) of regular apps,
    /// or every layer with `allLayers`. Never Inlay's own. Off-screen windows (another Space,
    /// minimized, hidden app) are listed too, with their state, unless they're tiny helpers.
    static func windows(allLayers: Bool, ownPID: pid_t = getpid()) -> [CLIWindowInfo] {
        let rows = rows()
        var apps: [pid_t: NSRunningApplication?] = [:]
        func app(_ pid: pid_t) -> NSRunningApplication? {
            if let a = apps[pid] { return a }
            let a = NSRunningApplication(processIdentifier: pid)
            apps[pid] = a
            return a
        }
        let displays = DisplayInfo.all()
        var minimized = MinimizedLookup()
        var out: [CLIWindowInfo] = []
        var frontmostTaken = false
        for (i, row) in rows.enumerated() {
            guard row.pid != ownPID, row.alpha > 0, row.frame.width >= 2, row.frame.height >= 2 else { continue }
            guard allLayers || row.layer == 0 else { continue }
            let running = app(row.pid)
            if !row.onScreen {
                // Off-screen rows are full of helper windows: keep regular apps' real-sized ones.
                guard running?.activationPolicy == .regular, row.frame.width >= 40, row.frame.height >= 40 else { continue }
            }
            let state: CLIWindowInfo.State
            var fraction = 1.0
            let shownOn = display(containing: row.frame, in: displays)
            if running?.isHidden == true {
                state = .hidden
            } else if row.onScreen, shownOn == nil {
                // "On screen" to the window server, but outside every display.
                state = .offScreen
                fraction = 0
            } else if row.onScreen {
                let above = rows[..<i].filter { $0.onScreen && $0.alpha > 0 && $0.layer >= 0 && $0.pid != ownPID }.map(\.frame)
                fraction = visibleFraction(of: row.frame, under: above)
                state = fraction >= 0.999 ? .visible : .occluded
            } else {
                state = minimized.isMinimized(row) ? .minimized : .offScreen
            }
            let frontmost = !frontmostTaken && row.onScreen && row.layer == 0 && state != .hidden
            if frontmost { frontmostTaken = true }
            out.append(CLIWindowInfo(id: row.id, app: running?.localizedName ?? row.owner, bundleID: running?.bundleIdentifier, pid: row.pid,
                                     title: row.title, frame: row.frame, display: shownOn?.id,
                                     layer: row.layer, onScreen: row.onScreen, frontmost: frontmost, state: state,
                                     visibleFraction: fraction, minimizedKnown: minimized.trusted))
        }
        return out
    }

    /// `--app` (name or bundle id contains, case-insensitive) and `--title` (contains).
    nonisolated static func filter(_ windows: [CLIWindowInfo], app: String?, title: String?) -> [CLIWindowInfo] {
        windows.filter { w in
            if let app, !app.isEmpty,
               !(w.app.localizedCaseInsensitiveContains(app) || (w.bundleID?.localizedCaseInsensitiveContains(app) ?? false)) { return false }
            if let title, !title.isEmpty, !w.title.localizedCaseInsensitiveContains(title) { return false }
            return true
        }
    }

    /// The share of `frame` not covered by `above`, sampled on a 32×32 grid (good to about 0.1 %).
    nonisolated static func visibleFraction(of frame: CGRect, under above: [CGRect]) -> Double {
        let covers = above.filter { $0.intersects(frame) }
        guard !covers.isEmpty, frame.width > 0, frame.height > 0 else { return 1 }
        let n = 32
        var shown = 0
        for yi in 0..<n {
            for xi in 0..<n {
                let p = CGPoint(x: frame.minX + (CGFloat(xi) + 0.5) * frame.width / CGFloat(n),
                                y: frame.minY + (CGFloat(yi) + 0.5) * frame.height / CGFloat(n))
                if !covers.contains(where: { $0.contains(p) }) { shown += 1 }
            }
        }
        return Double(shown) / Double(n * n)
    }

    /// The display holding the centre of `frame` (CG points), else the one it overlaps most.
    static func display(containing frame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if let d = displays.first(where: { $0.cgBounds.contains(centre) }) { return d }
        return displays.max { a, b in
            let ia = a.cgBounds.intersection(frame), ib = b.cgBounds.intersection(frame)
            return (ia.isNull ? 0 : ia.width * ia.height) < (ib.isNull ? 0 : ib.width * ib.height)
        }.flatMap { d in d.cgBounds.intersects(frame) ? d : nil }
    }

    /// Tells minimized windows from ones on another Space, through Accessibility (read-only: the
    /// app isn't activated). Without Accessibility nothing is minimized and they're `off_screen`.
    private struct MinimizedLookup {
        private var byPID: [pid_t: [(title: String, size: CGSize)]] = [:]
        let trusted = AXIsProcessTrusted()

        mutating func isMinimized(_ row: CLIWindowRow) -> Bool {
            guard trusted else { return false }
            if byPID[row.pid] == nil { byPID[row.pid] = Self.minimizedWindows(of: row.pid) }
            return byPID[row.pid]!.contains { $0.title == row.title && abs($0.size.width - row.frame.width) < 2
                && abs($0.size.height - row.frame.height) < 2 }
        }

        private static func minimizedWindows(of pid: pid_t) -> [(title: String, size: CGSize)] {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { return [] }
            return windows.compactMap { w in
                var m: CFTypeRef?, t: CFTypeRef?, s: CFTypeRef?
                guard AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &m) == .success, (m as? Bool) == true else { return nil }
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
                AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s)
                var size = CGSize.zero
                if let s, CFGetTypeID(s) == AXValueGetTypeID() { AXValueGetValue(s as! AXValue, .cgSize, &size) }
                return ((t as? String) ?? "", size)
            }
        }
    }

    /// The window as JSON for `windows list` and capture results.
    nonisolated static func json(_ w: CLIWindowInfo) -> [(String, JSON)] {
        [("id", JSON(Int(w.id))), ("app", .string(w.app)), ("bundle_id", w.bundleID.map { .string($0) } ?? .null),
         ("pid", JSON(Int(w.pid))), ("title", .string(w.title)), ("frame", CLIGeometry.json(w.frame)),
         ("display", w.display.map { JSON(Int($0)) } ?? .null), ("layer", JSON(w.layer)), ("frontmost", .bool(w.frontmost)),
         ("on_screen", .bool(w.onScreen)), ("occluded", .bool(w.state == .occluded)),
         ("minimized", w.minimized.map { .bool($0) } ?? .null), ("space", w.space.map { .string($0) } ?? .null),
         ("hidden", .bool(w.state == .hidden)), ("state", .string(w.state.rawValue)),
         ("visible_fraction", .number((w.visibleFraction * 1000).rounded() / 1000))]
    }
}

/// Rects and points on the wire: `[x,y,w,h]` in points.
enum CLIGeometry {
    static func json(_ r: CGRect) -> JSON {
        .array([r.minX, r.minY, r.width, r.height].map { .number(clean($0)) })
    }

    /// Whole numbers stay whole; the rest keep three decimals.
    static func clean(_ v: CGFloat) -> Double { (Double(v) * 1000).rounded() / 1000 }
}

// MARK: - Pixels, captured in the background

/// ScreenCaptureKit calls for the command line. Seams, so tests stand in for the screen.
@MainActor
enum CLIScreenCapture {
    /// A window's own pixels, whatever covers it: ScreenCaptureKit's desktop-independent window
    /// filter. It looks among every window, not just on-screen ones, so windows on other Spaces
    /// and of hidden apps are found too; nothing is activated or raised.
    static var window: @MainActor (_ id: CGWindowID, _ ignoreShadow: Bool, _ cursor: Bool) async throws(CaptureError) -> CapturedWindow = {
        id, ignoreShadow, cursor throws(CaptureError) in try await captureWindow(id, ignoreShadow: ignoreShadow, cursor: cursor)
    }

    /// `rect` (global CG points, within `display`) as on screen, without Inlay's own windows (so
    /// cards, toasts and editors stay where they are and never show in it) and, with
    /// `hideDesktopIcons`, without Finder's desktop icons.
    static var region: @MainActor (_ rect: CGRect, _ display: DisplayInfo, _ cursor: Bool, _ hideDesktopIcons: Bool) async throws(CaptureError) -> CGImage = {
        rect, display, cursor, hideIcons throws(CaptureError) in try await captureRegion(rect, display: display, cursor: cursor, hideDesktopIcons: hideIcons)
    }

    /// A fake screen for one task's work only (tests): unlike swapping `region`, tests running
    /// side by side can't replace each other's.
    @TaskLocal static var taskRegion: (@MainActor @Sendable (_ rect: CGRect, _ display: DisplayInfo) -> CGImage)?

    private static func screenshot(_ filter: SCContentFilter, _ config: SCScreenshotConfiguration) async throws -> SCScreenshotOutput {
        try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
    }

    static func captureWindow(_ id: CGWindowID, ignoreShadow: Bool, cursor: Bool) async throws(CaptureError) -> CapturedWindow {
        let window: SCWindow
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let w = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
            window = w
        } catch let e as CaptureError {
            throw e
        } catch {
            throw CaptureService.mapError(error)
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCScreenshotConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.ignoreShadows = ignoreShadow
        config.showsCursor = cursor
        config.dynamicRange = .sdr
        config.displayIntent = .canonical
        guard config.width > 0, config.height > 0 else { throw CaptureError.failed("The window has no size.") }
        do {
            let output = try await screenshot(filter, config)
            guard let image = output.sdrImage else { throw CaptureError.failed("no image") }
            return CapturedWindow(image: image, scale: scale)
        } catch let e as CaptureError {
            throw e
        } catch {
            throw CaptureService.mapError(error)
        }
    }

    static func captureRegion(_ rect: CGRect, display: DisplayInfo, cursor: Bool, hideDesktopIcons hideIcons: Bool) async throws(CaptureError) -> CGImage {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
                throw CaptureError.failed("The display is no longer connected.")
            }
            let own = getpid()
            let excluded = content.windows.filter { w in
                w.owningApplication?.processID == own
                    || (hideIcons && CaptureService.isDesktopIconWindow(bundleID: w.owningApplication?.bundleIdentifier, layer: w.windowLayer))
            }
            let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)
            let config = SCScreenshotConfiguration()
            let origin = display.cgBounds.origin
            config.sourceRect = rect.offsetBy(dx: -origin.x, dy: -origin.y)
            config.width = Int((rect.width * display.scale).rounded())
            config.height = Int((rect.height * display.scale).rounded())
            config.showsCursor = cursor
            config.dynamicRange = .sdr
            config.displayIntent = .canonical
            let output = try await screenshot(filter, config)
            guard let image = output.sdrImage else { throw CaptureError.failed("no image") }
            return image
        } catch let e as CaptureError {
            throw e
        } catch {
            throw CaptureService.mapError(error)
        }
    }
}
