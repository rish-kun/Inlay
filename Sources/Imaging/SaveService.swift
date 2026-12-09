import CoreGraphics
import Foundation

public enum SaveError: Error, Equatable {
    case folderUnavailable(URL)
    case encodeFailed
    case writeFailed(String)
}

/// Encodes and writes screenshots off the main thread.
public struct SaveService: Sendable {
    public let folder: URL
    public let template: String
    public let format: SaveFormat
    public let downscaleTo1x: Bool

    public init(folder: URL, template: String, format: SaveFormat, downscaleTo1x: Bool) {
        self.folder = folder
        self.template = template
        self.format = format
        self.downscaleTo1x = downscaleTo1x
    }

    /// Writes the image and returns its URL. Name collisions get `-2`, `-3`, … suffixes. `png`: the
    /// capture's PNG, already encoded for Copy or Restore Previous, copied when a PNG of it is what's
    /// wanted (on APFS a clone: no second encode, no second copy on disk).
    /// `cancellable`: cancelling the calling task before the file is in place leaves nothing behind
    /// (`CancellationError`); the command line's saves are.
    public func save(_ image: CGImage, scale: CGFloat, date: Date, png: SharedPNG? = nil, cancellable: Bool = false) async throws -> URL {
        let service = self
        let cancelled = CancelFlag()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try service.saveSync(image, scale: scale, date: date, png: png, cancelled: cancellable ? { cancelled.isSet } : { false })
            }.value
        } onCancel: {
            cancelled.set()
        }
    }

    private func saveSync(_ image: CGImage, scale: CGFloat, date: Date, png: SharedPNG?, cancelled: () -> Bool) throws -> URL {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue,
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw SaveError.folderUnavailable(folder)
        }
        let concrete = ImageEncoder.resolvedFormat(format, for: image)
        let base = FileNameTemplate.render(template, date: date, timeZone: .current)
        var url = uniqueURL(base: base, ext: concrete.fileExtension)
        // Straight into the file: encoding into memory first would leave its size in the footprint.
        let encoded = concrete == .png && !(downscaleTo1x && scale > 1) ? png?.file() : nil
        let temp = ImageEncoder.temporaryURL(beside: url)
        defer { try? FileManager.default.removeItem(at: temp) }   // gone already once it's renamed into place
        do {
            if let encoded {
                try FileManager.default.copyItem(at: encoded, to: temp)
            } else {
                try ImageEncoder.write(image, as: concrete, downscaleTo1x: downscaleTo1x, scale: scale, to: temp)
            }
            if cancelled() { throw CancellationError() }
            // Exclusive: a file that took the name meanwhile is never replaced; the next free name is used.
            var placed = false
            for _ in 0..<64 where !placed {
                do {
                    try ImageEncoder.commit(temp, to: url, replace: false)
                    placed = true
                } catch let e as CocoaError where e.code == .fileWriteFileExists {
                    // Taken (by a file, or a link `fileExists` doesn't see): the next free name.
                    let next = uniqueURL(base: base, ext: concrete.fileExtension, after: url)
                    guard next != url else { throw e }
                    url = next
                }
            }
            guard placed else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path]) }
        } catch ImageEncoderError.encodeFailed {
            throw SaveError.encodeFailed
        } catch let e as CancellationError {
            throw e
        } catch {
            throw SaveError.writeFailed(error.localizedDescription)
        }
        return url
    }

    /// The first free name, `base.ext` then `base-2.ext`, …; past `after` when given (a name found taken).
    private func uniqueURL(base: String, ext: String, after taken: URL? = nil) -> URL {
        var url = folder.appending(path: "\(base).\(ext)")
        var n = 2
        var passed = taken == nil
        while n < 100_000, !passed || FileManager.default.fileExists(atPath: url.path) {
            if url == taken { passed = true }
            url = folder.appending(path: "\(base)-\(n).\(ext)")
            n += 1
        }
        return url
    }
}

/// Set once, from any thread.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
