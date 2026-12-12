import Foundation
import Annotations

/// The options the user last chose, kept for every editor and across launches: one colour, line,
/// fill, arrow, text and blur choice shared by the tools, a size for each tool (an arrow's
/// thickness and a text's size are separate choices), and the highlighter's own colour.
/// The app sets `shared` at launch; without it (tests, self-test runs) each editor starts from the defaults.
@MainActor
public final class ToolStyleMemory {
    public static var shared: ToolStyleMemory?

    struct Choices: Codable, Equatable {
        var style = AnnotationStyle.default
        /// Size steps by tool (`Tool.memoryKey`).
        var sizes: [String: Int] = [:]
        var highlighterColor = RGBAColor.highlighterPalette[0]
    }

    private static let key = "editorToolStyles"
    private let store: UserDefaults
    private var loaded: Choices?

    public init(store: UserDefaults) {
        self.store = store
    }

    var choices: Choices {
        get {
            if let loaded { return loaded }
            let c = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) } ?? Choices()
            loaded = c
            return c
        }
        set {
            guard newValue != loaded else { return }
            loaded = newValue
            if let data = try? JSONEncoder().encode(newValue) { store.set(data, forKey: Self.key) }
        }
    }
}

extension Tool {
    /// The tool's name in the kept choices.
    var memoryKey: String { "\(self)" }
}
