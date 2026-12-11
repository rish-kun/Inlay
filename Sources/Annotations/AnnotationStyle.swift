import CoreGraphics
import Foundation

public struct RGBAColor: Codable, Hashable, Sendable {
    public var r, g, b, a: Double
    public init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255, a: 1)
    }

    /// Shottr's annotation palette, in order; the first is the default.
    public static let palette: [RGBAColor] = [0xFF0C01, 0x00A490, 0x00AFEE, 0x1C2B41, 0xF7F4E7, 0x7758EF, 0xFFDC2C, 0xFA3C63]
        .map(RGBAColor.init(hex:))

    /// Shottr's highlighter palette; the first is the default.
    public static let highlighterPalette: [RGBAColor] = [0xFFF68D, 0xF2FE01, 0xD8FF55, 0xDDF5C6, 0xADF6FF, 0xC2EAFE, 0xE6E6FF, 0xFFDAEF]
        .map(RGBAColor.init(hex:))

    public func with(alpha: Double) -> RGBAColor { RGBAColor(r: r, g: g, b: b, a: a * alpha) }

    /// WCAG relative luminance (sRGB).
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// Whether text drawn on this colour should be black rather than white.
    public var prefersDarkText: Bool { luminance > 0.6 }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
    }
}

public enum LineStyle: String, Codable, Sendable { case solid, dashed }
/// Rect/oval fill. `handDrawn` is an unfilled, sketchy outline (Shottr's fill menu).
public enum FillMode: String, Codable, Sendable, CaseIterable { case none, handDrawn, translucent, opaque }
public enum ArrowKind: String, Codable, Sendable, CaseIterable { case straight, curved, double, handDrawn }
public enum TextStyle: String, Codable, Sendable, CaseIterable { case plain, background, outline }
/// Blur/Erase modes, in Shottr's order and naming.
/// Shottr has Blur, Blur Text, Erase, Erase Text; Pixelate and Pixelate Text are extras.
/// Stored by raw value, so the order here only sets the order in the options panel.
public enum ConcealMode: String, Codable, Sendable, CaseIterable { case blur, blurText, pixelate, pixelateText, erase, eraseText
    public var isTextOnly: Bool { self == .blurText || self == .pixelateText || self == .eraseText }
    /// Needs the blur kernel's reach of pixels around what it covers.
    var blurs: Bool { self == .blur || self == .blurText }
}

public struct AnnotationStyle: Codable, Hashable, Sendable {
    public var color: RGBAColor
    /// 0…7, Shottr's size slider.
    public var sizeStep: Int
    public var line: LineStyle
    public var fill: FillMode
    public var arrow: ArrowKind
    public var text: TextStyle
    /// Spotlight tool: oval holes instead of rectangles.
    public var spotlightOval = false
    /// Blur/Erase tool mode.
    public var conceal: ConcealMode = .blur
    /// Magnifier tool: callout, lift or loupe, and a callout's lens.
    public var magnifier = MagnifierOptions()

    public init(color: RGBAColor, sizeStep: Int, line: LineStyle, fill: FillMode, arrow: ArrowKind = .straight, text: TextStyle = .plain) {
        self.color = color
        self.sizeStep = sizeStep
        self.line = line
        self.fill = fill
        self.arrow = arrow
        self.text = text
    }

    private enum CodingKeys: String, CodingKey { case color, sizeStep, line, fill, arrow, text, spotlightOval, conceal, magnifier }

    /// Styles kept before arrow kinds, text styles, spotlight shapes or blur modes existed (capture
    /// history, copied annotations) decode with those at their defaults.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decode(RGBAColor.self, forKey: .color)
        sizeStep = try c.decode(Int.self, forKey: .sizeStep)
        line = try c.decodeIfPresent(LineStyle.self, forKey: .line) ?? .solid
        fill = try c.decodeIfPresent(FillMode.self, forKey: .fill) ?? .none
        arrow = try c.decodeIfPresent(ArrowKind.self, forKey: .arrow) ?? .straight
        text = try c.decodeIfPresent(TextStyle.self, forKey: .text) ?? .plain
        spotlightOval = try c.decodeIfPresent(Bool.self, forKey: .spotlightOval) ?? false
        conceal = try c.decodeIfPresent(ConcealMode.self, forKey: .conceal) ?? .blur
        magnifier = try c.decodeIfPresent(MagnifierOptions.self, forKey: .magnifier) ?? MagnifierOptions()
    }

    /// Whether rect/oval interiors are painted.
    public var fillsInterior: Bool { fill == .translucent || fill == .opaque }

    public static let `default` = AnnotationStyle(color: RGBAColor.palette[0], sizeStep: 2, line: .solid, fill: .none)

    private static let strokeWidths: [CGFloat] = [1.5, 2, 3, 4, 6, 8, 12, 16]
    private static let fontSizes: [CGFloat] = [12, 14, 18, 24, 32, 40, 56, 72]

    private var step: Int { min(max(sizeStep, 0), 7) }
    public var strokeWidth: CGFloat { Self.strokeWidths[step] }
    public var fontSize: CGFloat { Self.fontSizes[step] }
    /// Counter disc radius, in points.
    public var counterRadius: CGFloat { Self.counterRadii[step] }
    private static let counterRadii: [CGFloat] = [9, 10, 12, 14, 17, 20, 26, 32]
    /// Magnifier zoom for the size step.
    public var magnifierZoom: CGFloat { Self.magnifierZooms[step] }
    private static let magnifierZooms: [CGFloat] = [1.5, 2, 2.5, 3, 4, 5, 6, 8]
    /// A lift's zoom for the size step: it raises a card only a little.
    public var liftZoom: CGFloat { Self.liftZooms[step] }
    public static let liftZooms: [CGFloat] = [1.05, 1.1, 1.15, 1.2, 1.25, 1.3, 1.4, 1.5]
    /// The size step whose zoom (a lift's, or else a magnifier's) is nearest `zoom`.
    public static func step(nearestZoom zoom: CGFloat, lift: Bool) -> Int {
        let table = lift ? liftZooms : magnifierZooms
        return table.indices.min { abs(table[$0] - zoom) < abs(table[$1] - zoom) } ?? 2
    }
}
