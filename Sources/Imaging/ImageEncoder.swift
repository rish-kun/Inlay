import CoreGraphics
import Foundation
import ImageIO
import os

public enum ImageEncoderError: Error, Equatable {
    case encodeFailed
}

public enum ImageEncoder {
    /// More distinct (5-bit quantised) colours than this in a 64×64 sample
    /// means photographic content. Tunable (spec §9).
    static let photoColorThreshold = 1_500

    /// The concrete format to write; never returns `.auto`.
    public static func resolvedFormat(_ format: SaveFormat, for image: CGImage) -> SaveFormat {
        guard format == .auto else { return format }
        var seen = Set<UInt16>()
        for p in PixelReader.downsample(image, to: 64) {
            seen.insert(UInt16(p.r >> 3) << 10 | UInt16(p.g >> 3) << 5 | UInt16(p.b >> 3))
        }
        return seen.count > photoColorThreshold ? .heic : .png
    }

    /// The encoded bytes, in memory. For small images only: encoding into a data buffer leaves the
    /// encoded size behind in the footprint on every call, so captures go through `write` instead.
    public static func encode(_ image: CGImage, as format: SaveFormat, downscaleTo1x: Bool, scale: CGFloat) throws -> Data {
        let concrete = resolvedFormat(format, for: image)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, concrete.utType.identifier as CFString, 1, nil) else {
            throw ImageEncoderError.encodeFailed
        }
        try finish(dest, image, concrete, downscaleTo1x: downscaleTo1x, scale: scale)
        return data as Data
    }

    /// Encodes straight into the file at `url`, never holding the encoded bytes in memory. It's
    /// written beside `url` and renamed into place (replacing what was there), so nobody sees half
    /// a file. Returns the concrete format written.
    /// `replace: false`: see `placeAtomically`.
    @discardableResult
    public static func write(_ image: CGImage, as format: SaveFormat, downscaleTo1x: Bool, scale: CGFloat, to url: URL,
                             replace: Bool = true) throws -> SaveFormat {
        let concrete = resolvedFormat(format, for: image)
        try placeAtomically(at: url, replace: replace) { temp in
            guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, concrete.utType.identifier as CFString, 1, nil) else {
                throw ImageEncoderError.encodeFailed
            }
            try finish(dest, image, concrete, downscaleTo1x: downscaleTo1x, scale: scale)
        }
        return concrete
    }

    /// Runs `make` on a hidden name beside `url`, then renames it to `url`; the hidden file goes on failure.
    /// `replace: false` never replaces a file that's there (even one made meanwhile): `CocoaError(.fileWriteFileExists)`.
    public static func placeAtomically(at url: URL, replace: Bool = true, _ make: (URL) throws -> Void) throws {
        let temp = temporaryURL(beside: url)
        do {
            try make(temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        do {
            try commit(temp, to: url, replace: replace)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// The hidden name a file for `url` is written under before `commit`.
    public static func temporaryURL(beside url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
    }

    /// Renames the finished `temp` to `url` in one step. Without `replace` it's exclusive
    /// (`RENAME_EXCL`): if anything is at `url` by then, nothing is replaced and it throws
    /// `CocoaError(.fileWriteFileExists)`. On failure `temp` is left for the caller (to try another
    /// name, or delete).
    public static func commit(_ temp: URL, to url: URL, replace: Bool) throws {
        let ok = replace ? rename(temp.path, url.path) == 0 : renamex_np(temp.path, url.path, UInt32(RENAME_EXCL)) == 0
        guard ok else {
            let e = errno
            if e == EEXIST { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path]) }
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path, NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO)])
        }
    }

    private static func finish(_ dest: CGImageDestination, _ image: CGImage, _ concrete: SaveFormat, downscaleTo1x: Bool, scale: CGFloat) throws {
        // JPEG has no alpha: transparent pixels (an extended canvas) go white, not black.
        let flatten = concrete == .jpeg && hasAlpha(image)
        let source = (downscaleTo1x && scale > 1) || flatten ? try downscale(image, by: downscaleTo1x ? max(scale, 1) : 1, onto: flatten ? .white : nil) : image
        var props: [CFString: Any] = [:]
        switch concrete {
        case .jpeg: props[kCGImageDestinationLossyCompressionQuality] = 0.9
        case .heic: props[kCGImageDestinationLossyCompressionQuality] = 0.85
        case .png, .auto: break
        }
        CGImageDestinationAddImage(dest, source, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageEncoderError.encodeFailed }
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    /// `image` scaled down by `scale` (1: same size), over `background` if given (then opaque).
    private static func downscale(_ image: CGImage, by scale: CGFloat, onto background: CGColor? = nil) throws -> CGImage {
        let w = max(1, Int((CGFloat(image.width) / scale).rounded()))
        let h = max(1, Int((CGFloat(image.height) / scale).rounded()))
        let space = rgbColorSpace(for: image)
        let alpha: CGImageAlphaInfo = background == nil ? .premultipliedLast : .noneSkipLast
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: alpha.rawValue) else {
            throw ImageEncoderError.encodeFailed
        }
        if let background {
            ctx.setFillColor(background)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw ImageEncoderError.encodeFailed }
        return out
    }
}

/// One PNG encode of an image, shared by everything that wants it (Copy, Save, Restore Previous,
/// pastes): made on first use, into a file in Inlay's own Caches folder that goes when the last
/// user lets go (or at quit, see `discard`). Whoever asks while it's being made waits for it, and
/// lends the encoder their priority. The image (or whatever `render` holds to make it) is let go
/// once encoded. A paste never encodes on its own thread: see `pngData(waitingAtMost:)`.
public final class SharedPNG: Sendable {
    private enum State { case pending(@Sendable () -> CGImage?), done(URL?) }
    private let state: OSAllocatedUnfairLock<State>
    private let url: URL

    /// `render` makes the image when it's first needed: a composed export, say, made off the main
    /// thread.
    public init(render: @escaping @Sendable () -> CGImage?) {
        state = OSAllocatedUnfairLock(initialState: .pending(render))
        url = Self.directory.appending(path: "snapline-\(getpid())-\(UUID().uuidString).png")
    }

    public convenience init(_ image: CGImage) { self.init { image } }

    /// `~/Library/Caches/<bundle id>/Clipboard`: the system's temporary-file cleanup leaves it
    /// alone, so the file behind a paste promise lasts as long as the promise.
    public static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "Clipboard")
    }

    /// The PNG file, encoded on the first call; nil if the image couldn't be made or encoded.
    public func file() -> URL? {
        state.withLockUnchecked { s in
            switch s {
            case .done(let u): return u
            case .pending(let render):
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let written = render().map { (try? ImageEncoder.write($0, as: .png, downscaleTo1x: false, scale: 1, to: url)) != nil } ?? false
                s = .done(written ? url : nil)
                return written ? url : nil
            }
        }
    }

    /// Whether the encode has run (successfully or not); false while it runs.
    public var isFinished: Bool { state.withLockIfAvailableUnchecked { if case .done = $0 { true } else { false } } ?? false }

    /// For a paste (on the main thread): the PNG's bytes, mapped from its file, so clean pages that
    /// never count in the footprint. The encode runs on a user-interactive thread (which lends its
    /// priority to one already running elsewhere) while the caller waits, at most `timeout` (nil
    /// after that), never holding the encode's lock.
    public func pngData(waitingAtMost timeout: TimeInterval) -> Data? {
        let result = OSAllocatedUnfairLock<URL?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let url = file()
            result.withLock { $0 = url }
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return result.withLock { $0 }.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
    }

    /// At quit, once the pasteboard holds the bytes: the file goes now (the process won't be there
    /// to delete it later), and nothing is encoded afterwards. One still being made is left for the
    /// next launch's `sweepStaleFiles`.
    public func discard() {
        _ = state.withLockIfAvailableUnchecked { s in
            try? FileManager.default.removeItem(at: url)
            s = .done(nil)
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// At launch: deletes the files (and half-written ones) that Inlay processes no longer
    /// running left in `folders`. A running one's (the self-test app beside the real one, say) may
    /// still back a paste, so they stay. Files named without a process id (from versions before
    /// the Clipboard folder) always go.
    public static func sweepStaleFiles(in folders: [URL]) {
        let fm = FileManager.default
        for folder in folders {
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? [] {
                let name = file.lastPathComponent, bare = name.hasPrefix(".") ? name.dropFirst() : Substring(name)
                guard bare.hasPrefix("snapline-"), name.hasSuffix(".png") || name.hasSuffix(".tmp"),
                      (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                if let pid = bare.split(separator: "-", maxSplits: 2).dropFirst().first.flatMap({ Int32($0) }),
                   kill(pid, 0) == 0 || errno == EPERM { continue }
                try? fm.removeItem(at: file)
            }
        }
    }
}
