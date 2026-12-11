import AppKit
import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import Recording

// The recorder without a screen: a synthetic source sends frames on a timer, the session writes
// the MP4, and the GIF encoder and the trim export read it back.

/// Sends `width`×`height` BGRA frames, a new colour each time, `fps` per second (or only when
/// `send()` is called, with `fps` 0).
final class FakeSource: RecordingSource, @unchecked Sendable {
    let geometry: RecordingGeometry
    let capturesSystemAudio = false
    let capturesMicrophone = false
    private let fps: Int
    private let lock = NSLock()
    private var sink: (any RecordingSink)?
    private var timer: DispatchSourceTimer?
    private var n = 0
    private(set) var stopped = false

    init(width: Int = 160, height: Int = 90, fps: Int = 30, region: CGRect? = nil) {
        geometry = RecordingGeometry(region: region ?? CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
                                     pixelWidth: width, pixelHeight: height)
        self.fps = fps
    }

    func start(sink: any RecordingSink) async throws {
        lock.withLock { self.sink = sink }
        send()
        guard fps > 0 else { return }
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now() + 1.0 / Double(fps), repeating: 1.0 / Double(fps))
        t.setEventHandler { [weak self] in self?.send() }
        lock.withLock { timer = t }
        t.resume()
    }

    func send() {
        let i = lock.withLock { () -> Int in n += 1; return n }
        send(shade: UInt8(truncatingIfNeeded: i * 37))
    }

    /// One frame of `shade` (its blue channel; green is the inverse).
    func send(shade: UInt8) {
        guard let sink = lock.withLock({ self.sink }) else { return }
        guard let buffer = Self.frame(width: geometry.pixelWidth, height: geometry.pixelHeight, shade: shade) else { return }
        sink.receiveVideo(buffer, at: recordingHostClock())
    }

    func stop() async {
        lock.withLock {
            timer?.cancel()
            timer = nil
            sink = nil
            stopped = true
        }
    }

    static func frame(width: Int, height: Int, shade: UInt8) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        let base = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(out)
        for y in 0..<height {
            for x in 0..<width {
                let p = base + y * row + x * 4
                p[0] = shade; p[1] = 255 &- shade; p[2] = 128; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        return out
    }
}

let style = RecordingOverlayRenderer.Style(accent: CGColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1))

func tempURL(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "inlay-rec-\(UUID().uuidString).\(ext)")
}

private func record(seconds: Double, pauseFor: Double = 0, options: RecordingOptions = RecordingOptions(), source: FakeSource = FakeSource()) async throws -> RecordingResult {
    let session = try RecordingSession(url: tempURL("mp4"), options: options, source: source, style: style)
    try await session.start()
    if pauseFor > 0 {
        try await Task.sleep(for: .milliseconds(Int(seconds * 500)))
        session.pause()
        #expect(session.isPaused)
        let held = session.elapsed
        try await Task.sleep(for: .milliseconds(Int(pauseFor * 1000)))
        #expect(abs(session.elapsed - held) < 0.01, "the clock stands still while paused")
        session.resume()
        try await Task.sleep(for: .milliseconds(Int(seconds * 500)))
    } else {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }
    let result = try await session.stop()
    #expect(source.stopped)
    return result
}

@Suite(.serialized) struct RecordingPipelineTests {
    @Test func framesBecomeAnMP4OfTheRecordedLength() async throws {
        let r = try await record(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: r.url) }
        let info = try await VideoExporter.info(r.url)
        #expect(r.pixelWidth == 160 && r.pixelHeight == 90)
        #expect(info.width == 160 && info.height == 90)
        #expect(abs(info.duration - 1.0) < 0.2, "duration \(info.duration)")
        #expect(abs(r.duration - info.duration) < 0.1)
        #expect(r.bytes > 1000 && !r.hasAudio && !info.hasAudio)
    }

    @Test func aPauseIsLeftOutOfTheFile() async throws {
        let r = try await record(seconds: 0.8, pauseFor: 0.8)
        defer { try? FileManager.default.removeItem(at: r.url) }
        let info = try await VideoExporter.info(r.url)
        #expect(abs(info.duration - 0.8) < 0.2, "duration \(info.duration) should leave the 0.8 s pause out")
    }

    @Test func aStillScreenIsHeldToTheEndAndMaxSecondsEndsTheSession() async throws {
        // One frame, then nothing: the file still lasts as long as the recording.
        let still = FakeSource(fps: 0)
        let r = try await record(seconds: 0.7, source: still)
        defer { try? FileManager.default.removeItem(at: r.url) }
        let info = try await VideoExporter.info(r.url)
        #expect(abs(info.duration - 0.7) < 0.15, "duration \(info.duration)")

        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(maxSeconds: 0.4), source: FakeSource(), style: style)
        let ended = Flag()
        session.onEnd = { message in if message == nil { ended.set() } }
        try await session.start()
        for _ in 0..<100 where !ended.value { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ended.value, "maxSeconds ends the session")
        let capped = try await session.stop()
        defer { try? FileManager.default.removeItem(at: capped.url) }
        #expect(capped.duration < 0.7)
    }

    @Test func cancelRemovesTheFile() async throws {
        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(), source: FakeSource(), style: style)
        try await session.start()
        try await Task.sleep(for: .milliseconds(200))
        await session.cancel()
        #expect(!FileManager.default.fileExists(atPath: session.url.path))
        #expect(session.currentState == .cancelled)
    }

    @Test func clicksAreDrawnIntoTheFrames() async throws {
        // A still screen: only the overlay's animation produces frames after the first.
        let source = FakeSource(width: 200, height: 120, fps: 0, region: CGRect(x: 100, y: 50, width: 100, height: 60))
        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(clickHighlights: true), source: source, style: style)
        try await session.start()
        try await Task.sleep(for: .milliseconds(100))
        let before = session.framesWritten
        session.addClick(atGlobal: CGPoint(x: 150, y: 80))
        session.addClick(atGlobal: CGPoint(x: 10, y: 10))   // outside the region: ignored
        try await Task.sleep(for: .milliseconds(400))
        #expect(session.framesWritten > before + 5, "the ring animates (\(before) → \(session.framesWritten))")
        let r = try await session.stop()
        try? FileManager.default.removeItem(at: r.url)
    }

    @Test func gifHasOneImagePerChangeLoopsForeverAndIsScaled() async throws {
        let r = try await record(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: r.url) }
        let out = tempURL("gif")
        defer { try? FileManager.default.removeItem(at: out) }
        let gif = try await GIFEncoder.encode(video: r.url, to: out, options: GIFOptions(fps: 10, width: 80))
        #expect(gif.width == 80 && gif.height == 45)
        #expect((8...11).contains(gif.frames), "\(gif.frames) images for 1 s at 10 fps")
        let src = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
        #expect(CGImageSourceGetCount(src) == gif.frames)
        let props = CGImageSourceCopyProperties(src, nil) as? [CFString: Any]
        let loop = (props?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        #expect(loop == 0, "loops forever")
        #expect(gif.bytes > 0)
        let estimate = try await GIFEncoder.estimate(video: r.url, options: GIFOptions(fps: 10, width: 80))
        #expect(estimate.frames == gif.frames)
        #expect(Double(estimate.bytes) > Double(gif.bytes) * 0.4 && Double(estimate.bytes) < Double(gif.bytes) * 2.5,
                "estimate \(estimate.bytes) vs \(gif.bytes)")

        // A still recording: one image, as long as the clip.
        let still = try await record(seconds: 0.6, source: FakeSource(fps: 0))
        defer { try? FileManager.default.removeItem(at: still.url) }
        let one = try await GIFEncoder.encode(video: still.url, to: out, options: GIFOptions(fps: 15, width: nil))
        #expect(one.frames == 1 && one.width == 160, "frames \(one.frames), width \(one.width)")
    }

    @Test func trimAndMuteExportCopiesThePart() async throws {
        let r = try await record(seconds: 1.2)
        defer { try? FileManager.default.removeItem(at: r.url) }
        let out = tempURL("mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        try await VideoExporter.export(r.url, to: out, start: 0.3, end: 0.9, mute: true)
        let info = try await VideoExporter.info(out)
        #expect(abs(info.duration - 0.6) < 0.1, "duration \(info.duration)")
        #expect(!info.hasAudio)
    }

    @Test func exportingOverTheRecordingItselfWorks() async throws {
        // The trim window offers the recording's own folder and name.
        let r = try await record(seconds: 1.2)
        defer { try? FileManager.default.removeItem(at: r.url) }
        try await VideoExporter.export(r.url, to: r.url, start: 0.3, end: 0.9, mute: true)
        let info = try await VideoExporter.info(r.url)
        #expect(abs(info.duration - 0.6) < 0.1, "duration \(info.duration)")
        #expect(leftovers(beside: r.url).isEmpty)

        let gif = r.url.deletingPathExtension().appendingPathExtension("gif")
        defer { try? FileManager.default.removeItem(at: gif) }
        try Data("old".utf8).write(to: gif)
        let g = try await GIFEncoder.encode(video: r.url, to: gif, options: GIFOptions(fps: 10, width: 80))
        let written = try Data(contentsOf: gif)
        #expect(g.frames > 0 && written.count == g.bytes && written.count > 3, "the GIF replaced the old file")
    }

    @Test func aFailedWriteLeavesTheFileItReplacesIntact() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-atomic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appending(path: "clip.mp4")
        try Data("the recording".utf8).write(to: out)
        await #expect(throws: RecordingError.self) {
            try await AtomicFile.write(to: out) { temp in
                try Data("half".utf8).write(to: temp)
                throw RecordingError("forced")
            }
        }
        #expect(try String(contentsOf: out, encoding: .utf8) == "the recording")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["clip.mp4"], "no partial file is left")

        #expect(throws: CocoaError.self) {
            try AtomicFile.writeNow(to: out) { temp in try FileManager.default.copyItem(at: dir.appending(path: "missing.mp4"), to: temp) }
        }
        #expect(try String(contentsOf: out, encoding: .utf8) == "the recording")
        try await AtomicFile.write(to: out) { temp in try Data("new".utf8).write(to: temp) }
        #expect(try String(contentsOf: out, encoding: .utf8) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["clip.mp4"])
    }
}

/// Hidden files `AtomicFile` left beside `url`.
private func leftovers(beside url: URL) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
    return names.filter { $0.hasPrefix(".") && $0.contains(".inlay-") }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.withLock { on = true } }
    var value: Bool { lock.withLock { on } }
}
