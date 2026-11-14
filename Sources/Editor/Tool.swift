/// Phase-1 editor tools, in Shottr's toolbar order, with Shottr's keys.
public enum Tool: CaseIterable, Sendable {
    case arrow, text, rectangle, freehand, oval, line, crop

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
        case .crop: "Crop / Select"
        }
    }

    public var symbolName: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .text: "textformat"
        case .rectangle: "rectangle"
        case .freehand: "scribble"
        case .oval: "circle"
        case .line: "line.diagonal"
        case .crop: "crop"
        }
    }

    public static func forKey(_ c: Character) -> Tool? {
        allCases.first { $0.key == Character(c.uppercased()) }
    }

    public var showsLineStyle: Bool { [.arrow, .rectangle, .oval, .line, .freehand].contains(self) }
    public var showsFill: Bool { self == .rectangle || self == .oval }
}
