import Annotations
import CoreGraphics
import Foundation
import Imaging

// Store and social images: a screenshot on a device (or a plain framed card), a headline and a
// subline, a background, and the brand's logo and watermark, drawn at an exact pixel size for the
// App Store, the Mac App Store or a social card.

/// An exact output size.
public struct StorePreset: Hashable, Sendable {
    public var id: String
    public var title: String
    public var width: Int
    public var height: Int

    public init(id: String, title: String, width: Int, height: Int) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
    }

    public var size: CGSize { CGSize(width: width, height: height) }

    public static let all: [StorePreset] = [
        StorePreset(id: "appstore-6.9", title: "App Store iPhone 6.9\"", width: 1320, height: 2868),
        StorePreset(id: "appstore-6.5", title: "App Store iPhone 6.5\"", width: 1284, height: 2778),
        StorePreset(id: "ipad-13", title: "App Store iPad 13\"", width: 2064, height: 2752),
        StorePreset(id: "mac", title: "Mac App Store", width: 2880, height: 1800),
        StorePreset(id: "x", title: "X (Twitter) post", width: 1600, height: 900),
        StorePreset(id: "linkedin", title: "LinkedIn post", width: 1200, height: 627),
        StorePreset(id: "producthunt", title: "Product Hunt gallery", width: 1270, height: 760),
        StorePreset(id: "og", title: "Open Graph card", width: 1200, height: 630),
    ]

    /// A preset by id, or `WxH` (each 200 to 8000 pixels).
    public static func named(_ s: String) -> StorePreset? {
        let lower = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let p = all.first(where: { $0.id == lower }) { return p }
        let parts = lower.split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), (200...8000).contains(w), (200...8000).contains(h) else { return nil }
        return custom(w, h)
    }

    public static func custom(_ w: Int, _ h: Int) -> StorePreset { StorePreset(id: "\(w)x\(h)", title: "Custom", width: w, height: h) }
}

/// The look applied to every screenshot in a batch. Captions are per screenshot (`StoreShot`).
public struct StoreTemplate: Codable, Hashable, Sendable {
    public enum Position: String, Codable, Sendable, CaseIterable { case top, bottom }
    /// `auto` picks from the screenshot's shape; `none` is a plain framed card.
    public enum Device: String, Codable, Sendable, CaseIterable { case auto, none, phone, tablet, laptop, display, browser }

    public var width: Int
    public var height: Int
    public var position: Position
    public var align: PublishText.Align
    public var weight: PublishText.Weight
    /// The headline's size as a fraction of the canvas's short side; nil: picked from the canvas.
    public var captionScale: Double?
    /// nil: white or near-black, whichever reads on the background.
    public var captionColor: RGBAColor?
    /// A font family; nil: the system font.
    public var font: String?
    public var device: Device
    public var darkDevice: Bool
    /// nil: the default gradient (or the brand's, with `brand`).
    public var background: Backdrop?
    /// Draw the brand kit's logo and watermark, and use its colours and type where this template
    /// leaves them unset.
    public var brand: Bool

    public init(width: Int = 1320, height: Int = 2868, position: Position = .top, align: PublishText.Align = .center,
                weight: PublishText.Weight = .bold, captionScale: Double? = nil, captionColor: RGBAColor? = nil, font: String? = nil,
                device: Device = .auto, darkDevice: Bool = false, background: Backdrop? = nil, brand: Bool = false) {
        self.width = width
        self.height = height
        self.position = position
        self.align = align
        self.weight = weight
        self.captionScale = captionScale
        self.captionColor = captionColor
        self.font = font
        self.device = device
        self.darkDevice = darkDevice
        self.background = background
        self.brand = brand
    }

    public var size: CGSize { CGSize(width: width, height: height) }
}

/// One screenshot with its words.
public struct StoreShot: @unchecked Sendable {
    public var image: CGImage
    public var caption: String
    public var subcaption: String
    public init(image: CGImage, caption: String = "", subcaption: String = "") {
        self.image = image
        self.caption = caption
        self.subcaption = subcaption
    }
}

/// The brand kit, kept in Settings: colours, a logo, type, and a watermark.
public struct BrandKit: Codable, Hashable, Sendable {
    public enum Corner: String, Codable, Sendable, CaseIterable {
        case none, topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    }

    /// Up to five; the first two make the brand background's gradient (one alone: a solid fill).
    public var colors: [RGBAColor]
    /// The logo's file in Inlay's own folder (a copy of the one chosen).
    public var logoPath: String?
    public var logoCorner: Corner
    public var font: String?
    public var weight: PublishText.Weight?
    public var captionColor: RGBAColor?
    public var align: PublishText.Align?
    public var position: StoreTemplate.Position?
    public var watermark: String?
    /// 0…1.
    public var watermarkOpacity: Double

    public init(colors: [RGBAColor] = [], logoPath: String? = nil, logoCorner: Corner = .none, font: String? = nil,
                weight: PublishText.Weight? = nil, captionColor: RGBAColor? = nil, align: PublishText.Align? = nil,
                position: StoreTemplate.Position? = nil, watermark: String? = nil, watermarkOpacity: Double = 0.35) {
        self.colors = colors
        self.logoPath = logoPath
        self.logoCorner = logoCorner
        self.font = font
        self.weight = weight
        self.captionColor = captionColor
        self.align = align
        self.position = position
        self.watermark = watermark
        self.watermarkOpacity = watermarkOpacity
    }

    public var isEmpty: Bool { self == BrandKit() }

    /// The brand's background: its first two colours as a diagonal gradient (one: solid).
    public var background: Backdrop? {
        switch colors.count {
        case 0: nil
        case 1: Backdrop(fill: .solid(colors[0]))
        default: Backdrop(fill: .gradient(.diagonal, colors[0], colors[1]))
        }
    }

    /// `template` with the kit's choices filled in where the template has none of its own.
    public func applied(to template: StoreTemplate, explicit: Set<String> = []) -> StoreTemplate {
        var t = template
        t.brand = true
        if !explicit.contains("background"), let b = background { t.background = b }
        if !explicit.contains("font"), let f = font { t.font = f }
        if !explicit.contains("weight"), let w = weight { t.weight = w }
        if !explicit.contains("color"), let c = captionColor { t.captionColor = c }
        if !explicit.contains("align"), let a = align { t.align = a }
        if !explicit.contains("position"), let p = position { t.position = p }
        return t
    }
}
