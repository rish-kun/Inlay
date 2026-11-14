import Foundation
/// Text formats for copying a colour, matching Shottr's options.
public enum ColorFormat: String, CaseIterable, Sendable {
    case hex, hexNoHash, cssRGBA, rgb

    public func string(_ c: RGBA8) -> String {
        let hex = String(format: "%02X%02X%02X", c.r, c.g, c.b)
        switch self {
        case .hex: return "#" + hex
        case .hexNoHash: return hex
        case .cssRGBA:
            let alpha = Double(c.a) / 255
            let a = alpha == 1 ? "1" : String(format: "%.2f", alpha)
            return "rgba(\(c.r), \(c.g), \(c.b), \(a))"
        case .rgb: return "\(c.r), \(c.g), \(c.b)"
        }
    }
}
