import Annotations

/// Editor tools in Shottr's toolbar order, with Shottr's keys. `.crop` is Shottr's first
/// tool, Select & Crop: drag on empty space to crop, drag a shape to move it. Add Capture
/// and Paste Image are toolbar actions, not tools (see `ToolbarEntry`).
public enum Tool: CaseIterable, Sendable {
    case crop, arrow, text, ruler, rectangle, backdrop, effects, freehand, magnifier, blur, highlighter, spotlight, counter, oval, line

    /// The single-letter shortcut; the ruler has none (it uses 1 and 2).
    public var key: Character? {
        switch self {
        case .crop: "V"
        case .arrow: "A"
        case .text: "T"
        case .ruler: nil
        case .rectangle: "R"
        case .backdrop: "K"
        case .effects: "E"
        case .freehand: "D"
        case .magnifier: "M"
        case .blur: "B"
        case .highlighter: "H"
        case .spotlight: "S"
        case .counter: "C"
        case .oval: "O"
        case .line: "L"
        }
    }

    public var title: String {
        switch self {
        case .crop: "Select & Crop"
        case .arrow: "Arrow"
        case .text: "Text"
        case .ruler: "Ruler"
        case .rectangle: "Rectangle"
        case .backdrop: "Backdrop"
        case .effects: "Effects"
        case .freehand: "Freehand Drawing"
        case .magnifier: "Magnifier"
        case .blur: "Blur/Erase"
        case .highlighter: "Highlighter"
        case .spotlight: "Spotlight"
        case .counter: "Counter"
        case .oval: "Oval"
        case .line: "Line"
        }
    }

    /// Shottr's tooltip style: "Arrow (A)", "Ruler (1 or 2)".
    public var toolTip: String { "\(title) (\(key.map(String.init) ?? "1 or 2"))" }

    public static func forKey(_ c: Character) -> Tool? {
        let up = Character(c.uppercased())
        return allCases.first { $0.key == up }
    }

    public var showsLineStyle: Bool { [.arrow, .rectangle, .oval, .line, .freehand].contains(self) }
    public var showsFill: Bool { self == .rectangle || self == .oval }
    /// Tools whose colour and size sliders apply.
    public var showsColor: Bool { ![.crop, .spotlight, .backdrop, .effects, .blur].contains(self) }
    public var showsSize: Bool { ![.crop, .spotlight, .backdrop, .effects, .highlighter, .ruler].contains(self) }
    /// Whether the options panel shows for this tool with nothing selected.
    public var showsOptions: Bool { self != .crop }
}

/// One item in the editor toolbar's tool strip.
public enum ToolbarEntry: Equatable, Sendable {
    case tool(Tool)
    case addCapture
    case pasteImage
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
        case .highlight: self = .highlighter
        case .counter: self = .counter
        case .spotlight: self = .spotlight
        case .magnifier: self = .magnifier
        case .image: self = .crop   // pasted images have no style options
        case .conceal: self = .blur
        case .ruler: self = .ruler
        }
    }
}
