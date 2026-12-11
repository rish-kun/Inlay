import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import Recording

// What ends up in the file around pauses and fading overlays, read back from the MP4.

/// The blue channel at the centre of the video's frame at `time` (the fake source's shade).
private func blue(in url: URL, at time: Double) async throws -> Int {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
    var pixel = [UInt8](repeating: 0, count: 4)
    let ctx = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    ctx.interpolationQuality = .none
    ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                               width: CGFloat(image.width), height: CGFloat(image.height)))
    return Int(pixel[0])
}

@Suite(.serialized) struct RecordingFrameTests {
    @Test func aFrameShownDuringAPauseNeverEndsTheVideo() async throws {
        let source = FakeSource(fps: 0)
        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(), source: source, style: style)
        try await session.start()
        source.send(shade: 30)
        try await Task.sleep(for: .milliseconds(400))
        session.pause()
        source.send(shade: 230)   // shown while paused: must not be the held closing frame
        try await Task.sleep(for: .milliseconds(300))
        let r = try await session.stop()
        defer { try? FileManager.default.removeItem(at: r.url) }
        let info = try await VideoExporter.info(r.url)
        let last = try await blue(in: r.url, at: max(0, info.duration - 0.01))
        #expect(last < 90, "the closing frame is the picture from before the pause (blue \(last))")
    }

    @Test func aFrameFromThePauseGoesInWhenResuming() async throws {
        let source = FakeSource(fps: 0)
        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(), source: source, style: style)
        try await session.start()
        source.send(shade: 30)
        try await Task.sleep(for: .milliseconds(300))
        session.pause()
        source.send(shade: 230)
        try await Task.sleep(for: .milliseconds(200))
        session.resume()
        try await Task.sleep(for: .milliseconds(300))
        let r = try await session.stop()
        defer { try? FileManager.default.removeItem(at: r.url) }
        let info = try await VideoExporter.info(r.url)
        let last = try await blue(in: r.url, at: max(0, info.duration - 0.01))
        #expect(last > 170, "after resuming, the screen as it is then is recorded (blue \(last))")
    }

    @Test func aCleanFrameFollowsTheLastOverlayOnAStillScreen() async throws {
        let source = FakeSource(width: 200, height: 120, fps: 0, region: CGRect(x: 100, y: 50, width: 100, height: 60))
        let session = try RecordingSession(url: tempURL("mp4"), options: RecordingOptions(clickHighlights: true), source: source, style: style)
        try await session.start()
        try await Task.sleep(for: .milliseconds(100))
        session.addClick(atGlobal: CGPoint(x: 150, y: 80))
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.lastWrittenFrameHadOverlay, "the ring is drawn while it animates")
        try await Task.sleep(for: .milliseconds(Int(RecordingOverlay.ringDuration * 1000) + 200))
        #expect(!session.lastWrittenFrameHadOverlay, "a clean frame replaces the faded ring")
        let settled = session.framesWritten
        try await Task.sleep(for: .milliseconds(300))
        #expect(session.framesWritten == settled, "a still screen writes nothing more")
        let r = try await session.stop()
        try? FileManager.default.removeItem(at: r.url)
    }
}
