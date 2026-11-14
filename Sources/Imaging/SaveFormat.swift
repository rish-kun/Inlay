import UniformTypeIdentifiers

public enum SaveFormat: String, CaseIterable, Sendable {
    /// PNG for flat UI content, HEIC for photographic content.
    case auto, png, jpeg, heic

    public var utType: UTType {
        switch self {
        case .auto, .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    public var fileExtension: String {
        switch self {
        case .auto, .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }
}
