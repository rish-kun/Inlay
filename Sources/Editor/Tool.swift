import Annotations

/// Phase-1 editor tools, in Shottr's toolbar order, with Shottr's keys. `.crop` is Shottr's
/// first tool, Select & Crop: drag on empty space to crop, drag a shape to move it.
public enum Tool: CaseIterable, Sendable {
    case crop, arrow, text, rectangle, freehand, oval, line

    public var key: Character {
        switch self {
        case .arrow: "A"
        case .text: "T"
        case .rectangle: "R"
        case .freehand: "D"
        case .oval: "O"
        case .line: "L"
        case .crop: "V"
        }
    }

    public var title: String {
        switch self {
        case .arrow: "Arrow"
        case .text: "Text"
        case .rectangle: "Rectangle"
        case .freehand: "Freehand"
        case .oval: "Oval"
        case .line: "Line"
        case .crop: "Select & Crop"
        }
    }

    public static func forKey(_ c: Character) -> Tool? {
        allCases.first { $0.key == Character(c.uppercased()) }
    }

    public var showsLineStyle: Bool { [.arrow, .rectangle, .oval, .line, .freehand].contains(self) }
    public var showsFill: Bool { self == .rectangle || self == .oval }
    /// Whether the bottom options bar shows for this tool with nothing selected.
    public var showsOptions: Bool { self != .crop }
}

extension Tool {
    /// The drawing tool that makes `shape` (for showing its options when selected).
    init(drawing shape: Shape) {
        switch shape {
        case .arrow: self = .arrow
        case .line: self = .line
        case .rect: self = .rectangle
        case .oval: self = .oval
        case .freehand: self = .freehand
        case .text: self = .text
        }
    }
}
