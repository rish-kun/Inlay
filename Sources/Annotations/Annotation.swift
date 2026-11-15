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
}
