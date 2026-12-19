import Foundation

/// What a library entry was captured as.
public enum CaptureKind: String, Sendable, Codable, CaseIterable {
    case screenshot, recording, web
}

/// A capture's description: what the library shows and searches. Written by a describer, from the
/// image alone, on this Mac.
public struct CaptureDescription: Sendable, Equatable, Codable {
    /// A few words, e.g. "Stripe API keys settings".
    public var title: String
    /// One sentence.
    public var summary: String
    /// Lowercase single words, most useful first, no duplicates.
    public var tags: [String]
    /// The text recognised in the capture, one line per line, used for search only.
    public var text: String

    public init(title: String, summary: String = "", tags: [String] = [], text: String = "") {
        self.title = title
        self.summary = summary
        self.tags = tags
        self.text = text
    }
}

/// One capture file in the library index. The image itself stays where it was saved; the index
/// holds only this (a few KB).
public struct LibraryEntry: Sendable, Equatable {
    /// Absolute path of the capture file; the key.
    public var path: String
    public var kind: CaptureKind
    public var created: Date
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The app the capture came from, when known.
    public var app: String?
    public var description: CaptureDescription

    public init(path: String, kind: CaptureKind, created: Date, pixelWidth: Int = 0, pixelHeight: Int = 0,
                app: String? = nil, description: CaptureDescription) {
        self.path = path
        self.kind = kind
        self.created = created
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.app = app
        self.description = description
    }
}
