import Annotations
import AVFoundation
import ImageIO
import Testing
import TestSupport
@testable import Recording

private func source() -> AnimationSource {
    let base = TestImages.solid(width: 160, height: 96, rgba: (255, 255, 255, 255))
    var doc = EditorDocument(imageSize: CGSize(width: base.width, height: base.height))
    doc.apply(.add(Annotation(id: UUID(), shape: .counter(center: CGPoint(x: 55, y: 48), number: 1), style: .default)))
    return AnimationSource(base: base, document: doc)
}

@Test func animationMP4HasH264TrackAndHoldsFinishedFrame() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let input = source()
    let result = try await AnimationExporter.export(input, to: url, format: .mp4, zoom: false)
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    #expect(abs(duration - AnimationPlan(document: input.document, zoom: false).duration) <= 1.0 / 30)
    #expect(abs(duration - result.duration) < 0.01)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    let track = try #require(tracks.first)
    #expect(try await track.load(.naturalSize) == CGSize(width: 160, height: 96))
    #expect(try await track.load(.nominalFrameRate) == 30)
    let formats = try await track.load(.formatDescriptions)
    #expect(formats.first?.mediaSubType == .h264)
    // Decode at exact frame timestamps. Count ink rather than expecting identical H.264
    // samples across a keyframe: the opening is white and the counter stays once drawn.
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    func ink(_ index: Int64) async throws -> Int {
        let (image, _) = try await generator.image(at: CMTime(value: index, timescale: 30))
        let rgba = try #require(GIFEncoder.rgba(image))
        return rgba.count { $0 < 160 }
    }
    let end = Int64((duration * 30).rounded())
    let opening = try await ink(0), holding = try await ink(end - 30), final = try await ink(end - 1)
    #expect(opening == 0 && holding > 50)
    #expect(abs(holding - final) < 10)
}

@Test func animationGIFHasMotionAndHold() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).gif")
    defer { try? FileManager.default.removeItem(at: url) }
    let result = try await AnimationExporter.export(source(), to: url, format: .gif)
    let gif = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let n = CGImageSourceGetCount(gif)
    #expect(n > 5 && n < 40)
    let first = try #require(CGImageSourceCreateImageAtIndex(gif, 0, nil))
    #expect(first.width == 160 && first.height == 96)
    let delays = try (0..<n).map { i in
        let props = CGImageSourceCopyPropertiesAtIndex(gif, i, nil) as? [CFString: Any]
        let info = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return try #require(info?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
    }
    #expect(abs(delays.reduce(0, +) - result.duration) < 0.02)
    #expect((delays.last ?? 0) >= 1.4)
}

@Test func animationSizeIsEvenAndBounded() {
    let size = CGSize(width: 3840, height: 2160)
    #expect(AnimationExporter.size(size, format: .mp4) == CVImageSize(width: 1920, height: 1080))
    #expect(AnimationExporter.size(size, format: .gif) == CVImageSize(width: 800, height: 450))
    #expect(AnimationExporter.size(CGSize(width: 301, height: 201), format: .gif) == CVImageSize(width: 302, height: 202))
}

@Test func animationCancellationKeepsOriginalFile() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "old.mp4"), old = Data("old".utf8)
    try old.write(to: url)
    let task = Task {
        try await AnimationExporter.export(source(), to: url, format: .mp4) { progress in
            if progress > 0.25 { withUnsafeCurrentTask { $0?.cancel() } }
        }
    }
    await #expect(throws: CancellationError.self) { _ = try await task.value }
    #expect(try Data(contentsOf: url) == old)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["old.mp4"])
}
