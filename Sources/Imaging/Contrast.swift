import Foundation

/// Which contrast measure the editor shows.
public enum ContrastMode: String, CaseIterable, Sendable { case wcag, apca }

/// Text/background contrast: WCAG 2 ratio and APCA lightness contrast (Lc).
public enum Contrast {
    /// WCAG 2 relative luminance of an sRGB colour.
    public static func luminance(_ c: RGBA8) -> Double {
        func lin(_ v: UInt8) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    /// (L1 + 0.05) / (L2 + 0.05), lighter over darker: 1…21.
    public static func wcag(_ a: RGBA8, _ b: RGBA8) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// APCA-W3 0.0.98G-4g lightness contrast, Lc: positive for dark text on a light
    /// background, negative for light on dark; 0 below the noise floor.
    public static func apca(text: RGBA8, background: RGBA8) -> Double {
        func y(_ c: RGBA8) -> Double {
            let v = 0.2126729 * pow(Double(c.r) / 255, 2.4) + 0.7151522 * pow(Double(c.g) / 255, 2.4) + 0.0721750 * pow(Double(c.b) / 255, 2.4)
            return v < 0.022 ? v + pow(0.022 - v, 1.414) : v
        }
        let yt = y(text), yb = y(background)
        guard abs(yb - yt) >= 0.0005 else { return 0 }
        if yb > yt {
            let sapc = (pow(yb, 0.56) - pow(yt, 0.57)) * 1.14
            return sapc < 0.1 ? 0 : (sapc - 0.027) * 100
        } else {
            let sapc = (pow(yb, 0.65) - pow(yt, 0.62)) * 1.14
            return sapc > -0.1 ? 0 : (sapc + 0.027) * 100
        }
    }

    /// "4.6:1" or "Lc 62", for the toolbar readout.
    public static func label(text: RGBA8, background: RGBA8, mode: ContrastMode) -> String {
        switch mode {
        case .wcag: String(format: "%.1f:1", wcag(text, background))
        case .apca: "Lc \(Int(apca(text: text, background: background).rounded()))"
        }
    }
}
