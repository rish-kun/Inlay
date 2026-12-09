import AppKit
import Capture
import CoreMedia
import Imaging
import ScreenCaptureKit
import VideoToolbox
import os

public enum ScrollMode: Sendable, Equatable {
    /// Inlay scrolls the page (needs Accessibility to post scroll events).
    case auto(ScrollDirection)
    /// The user scrolls; Inlay follows.
    case manual
}

public enum ScrollOutcome {
    case image(CGImage, scale: CGFloat)
    case cancelled
    case failed(String)
}

/// One scrolling capture: a stream of the selected region, matched frame by frame and
/// stitched. Frames are reduced to luma profiles as they arrive; only frames that add rows
/// are copied, and only their new rows are kept.
@MainActor
public final class ScrollSession {
    /// `region` is in global CoreGraphics points (top-left origin).
    public let region: CGRect
    public let display: DisplayInfo
    public let mode: ScrollMode
    public let maxHeight: Int
    /// 0…3: the auto-scroll step, as a share of the region's height.
    public let speed: Int
    /// Called with the stitched height (pixels) as it grows.
    public var onProgress: ((Int) -> Void)?

    private var stopRequested: StopRequest?
    private enum StopRequest { case finish, cancel }
    private var frames: FrameStream?
    private var hud: ScrollHUD?
    private let log = Logger(subsystem: "dev.snapline.Snapline", category: "scroll")

    public init(region: CGRect, display: DisplayInfo, mode: ScrollMode, maxHeight: Int, speed: Int) {
        self.region = region
        self.display = display
        self.mode = mode
        self.maxHeight = maxHeight
        self.speed = min(max(speed, 0), 3)
    }

    /// Ends the capture and keeps what's been stitched (Return, or Done).
    public func finish() { if stopRequested == nil { stopRequested = .finish } }
    /// Ends the capture and throws it away (Esc, or Cancel).
    public func cancel() { stopRequested = .cancel }

    /// Shows the HUD and its region frame; true by default (the self-test can skip it).
    public var showsHUD = true
    /// Leaves every window of this app out of the frames (editors, cards, pins, toasts, including
    /// ones that open mid-capture), as the command line's other captures do. Off: only the HUD.
    public var excludesOwnWindows = false

    public func run() async -> ScrollOutcome {
        if showsHUD {
            let hud = ScrollHUD(region: ScreenGeometry.cgToAppKit(region, primaryHeight: DisplayInfo.primaryHeight),
                                manual: mode == .manual, onDone: { [weak self] in self?.finish() }, onCancel: { [weak self] in self?.cancel() })
            self.hud = hud
        }
        defer { hud?.close(); hud = nil }
        let stream: FrameStream
        do {
            stream = try await FrameStream.start(region: region, display: display, excluding: hud?.windowNumbers ?? [],
                                                 excludingOwnApp: excludesOwnWindows)
        } catch {
            log.error("scroll stream failed: \(String(describing: error), privacy: .public)")
            return .failed("Couldn't start the scrolling capture")
        }
        frames = stream
        let result = await capture(stream)
        await stream.stop()
        frames = nil
        return result
    }

    private func capture(_ stream: FrameStream) async -> ScrollOutcome {

        guard let first = await stream.settledFrame(after: 0, timeout: .seconds(2)), let firstImage = first.copyImage() else {
            return .failed("The selected area didn't show up")
        }
        let direction: ScrollDirection = if case .auto(let d) = mode { d } else { .down }
        let stitcher = Stitcher(first: firstImage, direction: direction)
        var progress = ScrollProgress(mode: mode == .manual ? .manual : .auto, maxHeight: maxHeight)
        var previous = first
        var lastSeen = first.number
        report(stitcher, newest: firstImage)

        if case .auto = mode { warpCursorToRegion() }
        var stepPoints = region.height * [0.3, 0.45, 0.6, 0.75][speed]

        loop: while stopRequested == nil {
            switch mode {
            case .auto(let d):
                let sent = stream.frameCount
                postScroll(points: d == .down ? -stepPoints : stepPoints)
                let frame = await stream.settledFrame(after: sent, timeout: .milliseconds(700))
                // No new frame at all: the page didn't move.
                let match = frame.map { ScrollMatcher.match(previous: previous.profile, current: $0.profile, direction: d,
                                                            expected: Int(stepPoints * display.scale)) }
                    ?? ScrollMatch(shift: 0, stickyTop: 0, stickyBottom: 0, error: 0)
                if let match, match.shift > 0, let frame, let image = frame.copyImage(), stitcher.append(image, match: match) {
                    previous = frame
                    report(stitcher, newest: image)
                } else if match == nil {
                    // Lost track (the step overshot, or the page jumped): undo the step, so the
                    // page is back at the last matched frame, and continue with half steps.
                    let back = stream.frameCount
                    postScroll(points: d == .down ? stepPoints : -stepPoints)
                    _ = await stream.settledFrame(after: back, timeout: .milliseconds(500))
                    stepPoints = max(stepPoints / 2, region.height * 0.15)
                }
                if case .stop = progress.record(match, height: stitcher.height) { break loop }
            case .manual:
                // Every new frame, not just settled ones: a fast scroll between two settled
                // frames could jump more than a screen and lose track for good.
                guard let frame = await stream.nextFrame(after: lastSeen, timeout: .milliseconds(400)) else { continue }
                lastSeen = frame.number
                // Only movement past the furthest point counts; scrolling back is ignored.
                let match = ScrollMatcher.match(previous: previous.profile, current: frame.profile, direction: .down)
                if let match, match.shift > 0, let image = frame.copyImage(), stitcher.append(image, match: match) {
                    previous = frame
                    report(stitcher, newest: image)
                }
                if case .stop = progress.record(match, height: stitcher.height) { break loop }
            }
        }
        if stopRequested == .cancel { return .cancelled }
        guard let image = stitcher.composite(maxHeight: maxHeight) else { return .failed("Couldn't build the image") }
        return .image(image, scale: display.scale)
    }

    private func report(_ stitcher: Stitcher, newest: CGImage) {
        onProgress?(stitcher.height)
        hud?.update(height: stitcher.height, strip: newest, direction: stitcher.direction)
    }

    private var regionCenter: CGPoint { CGPoint(x: region.midX, y: region.midY) }

    /// Scroll events go to the window under the pointer, so put it over the region.
    private func warpCursorToRegion() {
        CGWarpMouseCursorPosition(regionCenter)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Pixel-unit wheel events in a few chunks (some apps clamp a single big delta).
    /// Positive scrolls up (content moves down). Needs Accessibility.
    private func postScroll(points: CGFloat) {
        let chunks = 4
        let each = Int32((points / CGFloat(chunks)).rounded())
        for _ in 0..<chunks {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: each, wheel2: 0, wheel3: 0) else { continue }
            e.location = regionCenter
            e.post(tap: .cgSessionEventTap)
        }
    }
}

/// A captured frame. Its luma profile is computed on first use: the stream delivers ~30
/// frames a second while scrolling, but only settled ones are ever examined (computing every
/// one on the capture thread churned ~20 MB of malloc pages that stayed dirty).
final class Frame: @unchecked Sendable {
    let number: Int
    private let buffer: CVPixelBuffer
    private var cachedProfile: LumaProfile?

    init(number: Int, buffer: CVPixelBuffer) {
        self.number = number
        self.buffer = buffer
    }

    /// Main actor only (the session's loop).
    var profile: LumaProfile {
        if let cachedProfile { return cachedProfile }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let p = LumaProfile(bgra: CVPixelBufferGetBaseAddress(buffer)!, width: CVPixelBufferGetWidth(buffer),
                            height: CVPixelBufferGetHeight(buffer), bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        cachedProfile = p
        return p
    }

    /// The frame as an image with its own memory (the stream's buffers are recycled).
    func copyImage() -> CGImage? {
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image.flatMap { ImageCopy.region($0, pixelRect: CGRect(x: 0, y: 0, width: $0.width, height: $0.height)) }
    }
}

/// The region's SCStream. Keeps only the newest frame; reports when the picture settles.
final class FrameStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let stream: SCStream
    private let queue = DispatchQueue(label: "dev.snapline.scroll-frames", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private struct State {
        var latest: Frame?
        var count = 0
        var lastFrameTime = ContinuousClock.now
        var idleSinceLatest = false
    }

    private init(stream: SCStream) {
        self.stream = stream
    }

    var frameCount: Int { state.withLock { $0.count } }

    /// `excluding`: window numbers to leave out of the frames (the HUD). `excludingOwnApp`: every
    /// window of this process, now and later.
    static func start(region: CGRect, display: DisplayInfo, excluding: [Int], excludingOwnApp: Bool = false) async throws -> FrameStream {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
            throw CaptureError.failed("display not found")
        }
        let filter: SCContentFilter
        if excludingOwnApp, let me = content.applications.first(where: { $0.processID == getpid() }) {
            // By application, so windows that appear mid-capture (a toast, a card) stay out too.
            filter = SCContentFilter(display: scDisplay, excludingApplications: [me], exceptingWindows: [])
        } else {
            // Never film our own HUD.
            let own = content.windows.filter { excluding.contains(Int($0.windowID)) || (excludingOwnApp && $0.owningApplication?.processID == getpid()) }
            filter = SCContentFilter(display: scDisplay, excludingWindows: own)
        }
        let config = SCStreamConfiguration()
        let local = region.offsetBy(dx: -display.cgBounds.minX, dy: -display.cgBounds.minY)
        config.sourceRect = local
        config.width = Int((region.width * display.scale).rounded())
        config.height = Int((region.height * display.scale).rounded())
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // 10 fps is plenty to see the page settle, and a third of the per-frame churn.
        config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        config.queueDepth = 4
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let me = FrameStream(stream: stream)
        try stream.addStreamOutput(me, type: .screen, sampleHandlerQueue: me.queue)
        try await stream.startCapture()
        return me
    }

    /// Stops filming and breaks the stream ↔ output retain cycle, so the stream and its
    /// pool of frame buffers (≈4 frames) are freed.
    func stop() async {
        try? await stream.stopCapture()
        try? stream.removeStreamOutput(self, type: .screen)
        state.withLock { $0.latest = nil }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .idle {
            // Nothing changed on screen since the last frame: it has settled.
            state.withLock { $0.idleSinceLatest = true }
            return
        }
        guard status == .complete, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        // Number the frame first, then publish it (Frame is a Sendable box for the buffer).
        let number = state.withLock { s -> Int in s.count += 1; return s.count }
        let frame = Frame(number: number, buffer: buffer)
        state.withLock {
            $0.latest = frame
            $0.lastFrameTime = .now
            $0.idleSinceLatest = false
        }
    }

    /// The newest frame numbered above `after`, as soon as there is one.
    func nextFrame(after: Int, timeout: Duration) async -> Frame? {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            if let f = state.withLock({ s in s.latest.flatMap { $0.number > after ? $0 : nil } }) { return f }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return nil
    }

    /// The newest frame numbered above `after`, once the screen has been still for 250 ms
    /// (or an idle frame says so). Nil if none arrives within `timeout`.
    func settledFrame(after: Int, timeout: Duration) async -> Frame? {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout + .milliseconds(250) {
            let (frame, settled) = state.withLock { s -> (Frame?, Bool) in
                guard let f = s.latest, f.number > after else { return (nil, false) }
                return (f, s.idleSinceLatest || ContinuousClock.now - s.lastFrameTime >= .milliseconds(250))
            }
            if let frame, settled { return frame }
            if frame == nil, ContinuousClock.now - start >= timeout { return nil }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return state.withLock { s in s.latest.flatMap { $0.number > after ? $0 : nil } }
    }
}
