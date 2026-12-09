import CoreGraphics
import Foundation
import Imaging
import os
import ScreenCaptureKit

/// Capture settings the app changes while captures may be running on the service's actor.
public final class CaptureOptions: Sendable {
    private let hideIcons = OSAllocatedUnfairLock(initialState: false)
    public init() {}

    /// Leave Finder's desktop icons out of display and area captures (and the frozen overlay).
    public var hidesDesktopIcons: Bool {
        get { hideIcons.withLock { $0 } }
        set { hideIcons.withLock { $0 = newValue } }
    }
}

/// A captured display image plus the display it came from.
public struct CapturedImage: @unchecked Sendable {
    public let image: CGImage
    public let display: DisplayInfo
    public init(image: CGImage, display: DisplayInfo) {
        self.image = image
        self.display = display
    }
}

/// A window capture plus the pixels-per-point ScreenCaptureKit rendered it at: the scale of the
/// display the window is on, which need not be the one under the pointer.
public struct CapturedWindow: @unchecked Sendable {
    public let image: CGImage
    public let scale: CGFloat
    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }
}

/// Screenshots via the macOS 26 `SCScreenshotManager.captureScreenshot` API only.
public actor CaptureService {
    public nonisolated let options = CaptureOptions()
    private var content: SCShareableContent?
    private var fetchedAt: Date?
    private static let contentTTL: TimeInterval = 2

    public init() {}

    public func captureDisplay(_ d: DisplayInfo, showsCursor: Bool) async throws(CaptureError) -> CapturedImage {
        let config = SCScreenshotConfiguration()
        config.width = Int((d.appKitFrame.width * d.scale).rounded())
        config.height = Int((d.appKitFrame.height * d.scale).rounded())
        config.showsCursor = showsCursor
        config.dynamicRange = .sdr
        config.displayIntent = .canonical

        let filter = options.hidesDesktopIcons ? await desktopIconsFilter(display: d.id) : nil
        func shoot() async throws(CaptureError) -> CGImage {
            if let filter { return try await screenshot(filter: filter, config: config) }
            return try await screenshot(rect: d.cgBounds, config: config)
        }
        var image = try await shoot()
        if Self.isLikelyUnpainted(image) {
            // A partly painted frame can come back right after wake; a black screen is legitimate, so retry once only.
            image = try await shoot()
        }
        return CapturedImage(image: image, display: d)
    }

    /// `cgRect` is in global CoreGraphics points.
    public func captureRect(cgRect: CGRect, display: DisplayInfo, showsCursor: Bool) async throws(CaptureError) -> CGImage {
        let config = SCScreenshotConfiguration()
        config.width = Int((cgRect.width * display.scale).rounded())
        config.height = Int((cgRect.height * display.scale).rounded())
        config.showsCursor = showsCursor
        config.dynamicRange = .sdr
        config.displayIntent = .canonical
        if options.hidesDesktopIcons, let filter = await desktopIconsFilter(display: display.id) {
            // The display's filter takes the region in its own points, from its top left.
            let origin = display.cgBounds.origin
            config.sourceRect = cgRect.offsetBy(dx: -origin.x, dy: -origin.y)
            return try await screenshot(filter: filter, config: config)
        }
        return try await screenshot(rect: cgRect, config: config)
    }

    /// The display without Finder's desktop icons: Finder's windows below the normal level are the
    /// desktop's icons (its browser windows sit at the normal level and stay). The wallpaper shows
    /// where they were, exactly as it is (dynamic and aerial ones too); nothing changes on screen and
    /// Finder is never restarted. Nil when there are no such windows, or the list can't be had: the
    /// plain capture is used then.
    private func desktopIconsFilter(display id: CGDirectDisplayID) async -> SCContentFilter? {
        guard let content = try? await shareableContent(),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let icons = content.windows.filter(Self.isDesktopIconWindow)
        guard !icons.isEmpty else { return nil }
        return SCContentFilter(display: display, excludingWindows: icons)
    }

    nonisolated static func isDesktopIconWindow(_ w: SCWindow) -> Bool {
        isDesktopIconWindow(bundleID: w.owningApplication?.bundleIdentifier, layer: w.windowLayer)
    }

    /// Finder's windows under the normal window level: its desktop, which holds the icons.
    nonisolated public static func isDesktopIconWindow(bundleID: String?, layer: Int) -> Bool {
        bundleID == "com.apple.finder" && layer < 0
    }

    private func screenshot(filter: SCContentFilter, config: SCScreenshotConfiguration) async throws(CaptureError) -> CGImage {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("capture start (no desktop icons) \(config.width)x\(config.height)")
        defer { FlowTrace.mark("capture end") }
        #endif
        do {
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            guard let image = output.sdrImage else { throw CaptureError.failed("no image") }
            return image
        } catch let e as CaptureError {
            throw e
        } catch {
            throw Self.mapError(error)
        }
    }

    public func captureWindow(id: CGWindowID, ignoreShadow: Bool, showsCursor: Bool) async throws(CaptureError) -> CGImage {
        try await captureWindowScaled(id: id, ignoreShadow: ignoreShadow, showsCursor: showsCursor).image
    }

    /// `captureWindow` with the scale the image was rendered at, for anything that sizes or saves it.
    public func captureWindowScaled(id: CGWindowID, ignoreShadow: Bool, showsCursor: Bool) async throws(CaptureError) -> CapturedWindow {
        let window: SCWindow
        do {
            // Always fresh: a cached list would carry stale frames for a window that was just resized.
            let content = try await shareableContent(forceRefresh: true)
            guard let w = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
            window = w
        } catch let e as CaptureError {
            throw e
        } catch {
            throw Self.mapError(error)
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCScreenshotConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.ignoreShadows = ignoreShadow
        config.showsCursor = showsCursor
        config.dynamicRange = .sdr
        config.displayIntent = .canonical
        do {
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            guard let image = output.sdrImage else { throw CaptureError.failed("no image") }
            return CapturedWindow(image: image, scale: scale)
        } catch let e as CaptureError {
            throw e
        } catch {
            throw Self.mapError(error)
        }
    }

    /// The first ScreenCaptureKit call in a process takes hundreds of ms. A 1×1 pt
    /// capture at launch (and after wake) moves that cost off the hotkey path.
    public func warmUp() async {
        let config = SCScreenshotConfiguration()
        config.width = 1
        config.height = 1
        config.dynamicRange = .sdr
        _ = try? await SCScreenshotManager.captureScreenshot(rect: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
    }

    /// Warms the window list so a window capture right after the hotkey doesn't wait for it.
    public func prefetchShareableContent() async {
        _ = try? await shareableContent()
    }

    private func shareableContent(forceRefresh: Bool = false) async throws -> SCShareableContent {
        if !forceRefresh, let content, Self.isFresh(fetchedAt: fetchedAt, now: .now, ttl: Self.contentTTL) { return content }
        let fresh = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        content = fresh
        fetchedAt = .now
        return fresh
    }

    private func screenshot(rect: CGRect, config: SCScreenshotConfiguration) async throws(CaptureError) -> CGImage {
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("capture start \(config.width)x\(config.height)")
        defer { FlowTrace.mark("capture end") }
        #endif
        do {
            let output = try await SCScreenshotManager.captureScreenshot(rect: rect, configuration: config)
            guard let image = output.sdrImage else { throw CaptureError.failed("no image") }
            return image
        } catch let e as CaptureError {
            throw e
        } catch {
            throw Self.mapError(error)
        }
    }

    // MARK: - Pure helpers

    nonisolated public static func mapError(_ e: Error) -> CaptureError {
        let ns = e as NSError
        if ns.domain == SCStreamErrorDomain, ns.code == SCStreamError.userDeclined.rawValue { return .permissionDenied }
        if !CGPreflightScreenCaptureAccess() { return .permissionDenied }
        return .failed(ns.localizedDescription)
    }

    /// True when the four corners and the centre are all transparent, or all exactly black.
    nonisolated public static func isLikelyUnpainted(_ img: CGImage) -> Bool {
        let w = CGFloat(img.width - 1), h = CGFloat(img.height - 1)
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h),
                      CGPoint(x: (w / 2).rounded(), y: (h / 2).rounded())]
        let samples = points.compactMap { PixelReader.color(img, at: $0) }
        guard samples.count == points.count else { return true }
        return samples.allSatisfy { $0.a == 0 } || samples.allSatisfy { $0.r == 0 && $0.g == 0 && $0.b == 0 }
    }

    nonisolated public static func isFresh(fetchedAt: Date?, now: Date, ttl: TimeInterval) -> Bool {
        guard let fetchedAt else { return false }
        return now.timeIntervalSince(fetchedAt) < ttl
    }
}
