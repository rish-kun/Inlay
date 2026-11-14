import Foundation

/// Renders screenshot file names from a Shottr-compatible template.
///
/// Tokens: `%Y %m %d %H %M %S` (zero-padded date parts) and `%T`, four lowercase
/// letters encoding the time of day: `26³ + quarter-seconds since local midnight`
/// in base 26. Names therefore sort chronologically and never contain colons.
/// Unknown tokens pass through literally; `/` and `:` become `-`.
public enum FileNameTemplate {
    public static func render(_ template: String, date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ v: Int?, _ width: Int = 2) -> String { String(format: "%0\(width)d", v ?? 0) }

        var out = ""
        var chars = template.makeIterator()
        while let ch = chars.next() {
            guard ch == "%" else { out.append(ch); continue }
            guard let token = chars.next() else { out.append("%"); break }
            switch token {
            case "Y": out += pad(c.year, 4)
            case "m": out += pad(c.month)
            case "d": out += pad(c.day)
            case "H": out += pad(c.hour)
            case "M": out += pad(c.minute)
            case "S": out += pad(c.second)
            case "T": out += timeCode(date.timeIntervalSince(cal.startOfDay(for: date)))
            default: out.append("%"); out.append(token)
            }
        }
        return String(out.map { $0 == "/" || $0 == ":" ? "-" : $0 })
    }

    static func timeCode(_ secondsSinceMidnight: TimeInterval) -> String {
        var n = 17_576 + Int(secondsSinceMidnight * 4)
        var letters = [Character]()
        for _ in 0..<4 {
            letters.append(Character(UnicodeScalar(UInt8(97 + n % 26))))
            n /= 26
        }
        return String(letters.reversed())
    }
}
