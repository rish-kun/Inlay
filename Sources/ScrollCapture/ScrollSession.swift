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
    /// Why the capture stopped by itself (nil: the user finished or cancelled it).
    public private(set) var stopReason: ScrollProgress.StopReason?
    /// Shown in the HUD in place of the usual hint.
    public var note: String?
    /// Set when the capture fell back to manual scrolling for want of Accessibility: the HUD says
    /// so, with a button that opens the setting.
    public var accessibilityHelp: ScrollAccessibilityHelp?
    /// Scrolls the page instead of posting wheel events: no Accessibility, and the pointer stays
    /// put (the self-test drives its own window this way). Positive scrolls up.
    public var scrollDriver: (@MainActor (CGFloat) -> Void)?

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
                                manual: mode == .manual, status: note ?? (mode == .manual ? "Scroll the page, then click Done" : Self.autoStatus),
                                help: accessibilityHelp, onDone: { [weak self] in self?.finish() }, onCancel: { [weak self] in self?.cancel() })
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
        var progress = ScrollProgress(mode: .manual, maxHeight: maxHeight)
        var pacer = AutoScrollPacer(regionHeight: region.height, speed: speed, maxHeight: maxHeight)
        var previous = first
        var lastSeen = first.number
        report(stitcher, newest: firstImage)

        if case .auto = mode { takePointer() }
        defer { if case .auto = mode { returnPointer() } }
        var heldSince: ContinuousClock.Instant?
        var catchUp: CGFloat = 0
        /// A rollback waiting to be sent (through the same checks as every step).
        var pendingUndo: CGFloat?
        /// The newest frame looked at, so a wait only looks at frames newer than it.
        var seen = first.number
        /// The grace before the next step has been given.
        var graced = false

        loop: while stopRequested == nil {
            switch mode {
            case .auto(let d):
                // Nothing is sent while the pointer is away from the area (on its way to Stop, say) or
                // the window under it isn't the captured one: wheel events would reach another window.
                // Without a HUD (the command line) nobody sees it waiting: it keeps what it has after a while.
                if let hold = scrollHold() {
                    guard hold != .stopped else { break loop }
                    let since = heldSince ?? .now
                    if heldSince == nil { heldSince = since }
                    hud?.setStatus(hold == .pointerAway ? Self.pointerAwayStatus : Self.targetChangedStatus)
                    if hud == nil, ContinuousClock.now - since > .seconds(10) {
                        stopReason = hold == .pointerAway ? .pointerAway : .targetGone
                        break loop
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                    continue
                }
                if heldSince != nil { heldSince = nil; hud?.setStatus(Self.autoStatus) }
                let expected = Int(pacer.step * display.scale)
                // Near the expected shift first (cheaper, and never fooled by a repeating page); then
                // any shift, for a page that moved less (its end) or more than it was asked to.
                func matchAhead(_ f: Frame) -> ScrollMatch? {
                    ScrollMatcher.match(previous: previous.profile, current: f.profile, direction: d, expected: expected)
                        ?? ScrollMatcher.match(previous: previous.profile, current: f.profile, direction: d)
                }
                /// Stitches `f` if it shows the page moved on from the last stitched frame.
                func examine(_ f: Frame) -> AutoScrollPacer.Outcome {
                    seen = max(seen, f.number)
                    guard let match = matchAhead(f) else { return .lost }
                    guard match.shift > 0 else { return .still }
                    guard let image = f.copyImage(), stitcher.append(image, match: match) else { return .lost }
                    previous = f
                    report(stitcher, newest: image)
                    return .moved(error: match.error)
                }

                if let undo = pendingUndo {
                    // Lost track (the step overshot, or the page jumped): undo the step, so the page is
                    // back near the last matched frame. If that left it behind the frame (the step hadn't
                    // moved it all the way), the next step makes up the difference.
                    let back = stream.frameCount
                    guard dispatch(by: undo) == nil else { continue }
                    pendingUndo = nil
                    if let f = await stream.settledFrame(after: back, timeout: .milliseconds(500)) {
                        seen = max(seen, f.number)
                        if let behind = ScrollMatcher.match(previous: previous.profile, current: f.profile, direction: d == .down ? .up : .down),
                           behind.shift > 0 {
                            catchUp = CGFloat(behind.shift) / display.scale
                        }
                    }
                    continue
                }

                let grace = pacer.graceBeforeStep
                if grace > .zero, !graced {
                    graced = true
                    // After steps that showed nothing new: time for the page to load more, watching it
                    // (content may appear in view). Then the next step probes for what loaded below.
                    let deadline = ContinuousClock.now + grace
                    var moved: AutoScrollPacer.Outcome?
                    while stopRequested == nil, case let left = deadline - .now, left > .zero,
                          let f = await stream.settledFrame(after: seen, timeout: left) {
                        let o = examine(f)
                        if case .moved = o { moved = o; break }
                    }
                    if let moved, case .stop(let reason) = pacer.record(moved, height: stitcher.height) {
                        stopReason = reason
                        break loop
                    }
                    if moved == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: deadline - .now) }
                    continue   // the checks again before the probe: the wait gave Stop and the pointer time
                }

                // A step makes up any distance an undo left the page behind the last stitched frame.
                let points = pacer.step + catchUp
                let sent = stream.frameCount
                guard dispatch(by: d == .down ? -points : points) == nil else { continue }
                catchUp = 0
                graced = false
                var outcome = AutoScrollPacer.Outcome.still   // no new frame at all: the page didn't move
                if let frame = await stream.settledFrame(after: sent, timeout: pacer.settleTimeout) {
                    outcome = examine(frame)
                    if outcome == .lost, let later = await stream.settledFrame(after: frame.number, timeout: .milliseconds(400)) {
                        // Still changing (a redraw, content arriving): judged again once it has settled.
                        outcome = examine(later)
                    }
                }
                switch pacer.record(outcome, height: stitcher.height) {
                case .scroll: break
                case .undoAndRetry: pendingUndo = d == .down ? points : -points
                case .stop(let reason):
                    stopReason = reason
                    break loop
                }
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
                if case .stop(let reason) = progress.record(match, height: stitcher.height) {
                    stopReason = reason
                    break loop
                }
            }
        }
        if stopRequested == .cancel { return .cancelled }
        guard let image = stitcher.composite(maxHeight: maxHeight) else { return .failed("Couldn't build the image") }
        return .image(image, scale: display.scale)
    }

    static let autoStatus = "Scrolling… Return stops, Esc cancels"
    static let pointerAwayStatus = "Paused: move the pointer back over the area to go on"
    static let targetChangedStatus = "Paused: the window being captured isn't under the area. Bring it back to go on"

    private func report(_ stitcher: Stitcher, newest: CGImage) {
        onProgress?(stitcher.height)
        hud?.update(height: stitcher.height, strip: newest, direction: stitcher.direction)
    }

    private var regionCenter: CGPoint { CGPoint(x: region.midX, y: region.midY) }
    /// Where the pointer was before auto-scrolling moved it over the region.
    private var pointerHome: CGPoint?

    /// The pointer's position in global CoreGraphics points.
    private static var pointerLocation: CGPoint? { CGEvent(source: nil)?.location }

    private var pointerOverRegion: Bool {
        guard scrollDriver == nil, let p = Self.pointerLocation else { return true }
        return region.contains(p)
    }

    /// The window under the region's centre when auto-scrolling began: the one being captured.
    private var target: ScrollTarget?

    /// The window under the pointer is still that one, where it was (one window-list read).
    private var targetUnchanged: Bool {
        guard scrollDriver == nil, let start = target else { return true }
        let now = Self.pointerLocation.flatMap { ScrollTarget.topmost(at: $0, in: ScrollTarget.onScreen(), excluding: getpid()) }
        return ScrollTarget.unchanged(start: start, now: now)
    }

    /// Why a scroll can't be sent now, if it can't.
    private func scrollHold() -> ScrollHold? {
        ScrollHold.check(stopped: stopRequested != nil, pointerOverRegion: pointerOverRegion, targetUnchanged: targetUnchanged)
    }

    /// The one way a synthetic scroll is sent: checked immediately before sending, since the loop's
    /// waits let Stop, Esc, the pointer or the windows change in between. Nil when it was sent;
    /// otherwise what held it. Positive scrolls up (content moves down).
    func dispatch(by points: CGFloat) -> ScrollHold? {
        if let hold = scrollHold() { return hold }
        if let scrollDriver { scrollDriver(points) } else { postScroll(points: points) }
        return nil
    }

    /// Scroll events go to the window under the pointer, so put it over the region, and note
    /// which window that is.
    private func takePointer() {
        guard scrollDriver == nil else { return }
        pointerHome = Self.pointerLocation
        CGWarpMouseCursorPosition(regionCenter)
        CGAssociateMouseAndMouseCursorPosition(1)
        target = ScrollTarget.topmost(at: regionCenter, in: ScrollTarget.onScreen(), excluding: getpid())
    }

    /// Puts the pointer back where it was, unless the user has moved it since (to Stop, say).
    private func returnPointer() {
        guard let home = pointerHome else { return }
        pointerHome = nil
        guard let now = Self.pointerLocation, hypot(now.x - regionCenter.x, now.y - regionCenter.y) < 2 else { return }
        CGWarpMouseCursorPosition(home)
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
