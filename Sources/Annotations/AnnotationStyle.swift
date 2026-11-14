import CoreGraphics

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

    public func with(alpha: Double) -> RGBAColor { RGBAColor(r: r, g: g, b: b, a: a * alpha) }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
    }
}

public enum LineStyle: String, Codable, Sendable { case solid, dashed }
public enum FillMode: String, Codable, Sendable { case none, translucent, opaque }

public struct AnnotationStyle: Codable, Hashable, Sendable {
    public var color: RGBAColor
    /// 0…7, Shottr's size slider.
    public var sizeStep: Int
    public var line: LineStyle
    public var fill: FillMode

    public init(color: RGBAColor, sizeStep: Int, line: LineStyle, fill: FillMode) {
        self.color = color
        self.sizeStep = sizeStep
        self.line = line
        self.fill = fill
    }

    public static let `default` = AnnotationStyle(color: RGBAColor.palette[0], sizeStep: 2, line: .solid, fill: .none)

    private static let strokeWidths: [CGFloat] = [1.5, 2, 3, 4, 6, 8, 12, 16]
    private static let fontSizes: [CGFloat] = [12, 14, 18, 24, 32, 40, 56, 72]

    private var step: Int { min(max(sizeStep, 0), 7) }
    public var strokeWidth: CGFloat { Self.strokeWidths[step] }
    public var fontSize: CGFloat { Self.fontSizes[step] }
}
