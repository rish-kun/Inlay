/// Single-letter shortcuts matched by the letter the key types, so they follow the user's
/// keyboard layout (Z is the key labelled Z on AZERTY too), not a US key position.
public enum SLKeys {
    /// The lowercase letter a key types, from its characters ignoring modifiers. A key that
    /// types some other ASCII character (a digit, punctuation) is no letter. Only when there is
    /// no character to go by, or it isn't Latin (a Cyrillic or Greek layout), does the key's
    /// position on a US layout decide.
    public static func letter(characters: String?, keyCode: UInt16) -> Character? {
        if let c = characters?.lowercased().first, c.isASCII {
            return c.isLetter ? c : nil
        }
        return usLetters[keyCode]
    }

    /// Key code → letter on a US layout.
    static let usLetters: [UInt16: Character] = [
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j", 40: "k", 37: "l", 46: "m",
        45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
    ]
}
