import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// How a recording becomes a GIF.
public struct GIFOptions: Sendable, Equatable {
    /// Frames per second, 10…30 (browsers slow anything faster down).
    public var fps: Int
    /// The GIF's width in pixels (height follows); nil keeps the video's. Never larger than the video.
    public var width: Int?
    /// The part of the video to use, in seconds; nil: all of it.
    public var start: Double?
    public var end: Double?

    public init(fps: Int = 15, width: Int? = 640, start: Double? = nil, end: Double? = nil) {
        self.fps = min(max(fps, 10), 30)
        self.width = width
        self.start = start
        self.end = end
    }

    public static let frameRates = [10, 15, 20, 24, 30]
    /// Width presets for the trim window and Settings; nil is the video's own width.
    public static let widths: [Int?] = [nil, 1280, 960, 800, 640, 480, 320]
}

public struct GIFResult: Sendable, Equatable {
    /// Images in the file: a held still is one image with a longer delay.
    public var frames: Int
    public var bytes: Int
    public var width: Int
    public var height: Int
}

/// Writes GIFs from recordings with ImageIO. The video is sampled at the GIF's frame rate (each
/// sample shows the frame on screen at that moment); runs of samples that show the same frame
/// become one image with a longer delay, so a recording that holds still costs almost nothing.
/// The file loops forever.
public enum GIFEncoder {
    /// Sample times from `start` up to (not including) `end`, `fps` per second; at least one.
    public static func sampleTimes(start: Double, end: Double, fps: Int) -> [Double] {
        let f = Double(max(1, fps))
        let n = max(1, Int(((end - start) * f - 1e-6).rounded(.up)))
        return (0..<n).map { start + Double($0) / f }
    }

    /// The GIF's size for a video of `video` pixels: `width` wide (never wider than the video), the
    /// height in proportion, both at least 1.
    public static func outputSize(video: CGSize, width: Int?) -> (width: Int, height: Int) {
        let vw = max(1, video.width.rounded()), vh = max(1, video.height.rounded())
        let w = min(vw, CGFloat(width ?? Int(vw)))
        return (max(1, Int(w)), max(1, Int((vh * w / vw).rounded())))
    }

    /// One image per run of samples showing the same frame: which frame (an index into the
    /// presentation times, sorted) and how many samples it lasts.
    public static func runs(frameTimes: [Double], samples: [Double]) -> [(frame: Int, count: Int)] {
        guard !frameTimes.isEmpty else { return [] }
        var out: [(Int, Int)] = []
        var i = 0
        for t in samples {
            while i + 1 < frameTimes.count, frameTimes[i + 1] <= t + 1e-6 { i += 1 }
            if let last = out.last, last.0 == i { out[out.count - 1].1 += 1 } else { out.append((i, 1)) }
        }
        return out
    }

    /// Delays in seconds for `runs` at `fps`, on the GIF's 1/100 s grid. They're rounded where each
    /// run ends on the clock rather than one by one, so the rounding never adds up to drift, and
    /// none is under 0.02 s (browsers slow shorter delays down to 0.1 s).
    public static func delays(_ runs: [Int], fps: Int) -> [Double] {
        var out: [Double] = []
        var samples = 0, shown = 0
        for count in runs {
            samples += count
            let end = Int((Double(samples) * 100 / Double(max(1, fps))).rounded())
            let cs = max(2, end - shown)
            out.append(Double(cs) / 100)
            shown += cs
        }
        return out
    }

    struct Plan {
        var asset: AVURLAsset
        var track: AVAssetTrack
        var videoSize: CGSize
        var size: (width: Int, height: Int)
        var frameTimes: [Double]
        var runs: [(frame: Int, count: Int)]
        var delays: [Double]
    }

    /// Reads the video's frame times (no decoding) and works out the GIF's images.
    static func plan(_ url: URL, _ options: GIFOptions) async throws -> Plan {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError("The file has no video.") }
        let natural = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let start = min(max(0, options.start ?? 0), max(0, duration - 0.01))
        let end = min(duration, max(start + 0.01, options.end ?? duration))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 90_000), end: CMTime(seconds: end, preferredTimescale: 90_000))
        guard reader.canAdd(output) else { throw RecordingError("The video can't be read.") }
        reader.add(output)
        guard reader.startReading() else { throw RecordingError("The video can't be read (\(reader.error?.localizedDescription ?? "unknown")).") }
        var times: [Double] = []
        while let s = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(s) > 0 { times.append(s.presentationTimeStamp.seconds) }
            try Task.checkCancellation()
        }
        guard reader.status == .completed else { throw RecordingError("The video can't be read (\(reader.error?.localizedDescription ?? "unknown")).") }
        times.sort()
        guard !times.isEmpty else { throw RecordingError("The video has no frames in that range.") }
        var runs = runs(frameTimes: times, samples: sampleTimes(start: start, end: end, fps: options.fps))
        // The recorder writes the last picture once more just before the end (so players that stop
        // at the last sample still hold it). When a sample lands on that copy it would become a
        // second, identical image; fold it into the one before instead.
        if runs.count >= 2, await sameFrame(asset, times[runs[runs.count - 2].frame], times[runs[runs.count - 1].frame]) {
            let last = runs.removeLast()
            runs[runs.count - 1].count += last.count
        }
        return Plan(asset: asset, track: track, videoSize: natural, size: outputSize(video: natural, width: options.width), frameTimes: times,
                    runs: runs, delays: delays(runs.map(\.count), fps: options.fps))
    }

    /// Whether the frames at `a` and `b` show the same picture, compared small (codec noise aside).
    static func sameFrame(_ asset: AVURLAsset, _ a: Double, _ b: Double) async -> Bool {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 96, height: 96)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let (ia, _) = try? await generator.image(at: CMTime(seconds: a, preferredTimescale: 90_000)),
              let (ib, _) = try? await generator.image(at: CMTime(seconds: b, preferredTimescale: 90_000)),
              let pa = rgba(ia), let pb = rgba(ib), pa.count == pb.count else { return false }
        for i in pa.indices where abs(Int(pa[i]) - Int(pb[i])) > 6 { return false }
        return true
    }

    /// `image` drawn into 48×48 RGBA bytes: enough to tell a changed picture from a repeated one.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let side = 48
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? bytes : nil
    }

    /// Writes the GIF for `video` to `out`. `progress` hears 0…1 as images are written.
    public static func encode(video url: URL, to out: URL, options: GIFOptions,
                              progress: (@Sendable (Double) -> Void)? = nil) async throws -> GIFResult {
        let plan = try await plan(url, options)
        let start = plan.frameTimes.first ?? 0, end = (plan.frameTimes.last ?? 0) + 1
        let reader = try AVAssetReader(asset: plan.asset)
        let output = AVAssetReaderTrackOutput(track: plan.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 90_000), end: CMTime(seconds: end, preferredTimescale: 90_000))
        guard reader.canAdd(output) else { throw RecordingError("The video can't be decoded.") }
        reader.add(output)
        guard reader.startReading() else { throw RecordingError("The video can't be decoded.") }
        defer { reader.cancelReading() }

        // Written beside `out` and put in its place only once finished, so a failure leaves any
        // file already there (even the video itself) as it was.
        var written = 0
        try await AtomicFile.write(to: out) { temp in
            guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.gif.identifier as CFString, plan.runs.count, nil) else {
                throw RecordingError("The GIF file couldn't be made.")
            }
            CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            var index = 0
            for (n, run) in plan.runs.enumerated() {
                // Decoded frames come in presentation order: skip to the one this image shows.
                var frame: CVPixelBuffer?
                while index <= run.frame {
                    guard let s = output.copyNextSampleBuffer() else { break }
                    if CMSampleBufferGetNumSamples(s) == 0 { continue }
                    if index == run.frame { frame = s.imageBuffer }
                    index += 1
                }
                guard let frame, let image = scaled(frame, to: plan.size) else { throw RecordingError("A frame couldn't be decoded.") }
                let delay = plan.delays[n]
                CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                                                         kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
                written += 1
                progress?(Double(written) / Double(plan.runs.count))
                try Task.checkCancellation()
            }
            guard CGImageDestinationFinalize(dest) else { throw RecordingError("The GIF couldn't be written.") }
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        return GIFResult(frames: written, bytes: bytes, width: plan.size.width, height: plan.size.height)
    }

    /// About how big the GIF would be: three of its images encoded on their own, scaled to the
    /// number of images. Quick enough to follow the trim window's settings as they change.
    public static func estimate(video url: URL, options: GIFOptions) async throws -> (bytes: Int, frames: Int) {
        let plan = try await plan(url, options)
        let generator = AVAssetImageGenerator(asset: plan.asset)
        generator.maximumSize = CGSize(width: plan.size.width, height: plan.size.height)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let picks = Array(Set([0, plan.runs.count / 2, plan.runs.count - 1])).sorted()
        var total = 0, sampled = 0
        for i in picks {
            let t = plan.frameTimes[plan.runs[i].frame]
            guard let (cg, _) = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 90_000)),
                  let image = redraw(cg, to: plan.size) else { continue }
            let data = NSMutableData()
            guard let d = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(d, image, nil)
            guard CGImageDestinationFinalize(d) else { continue }
            total += data.length
            sampled += 1
        }
        guard sampled > 0 else { throw RecordingError("The video can't be decoded.") }
        // Each lone GIF repeats a header of about 800 bytes the real file has once.
        let perImage = max(1, total / sampled - 800)
        return (800 + perImage * plan.runs.count, plan.runs.count)
    }

    /// `buffer` (BGRA) drawn at `size`, smoothly scaled.
    static func scaled(_ buffer: CVPixelBuffer, to size: (width: Int, height: Int)) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let src = CGContext(data: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let image = src.makeImage() else { return nil }
        // Drawn while the buffer is still locked, into memory the new image owns.
        return redraw(image, to: size)
    }

    static func redraw(_ image: CGImage, to size: (width: Int, height: Int)) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return ctx.makeImage()
    }
}

/// MP4 export from a recording: a part of it and, if asked, without its sound. The frames are
/// copied, not encoded again, so it takes moments and loses nothing.
public enum VideoExporter {
    public static func export(_ url: URL, to out: URL, start: Double? = nil, end: Double? = nil, mute: Bool = false) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let s = min(max(0, start ?? 0), duration), e = min(duration, max(s, end ?? duration))
        let range = CMTimeRange(start: CMTime(seconds: s, preferredTimescale: 90_000), end: CMTime(seconds: e, preferredTimescale: 90_000))
        let comp = AVMutableComposition()
        var kinds: [AVMediaType] = [.video]
        if !mute { kinds.append(.audio) }
        for kind in kinds {
            for track in try await asset.loadTracks(withMediaType: kind) {
                guard let t = comp.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try t.insertTimeRange(range, of: track, at: .zero)
                if kind == .video { t.preferredTransform = try await track.load(.preferredTransform) }
            }
        }
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw RecordingError("The video can't be exported.")
        }
        // Exported beside `out` and swapped in only on success: `out` may be the recording
        // itself (the trim window offers its folder and name), which is read until the end.
        try await AtomicFile.write(to: out) { temp in
            do {
                try await session.export(to: temp, as: .mp4)
            } catch {
                throw RecordingError("The video couldn't be exported (\(error.localizedDescription)).")
            }
        }
    }

    /// The video's duration, its pixel size and whether it has sound.
    public static func info(_ url: URL) async throws -> (duration: Double, width: Int, height: Int, hasAudio: Bool) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let size = try await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize) ?? .zero
        let audio = try await asset.loadTracks(withMediaType: .audio)
        return (duration, Int(size.width), Int(size.height), !audio.isEmpty)
    }
}

/// Writes a file without ever losing the one it replaces: the content goes to a hidden file beside
/// `out`, which takes `out`'s place in one step only when writing succeeded. A failure (or a
/// cancelled task) removes the partial file and leaves whatever was at `out` untouched, so `out`
/// can even be the file being read from.
public enum AtomicFile {
    public static func write(to out: URL, _ body: (URL) async throws -> Void) async throws {
        let temp = temporaryURL(beside: out)
        do {
            try await body(temp)
            try Task.checkCancellation()
            try replace(out, with: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// `write`, for work that doesn't wait (a plain copy).
    public static func writeNow(to out: URL, _ body: (URL) throws -> Void) throws {
        let temp = temporaryURL(beside: out)
        do {
            try body(temp)
            try replace(out, with: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// A hidden, unused name in `out`'s folder, with `out`'s extension (exporters pick the format by it).
    static func temporaryURL(beside out: URL) -> URL {
        let ext = out.pathExtension
        let name = ".\(out.deletingPathExtension().lastPathComponent).inlay-\(UUID().uuidString.prefix(8))"
        return out.deletingLastPathComponent().appending(path: ext.isEmpty ? name : "\(name).\(ext)")
    }

    /// Puts `temp` at `out` in one step, replacing what is there.
    static func replace(_ out: URL, with temp: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: out.path) else { return try fm.moveItem(at: temp, to: out) }
        do {
            _ = try fm.replaceItemAt(out, withItemAt: temp)
        } catch {
            // Some volumes can't swap files; rename(2) still replaces in one step on the same volume.
            guard rename(temp.path, out.path) == 0 else { throw error }
        }
    }
}
