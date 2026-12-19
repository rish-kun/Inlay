import Foundation

/// File-name-safe slugs from a capture's title, for smart names
/// ("Stripe API keys settings" → "stripe-api-keys-settings").
public enum SmartName {
    /// Lowercase ASCII letters and digits joined by single hyphens, cut at a word boundary to at
    /// most `maxLength` characters. Nil when nothing usable is left.
    public static func slug(_ title: String, maxLength: Int = 48) -> String? {
        let folded = title.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? title
        var words: [String] = []
        var current = ""
        for scalar in folded.lowercased().unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }

        var out = ""
        for word in words {
            let next = out.isEmpty ? word : out + "-" + word
            if next.count > maxLength {
                if out.isEmpty { out = String(word.prefix(maxLength)) }
                break
            }
            out = next
        }
        return out.isEmpty ? nil : out
    }
}
