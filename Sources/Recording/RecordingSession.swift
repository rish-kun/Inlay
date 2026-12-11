import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Takes what a source captures. The session is one; tests feed it synthetic frames.
public protocol RecordingSink: AnyObject, Sendable {
    /// A new frame, captured at `hostTime` (host clock seconds). The buffer may be reused by the
    /// source once a newer one arrives.
    func receiveVideo(_ buffer: CVPixelBuffer, at hostTime: Double)
    /// Sound, timed on the host clock: the system's output or the microphone.
    func receiveAudio(_ sample: CMSampleBuffer, microphone: Bool)
    /// The source stopped by itself (the display went away, the permission was withdrawn, …).
    func sourceFailed(_ message: String)
}

/// Where frames and sound come from: ScreenCaptureKit (`ScreenRecordingSource`) or, in tests, a
/// synthetic source. Frames are 32-bit BGRA at `geometry`'s pixel size.
public protocol RecordingSource: AnyObject, Sendable {
    /// What is recorded now. A window's region follows the window when it moves.
    var geometry: RecordingGeometry { get }
    var capturesSystemAudio: Bool { get }
    var capturesMicrophone: Bool { get }
    func start(sink: any RecordingSink) async throws
    func stop() async
}

public struct RecordingResult: Sendable, Equatable {
    public var url: URL
    /// Seconds of video, pauses left out.
    public var duration: Double
    public var bytes: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var hasAudio: Bool

    public init(url: URL, duration: Double, bytes: Int, pixelWidth: Int, pixelHeight: Int, hasAudio: Bool) {
        self.url = url
        self.duration = duration
        self.bytes = bytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hasAudio = hasAudio
    }
}

public struct RecordingError: LocalizedError, Sendable, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Host clock seconds: the clock ScreenCaptureKit stamps frames and sound with.
public let recordingHostClock: @Sendable () -> Double = { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

/// One recording into an MP4: frames from a source, paced on a clock at the chosen frame rate,
/// with click rings and the shortcut pill drawn in, sound retimed around pauses, and the file closed
/// at exactly the recorded length.
///
/// Frames are written only when there is something new: a new frame from the source, or an overlay
/// that is animating. A still screen costs nothing but a timer check, and the file stays small; the
/// last frame is held to the end. Everything that touches the writer runs on one serial queue.
public final class RecordingSession: RecordingSink, @unchecked Sendable {
    public enum State: Sendable, Equatable {
        case ready, recording, paused, finishing, finished, cancelled
        case failed(String)
    }

    public let url: URL
    public let options: RecordingOptions
    public let source: any RecordingSource
    /// The video's size, fixed when the session is made.
    public let geometry: RecordingGeometry
    private let clock: @Sendable () -> Double
    private let style: RecordingOverlayRenderer.Style
    private let queue = DispatchQueue(label: "dev.snapline.recording", qos: .userInitiated)
    private let lock = NSLock()

    // Under `lock`.
    /// The newest frame that may go into the file: never one captured while paused.
    private var latest: CVPixelBuffer?
    private var latestTime = 0.0
    /// The newest frame captured while paused: it becomes `latest` on resuming (it's what the
    /// screen shows then), and is dropped if the recording stops while still paused.
    private var pausedFrame: CVPixelBuffer?
    private var fresh = false
    private var timeline = RecordingTimeline()
    private var overlay = RecordingOverlay()
    private var state: State = .ready
    private var ended = false

    // On `queue` only.
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audioInputs: [Bool: AVAssetWriterInput] = [:]
    private var lastAudioEnd: [Bool: Double] = [:]
    private var lastVideoTime = -1.0
    /// The last frame written had a click ring or a shortcut pill drawn in.
    private var lastFrameHadOverlay = false
    private var timer: DispatchSourceTimer?
    private var wroteAudio = false
    /// Frames written so far.
    public private(set) var framesWritten = 0
    /// Whether the last frame written had an overlay drawn in (read on the writer's queue; for tests).
    var lastWrittenFrameHadOverlay: Bool { queue.sync { lastFrameHadOverlay } }

    /// Told once if the session has to end by itself: nil when `maxSeconds` is reached, a message
    /// when the source or the writer failed. The owner then calls `stop()` (or `cancel()`).
    public var onEnd: (@Sendable (String?) -> Void)?

    public init(url: URL, options: RecordingOptions, source: any RecordingSource, style: RecordingOverlayRenderer.Style,
                clock: @escaping @Sendable () -> Double = recordingHostClock) throws {
        self.url = url
        self.options = options
        self.source = source
        self.style = style
        self.clock = clock
        geometry = source.geometry
        try? FileManager.default.removeItem(at: url)
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw RecordingError("The video file couldn't be made (\(error.localizedDescription)).")
        }
        writer.shouldOptimizeForNetworkUse = true
        let w = geometry.pixelWidth, h = geometry.pixelHeight
        let fps = max(1, options.fps)
        // Screen content is mostly flat colour and text: about 0.1 bit per pixel per frame keeps
        // text crisp with H.264; HEVC needs about 60 % of that.
        let factor = options.codec == .hevc ? 0.06 : 0.1
        let bitrate = Int(min(60_000_000, max(2_000_000, Double(w * h * min(fps, 60)) * factor)))
        var compression: [String: Any] = [AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps,
                                          AVVideoMaxKeyFrameIntervalKey: fps * 2, AVVideoAllowFrameReorderingKey: false]
        if options.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            compression[AVVideoH264EntropyModeKey] = AVVideoH264EntropyModeCABAC
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: options.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: compression,
        ]
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(videoInput) else { throw RecordingError("The writer won't take a \(options.codec.rawValue) video track.") }
        writer.add(videoInput)
        for (mic, wanted) in [(false, source.capturesSystemAudio), (true, source.capturesMicrophone)] where wanted {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: mic ? 1 : 2,
                AVEncoderBitRateKey: mic ? 96_000 : 160_000,
            ])
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                audioInputs[mic] = input
            }
        }
    }

    // MARK: State

    public var currentState: State { lock.withLock { state } }
    public var isPaused: Bool { lock.withLock { state == .paused } }
    /// Seconds recorded so far, pauses left out.
    public var elapsed: Double { lock.withLock { timeline.elapsed(at: clock()) } }

    /// Starts the source and, once its first frame is in, the file. Throws when the source can't
    /// start or sends nothing within a few seconds.
    public func start() async throws {
        do {
            try await source.start(sink: self)
        } catch {
            cleanUp()
            throw error
        }
        let deadline = clock() + 5
        while lock.withLock({ latest == nil && failureMessage == nil }) {
            if clock() > deadline {
                await source.stop()
                cleanUp()
                throw RecordingError("The screen sent no picture within 5 seconds.")
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        if let failure = lock.withLock({ failureMessage }) {
            await source.stop()
            cleanUp()
            throw RecordingError(failure)
        }
        let started: String? = await onQueue { [self] in
            guard writer.startWriting() else { return "The writer didn't start (\(writerProblem))." }
            writer.startSession(atSourceTime: .zero)
            lock.withLock {
                // Time 0 is the first frame: it is written on the first tick.
                timeline.begin(at: latestTime)
                state = .recording
                fresh = true
            }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            let interval = 1.0 / Double(max(1, options.fps))
            t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.tick() }
            timer = t
            t.resume()
            return nil
        }
        if let started {
            await source.stop()
            cleanUp()
            throw RecordingError(started)
        }
    }

    public func pause() {
        lock.withLock {
            guard state == .recording else { return }
            timeline.pause(at: clock())
            state = .paused
        }
    }

    public func resume() {
        lock.withLock {
            guard state == .paused else { return }
            let now = clock()
            timeline.resume(at: now)
            state = .recording
            // What the screen shows now (the newest frame from the pause, if any) goes in at the
            // moment of resuming, even if nothing changes after.
            if let pausedFrame {
                latest = pausedFrame
                latestTime = now
                self.pausedFrame = nil
            }
            fresh = latest != nil
        }
    }

    /// A click at `point` (global CG points), when click highlights are on; ignored outside the recording.
    public func addClick(atGlobal point: CGPoint) {
        guard options.clickHighlights else { return }
        // The region where it is now (a recorded window may have moved), at the video's fixed size.
        let live = RecordingGeometry(region: source.geometry.region, pixelWidth: geometry.pixelWidth, pixelHeight: geometry.pixelHeight)
        guard let p = live.pixel(forGlobal: point) else { return }
        lock.withLock {
            guard state == .recording else { return }
            overlay.clicks.append(.init(point: p, time: clock()))
        }
    }

    /// A shortcut pressed, when keystrokes are on.
    public func addKey(_ label: String) {
        guard options.keystrokes else { return }
        lock.withLock {
            guard state == .recording else { return }
            overlay.key = .init(text: label, time: clock())
        }
    }

    // MARK: Sink

    public func receiveVideo(_ buffer: CVPixelBuffer, at hostTime: Double) {
        lock.withLock {
            guard failureMessage == nil else { return }
            // Kept aside while paused, so nothing shown during a pause is ever written.
            guard state != .paused else { pausedFrame = buffer; return }
            latest = buffer
            latestTime = hostTime
            fresh = true
        }
    }

    public func receiveAudio(_ sample: CMSampleBuffer, microphone: Bool) {
        // A sample buffer is immutable once made, so handing it to the writer's queue is safe.
        nonisolated(unsafe) let sample = sample
        queue.async { [self] in appendAudio(sample, microphone: microphone) }
    }

    public func sourceFailed(_ message: String) { end(message) }

    private var failureMessage: String? {
        if case .failed(let m) = state { return m }
        return nil
    }

    /// The first ending wins; it's reported once.
    private func end(_ message: String?) {
        let first: Bool = lock.withLock {
            guard !ended else { return false }
            ended = true
            if let message, state == .recording || state == .paused || state == .ready { state = .failed(message) }
            return true
        }
        if first { onEnd?(message) }
    }

    // MARK: Writing (on `queue`)

    private var writerProblem: String {
        "status \(writer.status.rawValue)" + (writer.error.map { ": \($0.localizedDescription)" } ?? "")
    }

    private func tick() {
        let now = clock()
        let needsCleanFrame = lastFrameHadOverlay
        var maxReached = false
        let job: (buffer: CVPixelBuffer, time: Double, overlay: RecordingOverlay?, frameTime: Double)? = lock.withLock {
            guard state == .recording, let media = timeline.mediaTime(at: now) else { return nil }
            if let max = options.maxSeconds, media >= max { maxReached = true; return nil }
            overlay.prune(at: now)
            let drawn = overlay.isActive(at: now)
            // When the last ring or pill has gone on a still screen, one clean frame replaces the
            // last drawn one, so a faded overlay isn't left frozen on screen.
            guard fresh || drawn || needsCleanFrame, let latest else { return nil }
            let t = fresh ? (timeline.mediaTime(at: latestTime) ?? media) : media
            return (latest, t, drawn ? overlay : nil, latestTime)
        }
        if maxReached { return end(nil) }
        guard let job else { return }
        guard writer.status == .writing else { return end("The writer stopped (\(writerProblem)).") }
        guard videoInput.isReadyForMoreMediaData else { return }   // the frame goes in on a later tick
        if append(job.buffer, at: job.time, overlay: job.overlay, now: now) {
            lock.withLock { if latestTime == job.frameTime { fresh = false } }
        }
    }

    /// Writes one frame at `time` (seconds into the file), drawing `overlay` over a copy of it.
    @discardableResult
    private func append(_ buffer: CVPixelBuffer, at time: Double, overlay: RecordingOverlay?, now: Double) -> Bool {
        let t = max(time, lastVideoTime + 0.001)
        let frame = overlay.flatMap { composite(buffer, $0, at: now) } ?? buffer
        guard adaptor.append(frame, withPresentationTime: CMTime(seconds: t, preferredTimescale: 90_000)) else {
            end("A frame couldn't be written (\(writerProblem)).")
            return false
        }
        lastVideoTime = t
        lastFrameHadOverlay = frame !== buffer
        framesWritten += 1
        return true
    }

    /// A copy of `buffer` from the writer's pool with the overlay drawn in. The source's own buffer
    /// is never drawn on: it may be written again (a held frame) or reused by the source.
    private func composite(_ buffer: CVPixelBuffer, _ overlay: RecordingOverlay, at now: Double) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        guard let src = CVPixelBufferGetBaseAddress(buffer), let dst = CVPixelBufferGetBaseAddress(out) else { return nil }
        let w = CVPixelBufferGetWidth(out), h = CVPixelBufferGetHeight(out)
        let sRow = CVPixelBufferGetBytesPerRow(buffer), dRow = CVPixelBufferGetBytesPerRow(out)
        let rows = min(h, CVPixelBufferGetHeight(buffer)), bytes = min(sRow, dRow)
        for y in 0..<rows { memcpy(dst + y * dRow, src + y * sRow, bytes) }
        CVBufferPropagateAttachments(buffer, out)
        guard let ctx = CGContext(data: dst, width: w, height: h, bitsPerComponent: 8, bytesPerRow: dRow,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return out }
        RecordingOverlayRenderer.draw(overlay, at: now, in: ctx, width: w, height: h, scale: geometry.pixelsPerPoint, style: style)
        return out
    }

    private func appendAudio(_ sample: CMSampleBuffer, microphone: Bool) {
        guard let input = audioInputs[microphone], writer.status == .writing, input.isReadyForMoreMediaData, sample.isValid else { return }
        let pts = sample.presentationTimeStamp.seconds
        guard pts.isFinite, let media = lock.withLock({ state == .recording ? timeline.mediaTime(at: pts) : nil }) else { return }
        guard media >= (lastAudioEnd[microphone] ?? 0) - 0.002 else { return }
        let shift = CMTime(seconds: media - pts, preferredTimescale: 48_000)
        guard let timing = try? sample.sampleTimingInfos() else { return }
        let moved = timing.map { info in
            var i = info
            i.presentationTimeStamp = CMTimeAdd(info.presentationTimeStamp, shift)
            i.decodeTimeStamp = .invalid
            return i
        }
        guard let copy = try? CMSampleBuffer(copying: sample, withNewTiming: moved), input.append(copy) else { return }
        wroteAudio = true
        lastAudioEnd[microphone] = media + max(0, sample.duration.seconds)
    }

    // MARK: Ending

    /// Stops the source and closes the file at the recorded length.
    public func stop() async throws -> RecordingResult {
        let duration: Double? = lock.withLock {
            guard state == .recording || state == .paused else { return nil }
            state = .finishing
            ended = true
            return timeline.elapsed(at: clock())
        }
        guard let duration else {
            if let failure = lock.withLock({ failureMessage }) {
                await cancel()
                throw RecordingError(failure)
            }
            throw RecordingError("Nothing is being recorded.")
        }
        await stopTimer()
        await source.stop()
        let problem: String? = await onQueue { [self] in
            guard writer.status == .writing else { return "The writer stopped (\(writerProblem))." }
            // The last picture is held to the end, so a still screen at the end still lasts.
            let fps = Double(max(1, options.fps))
            if let held = lock.withLock({ latest }), lastVideoTime < duration - 1 / fps {
                let deadline = clock() + 1
                while !videoInput.isReadyForMoreMediaData, clock() < deadline { Thread.sleep(forTimeInterval: 0.005) }
                if videoInput.isReadyForMoreMediaData {
                    append(held, at: max(0, duration - 0.5 / fps), overlay: nil, now: clock())
                }
            }
            videoInput.markAsFinished()
            for input in audioInputs.values { input.markAsFinished() }
            writer.endSession(atSourceTime: CMTime(seconds: max(duration, lastVideoTime + 0.001), preferredTimescale: 90_000))
            return nil
        }
        if let problem {
            await cancel()
            throw RecordingError(problem)
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            let why = "The video file wasn't finished (\(writerProblem))."
            try? FileManager.default.removeItem(at: url)
            lock.withLock { state = .failed(why) }
            throw RecordingError(why)
        }
        lock.withLock {
            state = .finished
            latest = nil
            pausedFrame = nil
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return RecordingResult(url: url, duration: max(duration, lastVideoTime), bytes: bytes, pixelWidth: geometry.pixelWidth,
                               pixelHeight: geometry.pixelHeight, hasAudio: wroteAudio)
    }

    /// Stops everything and removes the file. Safe to call more than once.
    public func cancel() async {
        let already: Bool = lock.withLock {
            defer {
                if state != .finished { state = .cancelled }
                ended = true
            }
            return state == .cancelled || state == .finished
        }
        guard !already else { return }
        await stopTimer()
        await source.stop()
        cleanUp()
    }

    private func cleanUp() {
        queue.sync {
            timer?.cancel()
            timer = nil
            if writer.status == .writing { writer.cancelWriting() }
        }
        lock.withLock {
            latest = nil
            pausedFrame = nil
        }
        try? FileManager.default.removeItem(at: url)
    }

    private func stopTimer() async {
        await onQueue { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    /// Runs `work` on the writer's queue without blocking the caller's thread.
    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }
}
