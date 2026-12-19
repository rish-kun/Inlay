import Annotations
import AVFoundation
import Imaging

/// The editor's export inputs, frozen before leaving the main thread.
public struct AnimationSource: Sendable {
    let base: CGImage
    let document: EditorDocument
    let assets: ImageAssets
    let wallpaper: CGImage?
    let extended: ExtendedCanvas
    let edges: EdgeFill?
    let effected: CGImage?

    public init(base: CGImage, document: EditorDocument, assets: ImageAssets = ImageAssets(), wallpaper: CGImage? = nil,
                extended: ExtendedCanvas = .transparent, edges: EdgeFill? = nil, effected: CGImage? = nil) {
        self.base = base
        self.document = document
        self.assets = assets.snapshot(document.annotations.compactMap { if case .image(let id, _) = $0.shape { id } else { nil } })
        self.wallpaper = wallpaper
        self.extended = extended
        self.edges = edges
        self.effected = effected
    }

    fileprivate func render(_ frame: AnimationPlan.Frame, picture: CGImage, size: CVImageSize,
                            pool: CVMutablePixelBuffer.Pool) throws -> CVReadOnlyPixelBuffer {
        var pixel = try pool.makeMutablePixelBuffer()
        try pixel.accessUnsafeMutableRawPlaneBytes { planes in
            guard let plane = planes.first, let data = plane.bytes.baseAddress,
                  let ctx = CGContext(data: data, width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: plane.properties.bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { throw RecordingError("Couldn't draw a video frame.") }
            let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            ctx.clear(bounds)
            Exporter.render(base: base, document: document, scale: document.scale, assets: assets, wallpaper: wallpaper,
                            extended: extended, edges: edges, effected: picture, frame: frame, in: ctx)
            // Flatten transparent pixels onto white, as for JPEG.
            ctx.setBlendMode(.destinationOver)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(bounds)
        }
        return CVReadOnlyPixelBuffer(pixel)
    }
}

public enum AnimationExporter {
    public enum Format: String, Sendable {
        case mp4, gif
        public var fps: Int { self == .gif ? 15 : 30 }
        var width: Int { self == .gif ? 800 : 1920 }
    }

    public struct Result: Sendable {
        public let width: Int
        public let height: Int
        public let duration: Double
    }

    /// Keep the aspect ratio even on a long scrolling capture. H.264 needs even dimensions.
    static func size(_ size: CGSize, format: Format) -> CVImageSize {
        let k = min(1, CGFloat(format.width) / size.width, 3840 / size.height)
        func even(_ n: CGFloat) -> Int { max(2, Int((n * k / 2).rounded()) * 2) }
        return CVImageSize(width: even(size.width), height: even(size.height))
    }

    @concurrent
    public static func export(_ source: AnimationSource, to url: URL, format: Format, zoom: Bool = true, speed: AnimationPlan.Speed = .normal,
                              progress: (@Sendable (Double) -> Void)? = nil) async throws -> Result {
        try Task.checkCancellation()
        let doc = source.document, output = doc.outputSize
        guard output.width > 0, output.height > 0 else { throw RecordingError("The screenshot is empty.") }
        let size = size(output, format: format), fps = format.fps
        let plan = AnimationPlan(document: doc, zoom: zoom, speed: speed)
        let frames = Int((plan.duration * Double(fps)).rounded(.up))
        let result = Result(width: size.width, height: size.height, duration: Double(frames) / Double(fps))
        if format == .gif {
            // Use the recording encoder, including its hold coalescing and GIF delay rounding.
            let video = FileManager.default.temporaryDirectory.appending(path: "inlay-\(UUID()).mp4")
            defer { try? FileManager.default.removeItem(at: video) }
            try await writeVideo(source, plan, size, fps, frames, to: video, compact: true) { progress?($0 * 0.5) }
            _ = try await GIFEncoder.encode(video: video, to: url, options: GIFOptions(fps: fps, width: format.width)) {
                progress?(0.5 + $0 * 0.5)
            }
        } else {
            try await AtomicFile.write(to: url) { temp in
                try await writeVideo(source, plan, size, fps, frames, to: temp, compact: false, progress: progress)
            }
        }
        return result
    }

    private static func writeVideo(_ source: AnimationSource, _ plan: AnimationPlan, _ size: CVImageSize, _ fps: Int, _ frames: Int,
                                   to url: URL, compact: Bool, progress: (@Sendable (Double) -> Void)?) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: fps, AVVideoAllowFrameReorderingKey: false,
                AVVideoAverageBitRateKey: max(2_000_000, size.width * size.height * fps / 8),
            ] as [String: Any],
        ])
        guard writer.canAdd(input) else { throw RecordingError("Can't write an H.264 video at this size.") }
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA), size: size)
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = receiver.pixelBufferPool else { throw RecordingError("Can't allocate video frames.") }
        let doc = source.document
        let picture = source.effected ?? Exporter.picture(base: source.base, document: doc, scale: doc.scale)
        var previous: AnimationPlan.Frame?
        var buffer: CVReadOnlyPixelBuffer?
        func time(_ i: Int) -> CMTime { CMTime(value: Int64(i), timescale: Int32(fps)) }
        for i in 0..<frames {
            try Task.checkCancellation()
            let frame = plan.frame(at: Double(i) / Double(fps))
            if frame != previous {
                buffer = try autoreleasepool {
                    try source.render(frame, picture: picture, size: size, pool: pool)
                }
            }
            // The receiver suspends until the encoder is ready. The GIF intermediate only
            // needs timestamps where something changes and a final sample to mark the end.
            if let buffer, !compact || frame != previous || i == frames - 1 {
                try await receiver.append(buffer, with: time(i))
            }
            previous = frame
            progress?(Double(i + 1) / Double(frames))
        }
        writer.endSession(atSourceTime: time(frames))
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? RecordingError("Couldn't finish the animation.") }
    }
}
