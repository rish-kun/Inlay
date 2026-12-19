import CoreGraphics
import Foundation
import os

/// Runs recognition in a short-lived helper process (Inlay's own binary with
/// `--ocr-helper`), so Vision's models — 65–100 MB once loaded — never stay in the app.
/// The image travels over a pipe (nothing touches the disk) and one JSON line comes back.
public enum OCRProcess {
    /// A request: a header line of JSON, then the raw BGRA pixels.
    struct Header: Codable, Equatable {
        enum Kind: String, Codable { case text, words, sensitive }
        var kind: Kind
        var width: Int
        var height: Int
        var language: String?
        /// `sensitive`: the `SensitiveKind` raw values to look for.
        var kinds: [String]?
    }

    struct Reply: Codable, Equatable {
        struct Line: Codable, Equatable { var text: String; var box: CGRect }
        var lines: [Line] = []
        var codes: [String] = []
        var words: [CGRect] = []
        var findings: [SensitiveFinding] = []
        /// `sensitive`: Vision couldn't read the image (an empty `findings` then means nothing).
        var unreadable = false
    }

    enum Outcome {
        /// No helper possible (not running from an app bundle, e.g. tests): work in-process.
        case unavailable
        /// The helper failed, hung (stopped after the time limit) or answered garbage.
        case failed
        case reply(Reply)
    }

    /// Text and codes in `image`; in-process only if no helper can exist.
    public static func recognize(_ image: CGImage, language: String?) async -> RecognitionResult {
        switch await run(Header(kind: .text, width: image.width, height: image.height, language: language), image: image, limit: .seconds(60)) {
        case .unavailable: return await Recognizer.recognize(image, language: language)
        case .failed: return RecognitionResult(lines: [], codes: [])
        case .reply(let reply): return RecognitionResult(lines: reply.lines.map { TextLine(text: $0.text, box: $0.box) }, codes: reply.codes)
        }
    }

    /// Word boxes inside `rect` of `image` (image pixels); only that region is sent.
    public static func wordBoxes(_ image: CGImage, in rect: CGRect) async -> [CGRect] {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isNull, r.width >= 4, r.height >= 4, let crop = image.cropping(to: r) else { return [] }
        // A first-time accurate-model compile can take a while; allow for it.
        switch await run(Header(kind: .words, width: crop.width, height: crop.height, language: nil), image: crop, limit: .seconds(120)) {
        case .unavailable: return await Recognizer.wordBoxes(image, in: rect)
        case .failed: return []
        case .reply(let reply): return reply.words.map { $0.offsetBy(dx: r.minX, dy: r.minY) }
        }
    }

    /// Sensitive text of `kinds` in `image` (auto-redaction), each with its padded box in image pixels.
    /// The text travels over the helper's pipe only; nothing touches the disk. Nil when the image
    /// couldn't be read (the helper failed, hung or Vision refused), never an empty "all clear".
    public static func sensitiveFindings(_ image: CGImage, kinds: Set<SensitiveKind>) async -> [SensitiveFinding]? {
        guard !kinds.isEmpty else { return [] }
        let header = Header(kind: .sensitive, width: image.width, height: image.height, language: nil, kinds: kinds.map(\.rawValue).sorted())
        switch await run(header, image: image, limit: .seconds(120)) {
        case .unavailable: return await Recognizer.sensitiveFindings(image, kinds: kinds)
        case .failed: return nil
        case .reply(let reply): return reply.unreadable ? nil : reply.findings
        }
    }

    // MARK: Client

    private static func run(_ header: Header, image: CGImage, limit: Duration) async -> Outcome {
        guard let exe = Bundle.main.executableURL, Bundle.main.bundleURL.pathExtension == "app" else { return .unavailable }
        guard let request = Request(header, image: image) else { return .failed }
        if Task.isCancelled { return .failed }
        // Cancelling the calling task stops the helper; its closed pipe then ends the read below.
        let running = RunningHelper()
        return await withTaskCancellationHandler {
          await withCheckedContinuation { (cont: CheckedContinuation<Outcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = exe
                p.arguments = ["--ocr-helper"]
                let input = Pipe(), output = Pipe()
                p.standardInput = input
                p.standardOutput = output
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: .failed); return }
                running.started(p)
                // A hung helper is stopped; its closed pipe then ends the read below.
                let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(limit.components.seconds * 1000)), execute: watchdog)
                // Write on another thread so a full pipe can't deadlock with our read.
                DispatchQueue.global(qos: .userInitiated).async {
                    request.write(to: input.fileHandleForWriting)
                    try? input.fileHandleForWriting.close()
                }
                // One reply line; the helper may keep running afterwards to finish a model compile.
                var buffer = Data()
                let reader = output.fileHandleForReading
                while let chunk = try? reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
                    buffer.append(chunk)
                    if buffer.contains(UInt8(ascii: "\n")) { break }
                }
                watchdog.cancel()
                let line = buffer.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first.map { Data($0) } ?? Data()
                cont.resume(returning: (try? JSONDecoder().decode(Reply.self, from: line)).map { .reply($0) } ?? .failed)
            }
          }
        } onCancel: {
            running.cancel()
        }
    }

    /// The helper process of one request, for cancelling it from another thread.
    final class RunningHelper: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func started(_ p: Process) {
            let stop = lock.withLock { () -> Bool in
                process = p
                return cancelled
            }
            if stop, p.isRunning { p.terminate() }
        }

        func cancel() {
            let p = lock.withLock { () -> Process? in
                cancelled = true
                return process
            }
            if let p, p.isRunning { p.terminate() }
        }
    }

    /// A header line plus BGRA pixels, drawn into a VM-backed context and written straight
    /// from it: no Data copies of a 33 MB capture (malloc kept those pages after use).
    final class Request: @unchecked Sendable {
        let head: Data
        let ctx: CGContext

        init?(_ header: Header, image: CGImage) {
            let w = header.width, h = header.height
            guard OCRProcess.validDimensions(width: w, height: h),
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                  var head = try? JSONEncoder().encode(header) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            head.append(UInt8(ascii: "\n"))
            self.head = head
            self.ctx = ctx
        }

        var pixels: Data {
            Data(bytesNoCopy: ctx.data!, count: ctx.bytesPerRow * ctx.height, deallocator: .none)
        }

        func write(to handle: FileHandle) {
            try? handle.write(contentsOf: head)
            try? handle.write(contentsOf: pixels)
        }
    }

    /// The whole request as one Data (tests only).
    static func encode(_ header: Header, image: CGImage) -> Data? {
        guard let r = Request(header, image: image) else { return nil }
        return r.head + r.pixels
    }

    /// The largest image a request may carry (a 16K × 16K capture); a header asking for more is
    /// refused before anything is allocated.
    static let maxPixels = 16_384 * 16_384

    /// Checks dimensions before any multiplication, since malformed helper input is untrusted.
    static func validDimensions(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maxPixels / height
    }

    /// An image over `pixels` (BGRA, `width * 4` bytes a row), freed with the image: no copy.
    static func image(_ header: Header, pixels: UnsafeMutableRawPointer) -> CGImage? {
        let w = header.width, h = header.height
        guard OCRProcess.validDimensions(width: w, height: h) else { pixels.deallocate(); return nil }
        guard let provider = CGDataProvider(dataInfo: pixels, data: pixels, size: w * h * 4,
                                            releaseData: { info, _, _ in info?.deallocate() }) else {
            pixels.deallocate()
            return nil
        }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Reads one request from `fd` straight into a buffer of the pixels' exact size: the header
    /// line first, then the pixels, with no growing buffer and no second copy (a 5K capture is
    /// 59 MB; reading it whole and then copying the pixels out tripled that at the helper's peak).
    static func readRequest(from fd: Int32) -> (Header, CGImage)? {
        var head = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        var newline: Int?
        while newline == nil {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { return nil }
            head.append(contentsOf: chunk[..<n])
            newline = head.firstIndex(of: UInt8(ascii: "\n"))
            if newline == nil, head.count > 64 * 1024 { return nil }
        }
        guard let nl = newline, let header = try? JSONDecoder().decode(Header.self, from: head[..<nl]),
              validDimensions(width: header.width, height: header.height) else { return nil }
        let size = header.width * header.height * 4
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        // What came with the header line.
        let early = head[(nl + 1)...].prefix(size)
        if !early.isEmpty { early.withUnsafeBytes { pixels.copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        var filled = early.count
        while filled < size {
            let n = read(fd, pixels + filled, size - filled)
            guard n > 0 else { pixels.deallocate(); return nil }
            filled += n
        }
        return image(header, pixels: pixels).map { (header, $0) }
    }

    static func decode(_ data: Data) -> (Header, CGImage)? {
        guard let nl = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = try? JSONDecoder().decode(Header.self, from: data[data.startIndex..<nl]) else { return nil }
        let pixels = data[(nl + 1)...]
        let w = header.width, h = header.height
        guard validDimensions(width: w, height: h), pixels.count == w * h * 4, let provider = CGDataProvider(data: Data(pixels) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return (header, img)
    }

    // MARK: Helper

    /// The helper's whole life: read one request, answer, wait for any background model
    /// compile to finish (so the next run is fast), exit.
    public static func serveAndExit() -> Never {
        let request = readRequest(from: STDIN_FILENO)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let reply = if let (header, image) = request { await handle(header, image: image) } else { Reply(unreadable: true) }
            var out = (try? JSONEncoder().encode(reply)) ?? Data("{}".utf8)
            out.append(UInt8(ascii: "\n"))
            FileHandle.standardOutput.write(out)
            try? FileHandle.standardOutput.close()
            await Recognizer.waitForPendingWork(limit: .seconds(180))
            done.signal()
        }
        done.wait()
        exit(0)
    }

    static func handle(_ data: Data) async -> Reply {
        guard let (header, image) = decode(data) else { return Reply(unreadable: true) }
        return await handle(header, image: image)
    }

    static func handle(_ header: Header, image: CGImage) async -> Reply {
        switch header.kind {
        case .text:
            let r = await Recognizer.recognize(image, language: header.language)
            return Reply(lines: r.lines.map { Reply.Line(text: $0.text, box: $0.box) }, codes: r.codes)
        case .words:
            return Reply(words: await Recognizer.wordBoxes(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)))
        case .sensitive:
            let kinds = Set((header.kinds ?? []).compactMap(SensitiveKind.init(rawValue:)))
            let found = await Recognizer.sensitiveFindings(image, kinds: kinds)
            return Reply(findings: found ?? [], unreadable: found == nil)
        }
    }
}
