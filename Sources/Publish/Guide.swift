import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A step-by-step guide: a title and numbered steps, each a capture (as annotated) and a caption.
// Kept on disk until deleted, one folder per guide:
//
//   Guides/<id>/guide.json            the title and the steps, in order
//   Guides/<id>/<step uuid>/image.png       what the step shows (annotations drawn in)
//   Guides/<id>/<step uuid>/original.png    the capture as taken, once the step has been edited
//   Guides/<id>/<step uuid>/document.json   the editor's document, so annotations stay editable
//
// The store does file work only; `GuideCenter` keeps the model and decides when to write.

/// One numbered step.
public struct GuideStep: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var caption: String
    public var created: Date
    /// Pixels per point of the capture (2 on a Retina display): exports draw every step at its
    /// size in points, so a 1x and a 2x capture come out alike.
    public var scale: Double
    /// `image.png`'s pixel size.
    public var width: Int
    public var height: Int
    /// Opened in the editor and changed: `original.png` and `document.json` exist.
    public var edited: Bool

    public init(id: UUID = UUID(), caption: String = "", created: Date = Date(), scale: Double, width: Int, height: Int, edited: Bool = false) {
        self.id = id
        self.caption = caption
        self.created = created
        self.scale = scale
        self.width = width
        self.height = height
        self.edited = edited
    }

    /// Its size in points.
    public var pointSize: CGSize { CGSize(width: Double(width) / max(scale, 1), height: Double(height) / max(scale, 1)) }
}

/// A guide: its title and steps, in order.
public struct Guide: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var created: Date
    public var updated: Date
    public var steps: [GuideStep]

    public init(id: String = Guide.newID(), title: String, created: Date = Date(), steps: [GuideStep] = []) {
        self.id = id
        self.title = title
        self.created = created
        self.updated = created
        self.steps = steps
    }

    /// `g-` and eight hex digits: short enough to type, unique enough to keep for years.
    public static func newID() -> String {
        "g-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
    }

    /// What a guide is called before it has a title.
    public static func defaultTitle(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return "Guide, \(f.string(from: date))"
    }

    /// The step with this 1-based number.
    public func step(number n: Int) -> GuideStep? { steps.indices.contains(n - 1) ? steps[n - 1] : nil }
}

/// The guides folder. File work only, any thread.
public struct GuideStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// `~/Library/Application Support/<bundle id>/Guides`.
    public static var standardDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "Guides")
    }

    public func folder(_ guideID: String) -> URL { directory.appending(path: guideID) }
    public func folder(_ guideID: String, step: UUID) -> URL { folder(guideID).appending(path: step.uuidString) }
    public func imageURL(_ guideID: String, step: UUID) -> URL { folder(guideID, step: step).appending(path: "image.png") }
    public func originalURL(_ guideID: String, step: UUID) -> URL { folder(guideID, step: step).appending(path: "original.png") }
    public func documentURL(_ guideID: String, step: UUID) -> URL { folder(guideID, step: step).appending(path: "document.json") }

    /// Every kept guide, most recently changed first. Steps whose picture never made it to disk
    /// (the app quit while writing it) are left out.
    public func all() -> [Guide] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return ids.compactMap(load).sorted { $0.updated > $1.updated }
    }

    public func load(_ id: String) -> Guide? {
        guard let data = try? Data(contentsOf: folder(id).appending(path: "guide.json")),
              var guide = try? JSONDecoder.guides.decode(Guide.self, from: data) else { return nil }
        guide.steps.removeAll { !FileManager.default.fileExists(atPath: imageURL(id, step: $0.id).path) }
        return guide
    }

    /// Writes `guide.json` (atomically: a crash never leaves half a file).
    public func save(_ guide: Guide) throws {
        try FileManager.default.createDirectory(at: folder(guide.id), withIntermediateDirectories: true)
        try JSONEncoder.guides.encode(guide).write(to: folder(guide.id).appending(path: "guide.json"), options: .atomic)
    }

    /// Writes a step's picture.
    public func writeImage(_ image: CGImage, guide: String, step: UUID, original: Bool = false) throws {
        let dir = folder(guide, step: step)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.writePNG(image, to: original ? originalURL(guide, step: step) : imageURL(guide, step: step))
    }

    public func image(_ guide: String, step: UUID) -> CGImage? { Self.readPNG(imageURL(guide, step: step)) }
    /// The capture as taken (before any editing).
    public func original(_ guide: String, step: UUID) -> CGImage? {
        Self.readPNG(originalURL(guide, step: step)) ?? Self.readPNG(imageURL(guide, step: step))
    }

    public func removeStep(_ guide: String, step: UUID) {
        try? FileManager.default.removeItem(at: folder(guide, step: step))
    }

    public func delete(_ guide: String) {
        try? FileManager.default.removeItem(at: folder(guide))
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).\(UUID().uuidString.prefix(6))")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    static func readPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

extension JSONEncoder {
    static var guides: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var guides: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
