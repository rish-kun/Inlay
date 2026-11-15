import Foundation
/// Text formats for copying a colour, matching Shottr's options.
public enum ColorFormat: String, CaseIterable, Sendable {
    case hex, hexNoHash, cssRGBA, rgb

    public func string(_ c: RGBA8) -> String {
        switch self {
        case .hex: return Self.hex(c, hash: true)
        case .hexNoHash: return Self.hex(c, hash: false)
        case .cssRGBA:
            let alpha = Double(c.a) / 255
            let a = alpha == 1 ? "1" : String(format: "%.2f", alpha)
            return "rgba(\(c.r), \(c.g), \(c.b), \(a))"
        case .rgb: return "\(c.r), \(c.g), \(c.b)"
        }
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
