import Foundation
/// Text formats for copying a colour, matching Shottr's options.
public enum ColorFormat: String, CaseIterable, Sendable {
    /// `oklch` is CSS Color 4's perceptual space, an extra beyond Shottr's four.
    case hex, hexNoHash, cssRGBA, rgb, oklch

    public func string(_ c: RGBA8) -> String {
        switch self {
        case .hex: return Self.hex(c, hash: true)
        case .hexNoHash: return Self.hex(c, hash: false)
        case .cssRGBA:
            let alpha = Double(c.a) / 255
            let a = alpha == 1 ? "1" : String(format: "%.2f", alpha)
            return "rgba(\(c.r), \(c.g), \(c.b), \(a))"
        case .rgb: return "\(c.r), \(c.g), \(c.b)"
        case .oklch:
            let (l, chroma, hue) = Self.oklch(c)
            // A grey has no hue; float noise would otherwise print one.
            let grey = chroma < 0.0005
            return "oklch(\(Self.trimmed(l * 100, 1))% \(grey ? "0" : Self.trimmed(chroma, 3)) \(grey ? "0" : Self.trimmed(hue, 1)))"
        }
    }

    /// Lightness 0…1, chroma and hue in degrees of an sRGB colour (Björn Ottosson's OKLab).
    static func oklch(_ c: RGBA8) -> (l: Double, c: Double, h: Double) {
        func lin(_ v: UInt8) -> Double {
            let x = Double(v) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let r = lin(c.r), g = lin(c.g), b = lin(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let hue = atan2(B, A) * 180 / .pi
        return (L, hypot(A, B), hue < 0 ? hue + 360 : hue)
    }

    /// `v` with at most `places` decimals, trailing zeros dropped ("100", "62.8", "0.258").
    private static func trimmed(_ v: Double, _ places: Int) -> String {
        var s = String(format: "%.\(places)f", v)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    /// "RRGGBB" written byte by byte: `String(format:)` cost tens of µs a call, and the overlay's
    /// loupe formats one on every pointer move.
    private static func hex(_ c: RGBA8, hash: Bool) -> String {
        let digits: StaticString = "0123456789ABCDEF"
        let count = hash ? 7 : 6
        return String(unsafeUninitializedCapacity: count) { out in
            digits.withUTF8Buffer { d in
                var i = 0
                if hash { out[0] = UInt8(ascii: "#"); i = 1 }
                for v in [c.r, c.g, c.b] {
                    out[i] = d[Int(v >> 4)]
                    out[i + 1] = d[Int(v & 15)]
                    i += 2
                }
            }
            return count
        }
    }
}
