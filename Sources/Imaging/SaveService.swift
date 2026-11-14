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

    /// Writes the image and returns its URL. Name collisions get `-2`, `-3`, … suffixes.
    public func save(_ image: CGImage, scale: CGFloat, date: Date) async throws -> URL {
        let service = self
        return try await Task.detached(priority: .userInitiated) {
            try service.saveSync(image, scale: scale, date: date)
        }.value
    }

    private func saveSync(_ image: CGImage, scale: CGFloat, date: Date) throws -> URL {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue,
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw SaveError.folderUnavailable(folder)
        }
        let concrete = ImageEncoder.resolvedFormat(format, for: image)
        let data: Data
        do {
            data = try ImageEncoder.encode(image, as: concrete, downscaleTo1x: downscaleTo1x, scale: scale)
        } catch {
            throw SaveError.encodeFailed
        }
        let base = FileNameTemplate.render(template, date: date, timeZone: .current)
        let url = uniqueURL(base: base, ext: concrete.fileExtension)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw SaveError.writeFailed(error.localizedDescription)
        }
        return url
    }

    private func uniqueURL(base: String, ext: String) -> URL {
        var url = folder.appending(path: "\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(base)-\(n).\(ext)")
            n += 1
        }
        return url
    }
}
