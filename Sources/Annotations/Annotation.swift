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
    /// A round lens showing the image under it magnified `zoom`× about its centre. With a
    /// `callout`, the lens sits at `center` and shows a detail elsewhere (see `MagnifierCallout`);
    /// without one (every magnifier kept before callouts existed) it is the in-place pixel loupe.
    case magnifier(center: CGPoint, radius: CGFloat, zoom: CGFloat, callout: MagnifierCallout? = nil)
    /// A pasted image or added capture, drawn into `rect`; the pixels live in `ImageAssets`.
    case image(asset: UUID, rect: CGRect)
    /// Blur, pixelate or erase what's under `rect`. Text-only modes act on `regions`
    /// (word boxes found when the rect was drawn); the other modes leave it empty.
    case conceal(CGRect, mode: ConcealMode, regions: [CGRect])
    /// An imprinted ruler measurement: a line with end ticks and its label in a pill.
    case ruler(from: CGPoint, to: CGPoint, label: String)
}

extension Shape {
    /// The box of rect-like shapes (resized with 8 handles), else nil.
    public var box: CGRect? {
        switch self {
        case .rect(let r), .oval(let r), .highlight(let r), .spotlight(let r, _), .image(_, let r), .conceal(let r, _, _): r
        case .magnifier(let c, let radius, _, let callout): MagnifierCallout.lensRect(center: c, radius: radius, callout: callout)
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
        case .image(let asset, _): .image(asset: asset, rect: r)
        case .conceal(_, let mode, let regions): .conceal(r, mode: mode, regions: regions)
        case .magnifier(let c, let radius, let zoom, let callout):
            if let callout { callout.withLens(r, center: c, radius: radius, zoom: zoom) } else {
                .magnifier(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2, zoom: zoom)
            }
        default: self
        }
    }

    public var isSpotlight: Bool { if case .spotlight = self { true } else { false } }
    public var isConceal: Bool { if case .conceal = self { true } else { false } }
}

public struct Annotation: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var shape: Shape
    public var style: AnnotationStyle
    /// Clockwise quarter turns (0…3) the image has made since the annotation was placed. Only
    /// text uses it: upright text sits beside the pixels it was placed by (see `AnnotationEditing.rotated`).
    public var turns: Int
    /// Turned text that `AnnotationEditing.rotated` moved to keep inside the image: its exact
    /// anchor and where that put it, so turning back restores it exactly. Nil while the text sits
    /// where its anchor alone puts it; ignored once the text is somewhere else (moved).
    public var textAnchor: TextAnchor?

    public struct TextAnchor: Codable, Hashable, Sendable {
        public var point: CGPoint
        public var origin: CGPoint
    }

    public init(id: UUID, shape: Shape, style: AnnotationStyle, turns: Int = 0) {
        self.id = id
        self.shape = shape
        self.style = style
        self.turns = turns
    }

    private enum CodingKeys: String, CodingKey { case id, shape, style, turns, textAnchor }

    /// Documents kept before `turns` existed decode as unturned.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        shape = try c.decode(Shape.self, forKey: .shape)
        style = try c.decode(AnnotationStyle.self, forKey: .style)
        turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        textAnchor = try c.decodeIfPresent(TextAnchor.self, forKey: .textAnchor)
    }
}

public enum EditOp: Equatable, Sendable {
    case add(Annotation)
    case remove(Annotation)
    case update(old: Annotation, new: Annotation)
    case crop(old: CGRect, new: CGRect)
    /// The spotlight dim, 1…9 (tenths of black).
    case spotlightDarkness(old: Int, new: Int)
    /// The backdrop frame (nil: none).
    case backdrop(old: Backdrop?, new: Backdrop?)
    /// The effects stack over the screenshot (`ImageEffect`), the whole list each time.
    case effects(old: [ImageEffect], new: [ImageEffect])
    /// Export scale (Shottr's resize presets: 25%…400%).
    case resize(old: CGFloat, new: CGFloat)
    /// A quarter turn of the image, its crop and every annotation (Image ▸ Rotate). The base
    /// image and pasted images turn with it, outside the document.
    case rotate(clockwise: Bool)
    /// Moves annotation `id` in the z-order (index 0 is the bottom) from `from` to `to`. Undo
    /// stores ops, never images, and nothing kept on disk records ops, so old archives are unaffected.
    case reorder(id: UUID, from: Int, to: Int)
}
