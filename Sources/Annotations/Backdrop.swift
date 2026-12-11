import CoreGraphics
import Foundation
import Imaging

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
        /// A picture the user picked (Image File…), scaled to fill the backdrop. Kept for documents
        /// from before photos were copied into the background store; new picks are `.photo`.
        case image(path: String)
        /// A background drawn in code, by `BuiltinBackground` name (an unknown name draws the first).
        case builtin(String)
        /// A photo copied into the background store (a file of the user's, or one from Unsplash).
        case photo(BackgroundPhoto)

        /// Fills drawn from a picture read from disk, loaded before they show.
        public var isPicture: Bool {
            switch self {
            case .wallpaper, .image, .photo: true
            default: false
            }
        }
    }

    public enum GradientKind: String, Codable, Sendable, CaseIterable { case vertical, diagonal, radial }

    /// Stored by raw value; the order here is the menu's: CleanShot's presets first.
    public enum Aspect: String, Codable, Sendable, CaseIterable {
        case free, square, fourThree, sixteenNine, threeTwo, story, fourFive, socialCard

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
            case .free: "Auto"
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
    /// Pads unevenly so what the screenshot shows sits optically centred: a capture with more
    /// plain margin on one side than the other gets that much more padding on the other side
    /// (see `Balance`).
    public var autoBalance: Bool
    /// The screenshot shown on a device (laptop, phone…) on the fill, or nil for none. The device
    /// replaces the screenshot's own corners and shadow; padding, aspect and the outer corners still apply.
    public var device: DeviceFrame?
    /// A treatment of the background alone (risograph, oil, fluted glass…), or nil for none. The
    /// screenshot, the device and the annotations are drawn over it, untouched.
    public var backgroundFinish: BackgroundFinish?

    public init(fill: Fill, padding: CGFloat = 48, shadow: Double = 0.5, inset: CGFloat = 0, outerRadius: CGFloat = 0,
                innerRadius: CGFloat = 10, aspect: Aspect = .free, autoBalance: Bool = false, device: DeviceFrame? = nil,
                backgroundFinish: BackgroundFinish? = nil) {
        self.fill = fill
        self.padding = padding
        self.shadow = shadow
        self.inset = inset
        self.outerRadius = outerRadius
        self.innerRadius = innerRadius
        self.aspect = aspect
        self.autoBalance = autoBalance
        self.device = device
        self.backgroundFinish = backgroundFinish
    }

    private enum CodingKeys: String, CodingKey { case fill, padding, shadow, inset, outerRadius, innerRadius, aspect, autoBalance, device, backgroundFinish }

    /// Backdrops kept before Auto-balance existed decode with it off, and before devices with none.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fill = try c.decode(Fill.self, forKey: .fill)
        padding = try c.decode(CGFloat.self, forKey: .padding)
        shadow = try c.decode(Double.self, forKey: .shadow)
        inset = try c.decode(CGFloat.self, forKey: .inset)
        outerRadius = try c.decode(CGFloat.self, forKey: .outerRadius)
        innerRadius = try c.decode(CGFloat.self, forKey: .innerRadius)
        aspect = try c.decode(Aspect.self, forKey: .aspect)
        autoBalance = try c.decodeIfPresent(Bool.self, forKey: .autoBalance) ?? false
        device = try c.decodeIfPresent(DeviceFrame.self, forKey: .device)
        backgroundFinish = try c.decodeIfPresent(BackgroundFinish.self, forKey: .backgroundFinish)
    }

    /// The background is drawn from a prepared picture (`BackgroundPicture`) rather than straight
    /// from its colours: a picture fill, a built-in scene, or any fill with a finish.
    public var needsPicture: Bool {
        if backgroundFinish?.isVisible == true { return true }
        switch fill {
        case .wallpaper, .image, .photo, .builtin: return true
        default: return false
        }
    }

    /// How much plain margin the screenshot has on each side (image pixels): the rows and columns
    /// in from each edge that are all one colour. Auto-balance pads the side with less of it by the
    /// difference, so the content between sits in the middle.
    public struct Balance: Equatable, Sendable {
        public var top, left, bottom, right: CGFloat
        public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
            self.top = top; self.left = left; self.bottom = bottom; self.right = right
        }
        public static let zero = Balance(top: 0, left: 0, bottom: 0, right: 0)

        /// The extra padding on each side that centres the content.
        public var extra: Balance {
            Balance(top: max(0, bottom - top), left: max(0, right - left), bottom: max(0, top - bottom), right: max(0, left - right))
        }
    }

    private static func hex(_ v: UInt32) -> RGBAColor {
        RGBAColor(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255, a: 1)
    }

    /// Twelve soft gradients in the manner of macOS's wallpapers, drawn in code: four-colour
    /// meshes and two-colour diagonals, warm to cool, light to dark. The first is the default.
    public static let gradientPresets: [Fill] = [
        .gradient(.diagonal, hex(0xFF9A8B), hex(0xFF6A88)),                        // Coral
        .mesh([hex(0xFFD1A9), hex(0xFF8F8F), hex(0xFFB5C7), hex(0xB59CEB)]),      // Sonoma: peach, coral, rose, lavender
        .mesh([hex(0x5B7CFA), hex(0xC86DD7), hex(0xFFC979), hex(0xFF7B9C)]),      // Monterey: blue, violet, amber, pink
        .mesh([hex(0x2E5FD8), hex(0x37B6F0), hex(0x8E5BD8), hex(0x5A4FCF)]),      // Big Sur: cobalt, sky, purple, indigo
        .mesh([hex(0xFFB66E), hex(0xF2677B), hex(0x6D4BC4), hex(0x2C2366)]),      // Ventura: amber, rose, violet, night
        .gradient(.diagonal, hex(0xA1C4FD), hex(0xC2E9FB)),                        // Sky
        .gradient(.diagonal, hex(0xD4FC79), hex(0x96E6A1)),                        // Mint
        .gradient(.diagonal, hex(0xFFECD2), hex(0xFCB69F)),                        // Peach
        .gradient(.diagonal, hex(0xE0C3FC), hex(0x8EC5FC)),                        // Lavender
        .mesh([hex(0x43C6AC), hex(0x2C9FB0), hex(0x214A8C), hex(0x191654)]),      // Lagoon
        .mesh([hex(0x2B3A55), hex(0x3B2F63), hex(0x141E30), hex(0x0F0C29)]),      // Dusk
        .mesh([hex(0x5E5E66), hex(0x3E3E45), hex(0x2C2C31), hex(0x1C1C1E)]),      // Graphite
    ]

    /// Plain colours: white to black, with a warm paper and a mid grey.
    public static let solidPresets: [Fill] = [0xFFFFFF, 0xE9E9EB, 0xF4EDE3, 0x8E8E93, 0x3A3A3C, 0x1C1C1E].map { Fill.solid(hex($0)) }

    /// Every preset: the gradients, the solids and the desktop picture.
    public static let presets: [Fill] = gradientPresets + solidPresets + [.wallpaper(blur: 0.5)]

    /// The scenes drawn in code, in the order the presets grid shows them.
    public static let builtinPresets: [Fill] = BuiltinBackground.allCases.map { .builtin($0.rawValue) }

    public static let `default` = Backdrop(fill: gradientPresets[0])
}
