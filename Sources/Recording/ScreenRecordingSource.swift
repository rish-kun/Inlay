import AppKit
import AVFoundation
import ScreenCaptureKit

/// Frames (and sound) from ScreenCaptureKit for a display, an area of one, or a window.
///
/// A display or area filter leaves out every window of this app, so the control pill, the
/// recording's outline, toasts and cards never appear in the video, however they move and
/// whenever they open (the exclusion is by app, so windows opened later are left out too). A
/// window recording shows that window alone. The stream sends frames only when something changes,
/// at most at the chosen frame rate.
public final class ScreenRecordingSource: NSObject, RecordingSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public let capturesSystemAudio: Bool
    public let capturesMicrophone: Bool
    private let filter: SCContentFilter
    private let config: SCStreamConfiguration
    private let fixed: RecordingGeometry
    private let windowID: CGWindowID?
    private let lock = NSLock()
    private var stream: SCStream?
    private var sink: (any RecordingSink)?
    private let videoQueue = DispatchQueue(label: "dev.snapline.recording.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "dev.snapline.recording.audio", qos: .userInitiated)

    private init(filter: SCContentFilter, config: SCStreamConfiguration, geometry: RecordingGeometry, windowID: CGWindowID?, options: RecordingOptions) {
        self.filter = filter
        self.config = config
        fixed = geometry
        self.windowID = windowID
        capturesSystemAudio = options.audio.system
        capturesMicrophone = options.audio.microphone
    }

    public var geometry: RecordingGeometry {
        guard let windowID, let frame = Self.windowFrame(windowID) else { return fixed }
        return RecordingGeometry(region: frame, pixelWidth: fixed.pixelWidth, pixelHeight: fixed.pixelHeight)
    }

    /// The capture for `target`. Windows of the process `excludingPID` (Inlay) are left out of
    /// display and area recordings; it should have a window on screen by then (the control pill),
    /// so ScreenCaptureKit lists it.
    public static func make(target: RecordingTarget, options: RecordingOptions, excludingPID pid: pid_t) async throws -> ScreenRecordingSource {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw RecordingError("Screen Recording permission is needed to record (\(error.localizedDescription)).")
        }
        let filter: SCContentFilter
        let region: CGRect
        var sourceRect: CGRect?
        var windowID: CGWindowID?
        switch target {
        case .window(let id):
            guard let w = content.windows.first(where: { $0.windowID == id }) else { throw RecordingError("The window has gone.") }
            filter = SCContentFilter(desktopIndependentWindow: w)
            region = w.frame
            windowID = id
        case .display(let id), .area(_, let id):
            guard let d = content.displays.first(where: { $0.displayID == id }) else { throw RecordingError("The display isn't connected.") }
            let mine = content.applications.filter { $0.processID == pid }
            filter = SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: [])
            if case .area(let rect, _) = target {
                let cut = rect.intersection(d.frame)
                guard !cut.isNull, cut.width >= 2, cut.height >= 2 else { throw RecordingError("The area isn't on its display.") }
                region = cut
                sourceRect = cut.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
            } else {
                region = d.frame
            }
        }
        let scale = CGFloat(max(1, filter.pointPixelScale))
        let geometry = RecordingGeometry(region: region, scale: scale, maxLongSide: RecordingGeometry.maxLongSide(for: options.codec))
        let config = SCStreamConfiguration()
        config.width = geometry.pixelWidth
        config.height = geometry.pixelHeight
        if let sourceRect { config.sourceRect = sourceRect }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = options.showsCursor
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.fps)))
        config.queueDepth = 6
        config.capturesAudio = options.audio.system
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        if options.audio.microphone {
            config.captureMicrophone = true
            if let device = AVCaptureDevice.default(for: .audio) { config.microphoneCaptureDeviceID = device.uniqueID }
        }
        return ScreenRecordingSource(filter: filter, config: config, geometry: geometry, windowID: windowID, options: options)
    }

    public func start(sink: any RecordingSink) async throws {
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
            if capturesSystemAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue) }
            if capturesMicrophone { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue) }
        } catch {
            throw RecordingError("The recording couldn't be set up (\(error.localizedDescription)).")
        }
        lock.withLock {
            self.sink = sink
            stream = s
        }
        if let error = await Self.bounded(5, { done in s.startCapture { done($0) } }) {
            lock.withLock {
                self.sink = nil
                stream = nil
            }
            throw RecordingError("The recording didn't start (\(error.localizedDescription)).")
        }
    }

    public func stop() async {
        let s: SCStream? = lock.withLock {
            defer {
                stream = nil
                sink = nil
            }
            return stream
        }
        guard let s else { return }
        _ = await Self.bounded(5, { done in s.stopCapture { done($0) } })
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid, let sink = lock.withLock({ self.sink }) else { return }
        switch type {
        case .screen:
            guard let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
                  let buffer = sample.imageBuffer else { return }
            sink.receiveVideo(buffer, at: sample.presentationTimeStamp.seconds)
        case .audio:
            sink.receiveAudio(sample, microphone: false)
        case .microphone:
            sink.receiveAudio(sample, microphone: true)
        @unknown default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let sink: (any RecordingSink)? = lock.withLock {
            guard self.stream === stream else { return nil }
            self.stream = nil
            return self.sink
        }
        sink?.sourceFailed("The recording stopped: \(error.localizedDescription)")
    }

    /// A window's frame now, in global CG points.
    static func windowFrame(_ id: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    /// Waits for `start`'s callback for at most `seconds`: its error (nil for none), or a timeout.
    static func bounded(_ seconds: Double, _ start: (@escaping @Sendable ((any Error)?) -> Void) -> Void) async -> (any Error)? {
        await withCheckedContinuation { (c: CheckedContinuation<(any Error)?, Never>) in
            let once = Once()
            let done: @Sendable ((any Error)?) -> Void = { e in if once.claim() { c.resume(returning: e) } }
            start(done)
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done(RecordingError("no answer within \(Int(seconds)) s")) }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool {
            lock.withLock {
                defer { used = true }
                return !used
            }
        }
    }
}

/// Clicks and shortcuts anywhere on screen while recording, for the video's overlays. Clicks need
/// no permission. Key presses reach a global monitor only while Inlay has Accessibility access;
/// without it the monitor simply hears nothing (the controller explains that beforehand). Only
/// what `KeystrokeLabel` lets through is passed on: never plain typing.
@MainActor
public final class RecordingInputMonitor {
    private var monitors: [Any] = []

    public init(clicks: Bool, keys: Bool, onClick: @escaping @MainActor (CGPoint) -> Void, onKey: @escaping @MainActor (String) -> Void) {
        if clicks {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { _ in
                let p = NSEvent.mouseLocation
                let primary = NSScreen.screens.first?.frame.height ?? 0
                MainActor.assumeIsolated { onClick(CGPoint(x: p.x, y: primary - p.y)) }
            }) { monitors.append(m) }
        }
        if keys {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { e in
                guard !e.isARepeat, let label = KeystrokeLabel.label(keyCode: e.keyCode, characters: e.charactersIgnoringModifiers,
                                                                     modifiers: e.modifierFlags) else { return }
                MainActor.assumeIsolated { onKey(label) }
            }) { monitors.append(m) }
        }
    }

    public func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
    }
}
