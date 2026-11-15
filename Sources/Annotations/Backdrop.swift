import CoreGraphics
import Foundation

/// Shottr's Backdrop: the screenshot framed on a background with padding, shadow and
/// rounded corners. Sizes are in points (scaled by the capture's pixels per point).
public struct Backdrop: Codable, Hashable, Sendable {
    public enum Fill: Codable, Hashable, Sendable {
        case solid(RGBAColor)
        case gradient(GradientKind, RGBAColor, RGBAColor)
        /// Four corner colours: top-left, top-right, bottom-left, bottom-right.
        case mesh([RGBAColor])
        /// The current desktop picture, blurred 0…1.
        case wallpaper(blur: Double)
    }

    public enum GradientKind: String, Codable, Sendable, CaseIterable { case vertical, diagonal, radial }

    public enum Aspect: String, Codable, Sendable, CaseIterable {
        case free, square, fourThree, threeTwo, sixteenNine, fourFive, socialCard, story

        /// Width over height, or nil for free.
        public var ratio: CGFloat? {
            switch self {
            case .free: nil
            case .square: 1
            case .fourThree: 4.0 / 3
            case .threeTwo: 3.0 / 2
            case .sixteenNine: 16.0 / 9
            case .fourFive: 4.0 / 5
            case .socialCard: 1.91
            case .story: 9.0 / 16
            }
        }

        public var title: String {
            switch self {
            case .free: "Free"
            case .square: "1:1"
            case .fourThree: "4:3"
            case .threeTwo: "3:2"
            case .sixteenNine: "16:9"
            case .fourFive: "4:5 (Instagram)"
            case .socialCard: "1.91:1 (Link card)"
            case .story: "9:16 (Story)"
            }
        }
    }

    public var fill: Fill
    /// 0…200 pt.
    public var padding: CGFloat
    /// 0…1.
    public var shadow: Double
    /// 0…60 pt: a frame in the screenshot's own edge colour, which evens out ragged margins.
    public var inset: CGFloat
    /// 0…40 pt, the whole picture's corners.
    public var outerRadius: CGFloat
    /// 0…40 pt, the screenshot's corners.
    public var innerRadius: CGFloat
    public var aspect: Aspect

    public init(fill: Fill, padding: CGFloat = 48, shadow: Double = 0.5, inset: CGFloat = 0, outerRadius: CGFloat = 0,
                innerRadius: CGFloat = 10, aspect: Aspect = .free) {
        self.fill = fill
        self.padding = padding
        self.shadow = shadow
        self.inset = inset
        self.outerRadius = outerRadius
        self.innerRadius = innerRadius
        self.aspect = aspect
    }

    private static func hex(_ v: UInt32) -> RGBAColor {
        RGBAColor(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255, a: 1)
    }

    /// Snapline's own presets: eight two-colour gradients, three solids and the wallpaper.
    public static let presets: [Fill] = [
        (0xFF9A8B, 0xFF6A88), (0xA18CD1, 0xFBC2EB), (0x84FAB0, 0x8FD3F4), (0xFAD961, 0xF76B1C),
        (0x4FACFE, 0x00F2FE), (0x43E97B, 0x38F9D7), (0x667EEA, 0x764BA2), (0x30CFD0, 0x330867),
    ].map { Fill.gradient(.diagonal, hex($0.0), hex($0.1)) }
        + [Fill.solid(hex(0xFFFFFF)), .solid(hex(0xE9E9EB)), .solid(hex(0x1C1C1E)), .wallpaper(blur: 0.5)]

    public static let `default` = Backdrop(fill: presets[0])
}
