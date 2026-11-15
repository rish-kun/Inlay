import CoreGraphics
import Foundation

/// Annotation geometry. All coordinates are image pixels, top-left origin.
public enum Shape: Codable, Hashable, Sendable {
    /// A non-nil `control` bends the arrow into a quadratic curve through it.
    case arrow(from: CGPoint, to: CGPoint, control: CGPoint? = nil)
    case line(from: CGPoint, to: CGPoint)
    case rect(CGRect)
    case oval(CGRect)
    case freehand([CGPoint])
    /// `origin` is the top-left of the text box.
    case text(origin: CGPoint, string: String)
    /// A highlighter mark: the rect is multiplied with what's under it.
    case highlight(CGRect)
    /// A numbered step marker (Shottr's Counter).
    case counter(center: CGPoint, number: Int)
    /// A hole in the document-wide spotlight dim; all spotlights share one dim.
    case spotlight(CGRect, oval: Bool)
}

extension Shape {
    /// The box of rect-like shapes (resized with 8 handles), else nil.
    public var box: CGRect? {
        switch self {
        case .rect(let r), .oval(let r), .highlight(let r), .spotlight(let r, _): r
        default: nil
        }
    }

    /// The same kind of shape with a new box (no-op for shapes without one).
    public func withBox(_ r: CGRect) -> Shape {
        switch self {
        case .rect: .rect(r)
        case .oval: .oval(r)
        case .highlight: .highlight(r)
        case .spotlight(_, let oval): .spotlight(r, oval: oval)
        default: self
        }
    }

    public var isSpotlight: Bool { if case .spotlight = self { true } else { false } }
}

public struct Annotation: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var shape: Shape
    public var style: AnnotationStyle

    public init(id: UUID, shape: Shape, style: AnnotationStyle) {
        self.id = id
        self.shape = shape
        self.style = style
    }
}

public enum EditOp: Equatable, Sendable {
    case add(Annotation)
    case remove(Annotation)
    case update(old: Annotation, new: Annotation)
    case crop(old: CGRect, new: CGRect)
    /// The spotlight dim, 1…9 (tenths of black).
    case spotlightDarkness(old: Int, new: Int)
}
