import CoreGraphics
import Foundation
import os

/// Runs recognition in a short-lived helper process (Snapline's own binary with
/// `--ocr-helper`), so Vision's models — 65–100 MB once loaded — never stay in the app.
/// The image travels over a pipe (nothing touches the disk) and one JSON line comes back.
public enum OCRProcess {
    /// A request: a header line of JSON, then the raw BGRA pixels.
    struct Header: Codable, Equatable {
        enum Kind: String, Codable { case text, words }
        var kind: Kind
        var width: Int
        var height: Int
        var language: String?
    }

    struct Reply: Codable, Equatable {
        struct Line: Codable, Equatable { var text: String; var box: CGRect }
        var lines: [Line] = []
        var codes: [String] = []
        var words: [CGRect] = []
    }

    /// Text and codes in `image`; in-process if the helper can't be started.
    public static func recognize(_ image: CGImage, language: String?) async -> RecognitionResult {
        guard let reply = await run(Header(kind: .text, width: image.width, height: image.height, language: language), image: image) else {
            return await Recognizer.recognize(image, language: language)
        }
        return RecognitionResult(lines: reply.lines.map { TextLine(text: $0.text, box: $0.box) }, codes: reply.codes)
    }

    /// Word boxes inside `rect` of `image` (image pixels); only that region is sent.
    public static func wordBoxes(_ image: CGImage, in rect: CGRect) async -> [CGRect] {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isNull, r.width >= 4, r.height >= 4, let crop = image.cropping(to: r) else { return [] }
        guard let reply = await run(Header(kind: .words, width: crop.width, height: crop.height, language: nil), image: crop) else {
            return await Recognizer.wordBoxes(image, in: rect)
        }
        return reply.words.map { $0.offsetBy(dx: r.minX, dy: r.minY) }
    }

    // MARK: Client

    private static func run(_ header: Header, image: CGImage) async -> Reply? {
        guard let exe = Bundle.main.executableURL, Bundle.main.bundleURL.pathExtension == "app",
              let request = Request(header, image: image) else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<Reply?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = exe
                p.arguments = ["--ocr-helper"]
                let input = Pipe(), output = Pipe()
                p.standardInput = input
                p.standardOutput = output
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: nil); return }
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
                let line = buffer.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first.map { Data($0) } ?? Data()
                cont.resume(returning: try? JSONDecoder().decode(Reply.self, from: line))
            }
        }
    }

    /// A header line plus BGRA pixels, drawn into a VM-backed context and written straight
    /// from it: no Data copies of a 33 MB capture (malloc kept those pages after use).
    final class Request: @unchecked Sendable {
        let head: Data
        let ctx: CGContext

        init?(_ header: Header, image: CGImage) {
            let w = header.width, h = header.height
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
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

    static func decode(_ data: Data) -> (Header, CGImage)? {
        guard let nl = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = try? JSONDecoder().decode(Header.self, from: data[data.startIndex..<nl]) else { return nil }
        let pixels = data[(nl + 1)...]
        let w = header.width, h = header.height
        guard w > 0, h > 0, pixels.count == w * h * 4, let provider = CGDataProvider(data: Data(pixels) as CFData),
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
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let reply = await handle(data)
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
        guard let (header, image) = decode(data) else { return Reply() }
        switch header.kind {
        case .text:
            let r = await Recognizer.recognize(image, language: header.language)
            return Reply(lines: r.lines.map { Reply.Line(text: $0.text, box: $0.box) }, codes: r.codes)
        case .words:
            return Reply(words: await Recognizer.wordBoxes(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)))
        }
    }
}
