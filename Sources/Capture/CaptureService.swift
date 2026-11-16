import CoreGraphics
import Foundation
import Imaging
import ScreenCaptureKit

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

        var image = try await screenshot(rect: d.cgBounds, config: config)
        if Self.isLikelyUnpainted(image) {
            // A partly painted frame can come back right after wake; a black screen is legitimate, so retry once only.
            image = try await screenshot(rect: d.cgBounds, config: config)
        }
        return CapturedImage(image: image, display: d)
    }

    /// Captures every display in `displays` at once and yields each as it lands. One after another,
    /// a second display waited for the first's whole capture (about 30 ms) before its own began.
    nonisolated public func captureEach(_ displays: [DisplayInfo], showsCursor: Bool) -> AsyncStream<CapturedImage> {
        AsyncStream { out in
            let work = Task {
                await withTaskGroup(of: CapturedImage?.self) { group in
                    for d in displays { group.addTask { try? await self.captureDisplay(d, showsCursor: showsCursor) } }
                    for await cap in group { if let cap { out.yield(cap) } }
                }
                out.finish()
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    /// `cgRect` is in global CoreGraphics points.
    public func captureRect(cgRect: CGRect, display: DisplayInfo, showsCursor: Bool) async throws(CaptureError) -> CGImage {
        let config = SCScreenshotConfiguration()
        config.width = Int((cgRect.width * display.scale).rounded())
        config.height = Int((cgRect.height * display.scale).rounded())
        config.showsCursor = showsCursor
        config.dynamicRange = .sdr
        config.displayIntent = .canonical
        return try await screenshot(rect: cgRect, config: config)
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
