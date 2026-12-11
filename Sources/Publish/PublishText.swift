import CoreGraphics
import CoreText
import Foundation

// Text for exported guides and store images, set with Core Text straight into a CGContext so the
// same code draws pixels (PNG) and vectors (PDF). Every context here is y-down; Core Text draws
// y-up, so each block flips locally around its own frame.

/// A run of text in one font and colour, wrapped to a width.
public struct PublishText: Sendable {
    public enum Align: String, Codable, Sendable, CaseIterable { case left, center, right }

    public var string: String
    public var size: CGFloat
    public var weight: Weight
    /// A font family name (e.g. "Avenir Next"); nil or unknown: the system font (SF Pro).
    public var family: String?
    public var color: CGColor
    public var align: Align
    /// Line height as a multiple of the font size.
    public var leading: CGFloat
    /// Letter spacing in ems (negative tightens large headlines, as display type wants).
    public var tracking: CGFloat

    public enum Weight: String, Codable, Sendable, CaseIterable {
        case regular, medium, semibold, bold, heavy
        var ct: CGFloat {
            switch self {
            case .regular: 0
            case .medium: 0.23
            case .semibold: 0.3
            case .bold: 0.4
            case .heavy: 0.56
            }
        }
    }

    public init(_ string: String, size: CGFloat, weight: Weight = .regular, family: String? = nil, color: CGColor,
                align: Align = .left, leading: CGFloat = 1.2, tracking: CGFloat = 0) {
        self.string = string
        self.size = size
        self.weight = weight
        self.family = family
        self.color = color
        self.align = align
        self.leading = leading
        self.tracking = tracking
    }

    /// The font: the family at the nearest weight it has, else the system font at that weight.
    public var font: CTFont {
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight.ct]
        var attrs: [CFString: Any] = [kCTFontTraitsAttribute: traits]
        if let family, !family.isEmpty, PublishText.hasFamily(family) {
            attrs[kCTFontFamilyNameAttribute] = family
            let d = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
            return CTFontCreateWithFontDescriptor(d, size, nil)
        }
        // The system UI font, which picks its own optical size (SF Pro Display for headlines).
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let d = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attrs as CFDictionary)
        return CTFontCreateWithFontDescriptor(d, size, nil)
    }

    /// Installed font families, for the brand kit's font menu.
    public static func families() -> [String] {
        (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    static func hasFamily(_ name: String) -> Bool {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: name] as CFDictionary)
        return CTFontDescriptorCreateMatchingFontDescriptors(d, nil).map { CFArrayGetCount($0) > 0 } ?? false
    }

    private var attributed: CFAttributedString {
        let alignment: CTTextAlignment = switch align {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let lineHeight = size * leading
        var a = alignment, minH = lineHeight, maxH = lineHeight
        let settings = [
            CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &a),
            CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: &minH),
            CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: &maxH),
        ]
        let style = CTParagraphStyleCreate(settings, settings.count)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color,
                                      kCTParagraphStyleAttributeName: style, kCTKernAttributeName: tracking * size]
        return CFAttributedStringCreate(nil, string as CFString, attrs as CFDictionary)
    }

    /// The lines it wraps to in `width`.
    public func lines(width: CGFloat) -> Int {
        guard !string.isEmpty else { return 0 }
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil), nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    /// The height it takes wrapped to `width` (whole lines of `leading`).
    public func height(width: CGFloat) -> CGFloat {
        CGFloat(lines(width: width)) * size * leading
    }

    /// Draws it wrapped into `rect` (y-down, top-left origin), top-aligned. Lines past the rect's
    /// height aren't drawn.
    public func draw(in rect: CGRect, ctx: CGContext) {
        guard !string.isEmpty, rect.width > 0 else { return }
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        // Room for exactly the lines that fit, so Core Text never sets a half line.
        let h = max(rect.height, size * leading)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: h), transform: nil), nil)
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY + h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    /// The width of a single line (no wrapping).
    public var lineWidth: CGFloat {
        let line = CTLineCreateWithAttributedString(attributed)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

/// sRGB colours from hex, for the drawn exports.
enum PublishColor {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func hex(_ v: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }

    /// A y-down bitmap context `w`×`h` pixels; `opaque` drops the alpha channel (the App Store
    /// rejects screenshots with one).
    static func bitmap(_ w: Int, _ h: Int, opaque: Bool = false) -> CGContext? {
        let info = opaque ? CGImageAlphaInfo.noneSkipFirst.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                bitmapInfo: info | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        return ctx
    }

    /// Draws `image` upright into `rect` of a y-down context.
    static func drawUpright(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    /// The average colour of `image` (one pixel, drawn down).
    static func average(_ image: CGImage) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (1, 1, 1) }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(px[0]) / 255, CGFloat(px[1]) / 255, CGFloat(px[2]) / 255)
    }

    /// WCAG relative luminance.
    static func luminance(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGFloat {
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }
}
