import Foundation
import NaturalLanguage

/// A kind of sensitive text that auto-redaction looks for. Raw values are the CLI's `--kinds` names.
public enum SensitiveKind: String, CaseIterable, Codable, Sendable, Comparable {
    case email, phone, card, key, ip, iban, address, link, name

    /// On unless the user turns them off. Names are opt-in: the tagger flags many ordinary
    /// capitalised words, and a screenshot full of blurred words is worse than one missed name.
    public static let defaults: Set<SensitiveKind> = Set(allCases).subtracting([.name])

    /// Plural label for lists ("Emails 2").
    public var title: String {
        switch self {
        case .email: "Emails"
        case .phone: "Phone numbers"
        case .card: "Card numbers"
        case .key: "API keys and passwords"
        case .ip: "IP addresses"
        case .iban: "IBANs"
        case .address: "Addresses"
        case .link: "Links"
        case .name: "Names"
        }
    }

    /// Order of precedence when two matches overlap (a card number is also "a phone number" to
    /// NSDataDetector, an email is also a mailto link): the more specific kind wins.
    var rank: Int {
        switch self {
        case .key: 0
        case .card: 1
        case .iban: 2
        case .email: 3
        case .ip: 4
        case .phone: 5
        case .link: 6
        case .address: 7
        case .name: 8
        }
    }

    public static func < (a: SensitiveKind, b: SensitiveKind) -> Bool { a.rank < b.rank }
}

/// One match in a line of text: its kind and where it is (UTF-16 offsets, as NSRegularExpression gives).
public struct SensitiveMatch: Equatable, Sendable {
    public var kind: SensitiveKind
    public var range: NSRange
    public init(kind: SensitiveKind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Finds sensitive text in recognised lines. Pure string work, so it runs in the OCR helper
/// right next to Vision (which maps each match to its own box) and in tests without an image.
///
/// Every matcher leans towards precision: a redaction that blurs half the screenshot is one the
/// user undoes, and then nothing is hidden. The checks that keep ordinary text out are noted
/// where they happen (Luhn for cards, mod-97 for IBANs, an entropy floor and a keyword nearby
/// for unprefixed keys, separators for phone numbers).
public enum SensitiveText {
    /// Matches in `line`. `context` is the text around it on the same row of the screen (a label
    /// such as "API key" is often a separate OCR line to the left of its value); it only helps
    /// decide whether an unprefixed random string is a secret.
    public static func matches(in line: String, context: String = "", kinds: Set<SensitiveKind>) -> [SensitiveMatch] {
        guard !kinds.isEmpty, !line.isEmpty else { return [] }
        let ns = line as NSString
        var found: [SensitiveMatch] = []
        if kinds.contains(.key) { found += keys(in: line, context: context.isEmpty ? line : context) }
        if kinds.contains(.card) { found += cards(in: line) }
        if kinds.contains(.iban) { found += ibans(in: line) }
        if kinds.contains(.email) { found += regex(email, in: line).map { SensitiveMatch(kind: .email, range: $0) } }
        if kinds.contains(.ip) { found += ips(in: line) }
        let detected = kinds.intersection([.phone, .link, .address])
        if !detected.isEmpty { found += dataDetector(line, kinds: detected) }
        if kinds.contains(.name) { found += names(in: line) }
        // The most specific kind keeps any overlap; then left to right.
        var kept: [SensitiveMatch] = []
        // Ties go to the longer match: a whole JWT, not the first of its dot-separated parts.
        for m in found.sorted(by: { ($0.kind, $0.range.location, -$0.range.length) < ($1.kind, $1.range.location, -$1.range.length) }) {
            guard m.range.length > 0, NSMaxRange(m.range) <= ns.length else { continue }
            if kept.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) { continue }
            kept.append(m)
        }
        return kept.sorted { $0.range.location < $1.range.location }
    }

    // MARK: Keys and tokens

    /// Prefixes services put on their secrets, so these are found with or without a label.
    static let keyPatterns: [String] = [
        #"sk-(?:proj-|ant-|live-|test-)?[A-Za-z0-9_\-]{16,}"#,      // OpenAI, Anthropic and similar
        #"(?:sk|rk|pk)_(?:live|test)_[A-Za-z0-9]{12,}"#,            // Stripe
        #"gh[pousr]_[A-Za-z0-9]{30,}"#,                             // GitHub tokens
        #"github_pat_[A-Za-z0-9_]{30,}"#,
        #"glpat-[A-Za-z0-9_\-]{20,}"#,                              // GitLab
        #"xox[abposr]-[A-Za-z0-9\-]{10,}"#,                         // Slack
        #"(?:AKIA|ASIA)[0-9A-Z]{16}"#,                              // AWS access key ids
        #"AIza[0-9A-Za-z_\-]{35}"#,                                 // Google API keys
        #"npm_[A-Za-z0-9]{36}"#,
        #"hf_[A-Za-z0-9]{30,}"#,                                    // Hugging Face
        #"eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#,   // a JWT
        #"eyJ[A-Za-z0-9_\-]{24,}"#,                                 // a JWT cut by a line break
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
    ]
    private static let prefixed = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9])(?:" + keyPatterns.joined(separator: "|") + ")")

    /// A run that could be base64, base64url or hex.
    private static let tokenRun = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9+/_\-])[A-Za-z0-9+/_\-]{20,}={0,2}"#)
    /// "password: hunter2" and the like: the value after a password label, whatever its shape.
    private static let passwordValue = try! NSRegularExpression(
        pattern: #"(?i)\b(?:password|passwd|passcode|pwd|pin)\b\s*[:=]\s*([^\s•·*]{6,})"#)
    /// Words that make a random-looking string next to them a secret.
    static let keyWords: Set<String> = ["key", "keys", "token", "secret", "password", "passwd", "pwd", "bearer", "auth", "authorization",
                                        "credential", "credentials", "private", "api", "access", "pat"]
    /// Parts that make a compound label ("apiKey", "access_token", "client_secret") count too.
    static let keyWordParts = ["token", "secret", "password", "passwd", "apikey", "api_key", "credential", "bearer"]

    static func keys(in line: String, context: String) -> [SensitiveMatch] {
        var out = regex(prefixed, in: line).map { SensitiveMatch(kind: .key, range: $0) }
        let ns = line as NSString
        let labelled = hasKeyWord(context)
        for r in regex(tokenRun, in: line) {
            let s = ns.substring(with: r)
            if looksLikeSecret(s, labelled: labelled) { out.append(SensitiveMatch(kind: .key, range: r)) }
        }
        for m in passwordValue.matches(in: line, range: NSRange(location: 0, length: ns.length)) where m.range(at: 1).location != NSNotFound {
            out.append(SensitiveMatch(kind: .key, range: m.range(at: 1)))
        }
        return out
    }

    static func hasKeyWord(_ text: String) -> Bool {
        // Whole words only for the short ones: "monkey" and "hockey" end in "key" but label nothing.
        let words = text.lowercased().split { !$0.isLetter && $0 != "_" }.map(String.init)
        return words.contains { w in keyWords.contains(w) || keyWordParts.contains(where: w.contains) }
    }

    /// A random-looking string: long, mixed letters and digits, and spread over many symbols
    /// (Shannon entropy). Ordinary words and identifiers stay well under the floor
    /// ("internationalization" is about 3.0 bits per character; a 32-character key is 4.5 or
    /// more). Without a keyword nearby the bar is higher: 32 characters with upper case, lower
    /// case and digits, so a git hash or a long file name next to no label is left alone.
    static func looksLikeSecret(_ s: String, labelled: Bool) -> Bool {
        let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        let hasDigit = core.contains(where: \.isNumber), hasLower = core.contains(where: \.isLowercase), hasUpper = core.contains(where: \.isUppercase)
        guard hasDigit, hasLower || hasUpper else { return false }
        // A path or a dashed slug ("release-2026-12-11-final") reads as words, not a secret.
        let pieces = core.split { "/-_".contains($0) }
        if pieces.count > 2, pieces.allSatisfy({ $0.count < 12 }) { return false }
        let h = entropy(core)
        let isHex = core.allSatisfy(\.isHexDigit)
        if labelled { return core.count >= 20 && h >= (isHex ? 3.0 : 3.5) }
        return core.count >= 32 && hasLower && hasUpper && h >= 4.0
    }

    /// Shannon entropy in bits per character.
    static func entropy(_ s: String) -> Double {
        guard !s.isEmpty else { return 0 }
        var counts: [Character: Int] = [:]
        for c in s { counts[c, default: 0] += 1 }
        let n = Double(s.count)
        return counts.values.reduce(0) { acc, k in
            let p = Double(k) / n
            return acc - p * log2(p)
        }
    }

    // MARK: Cards and IBANs

    /// 13 to 19 digits, optionally in groups split by spaces or dashes.
    private static let cardRun = try! NSRegularExpression(pattern: #"(?<![\d.,])\d(?:[ \-]?\d){12,18}(?![\d.,])"#)

    static func cards(in line: String) -> [SensitiveMatch] {
        let ns = line as NSString
        return regex(cardRun, in: line).filter { r in
            let digits = ns.substring(with: r).filter(\.isNumber)
            // Luhn keeps out most other long numbers (order ids, timestamps); one repeated digit passes Luhn but is never a card.
            return (13...19).contains(digits.count) && Set(digits).count > 1 && luhn(digits)
        }.map { SensitiveMatch(kind: .card, range: $0) }
    }

    static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, c) in digits.reversed().enumerated() {
            guard var d = c.wholeNumberValue else { return false }
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }

    private static let ibanRun = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])[A-Z]{2}\d{2}(?: ?[A-Z0-9]){11,30}(?![A-Za-z0-9])"#)

    static func ibans(in line: String) -> [SensitiveMatch] {
        let ns = line as NSString
        return regex(ibanRun, in: line).filter { ibanValid(ns.substring(with: $0)) }.map { SensitiveMatch(kind: .iban, range: $0) }
    }

    /// ISO 13616's check: the first four characters moved to the end, letters as 10…35, mod 97 is 1.
    static func ibanValid(_ s: String) -> Bool {
        let compact = s.filter { !$0.isWhitespace }.uppercased()
        guard (15...34).contains(compact.count) else { return false }
        let rearranged = compact.dropFirst(4) + compact.prefix(4)
        var remainder = 0
        for c in rearranged {
            guard let v = c.isNumber ? c.wholeNumberValue : c.isLetter ? Int(c.asciiValue ?? 0) - 55 : nil, v >= 0, v <= 35 else { return false }
            for digit in String(v) { remainder = (remainder * 10 + digit.wholeNumberValue!) % 97 }
        }
        return remainder == 1
    }

    // MARK: Emails, IPs

    private static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}"#)
    private static let ipv4 = try! NSRegularExpression(
        pattern: #"(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?:/\d{1,2})?(?![\w.])"#)
    private static let ipv6 = try! NSRegularExpression(pattern: #"(?<![\w:])(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{1,4}(?![\w:])"#)

    static func ips(in line: String) -> [SensitiveMatch] {
        let ns = line as NSString
        let v4 = regex(ipv4, in: line).filter { r in
            // "v1.2.3.4" and "version 1.2.3.4" are versions, not hosts.
            let before = ns.substring(to: r.location).lowercased()
            return !before.hasSuffix("v") && !before.hasSuffix("version ")
        }
        // A clock ("12:30:45") has the shape of an IPv6 address; a real one has a hex letter, a
        // "::" or more groups than a time can.
        let v6 = regex(ipv6, in: line).filter { r in
            let s = ns.substring(with: r)
            let groups = s.split(separator: ":", omittingEmptySubsequences: false).count
            return s.contains("::") && groups >= 3 || groups >= 5 || s.contains { "abcdefABCDEF".contains($0) } && groups >= 4
        }
        return (v4 + v6).map { SensitiveMatch(kind: .ip, range: $0) }
    }

    // MARK: Phone numbers, links, addresses (NSDataDetector)

    static func dataDetector(_ line: String, kinds: Set<SensitiveKind>) -> [SensitiveMatch] {
        var types: NSTextCheckingResult.CheckingType = []
        if kinds.contains(.phone) { types.insert(.phoneNumber) }
        if kinds.contains(.link) { types.insert(.link) }
        if kinds.contains(.address) { types.insert(.address) }
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        let ns = line as NSString
        var out: [SensitiveMatch] = []
        for m in detector.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let text = ns.substring(with: m.range)
            switch m.resultType {
            case .phoneNumber where phoneLooksReal(text): out.append(SensitiveMatch(kind: .phone, range: m.range))
            // An email is detected as a mailto link; it's the email matcher's.
            case .link where m.url?.scheme != "mailto" && !text.contains("@"): out.append(SensitiveMatch(kind: .link, range: m.range))
            case .address: out.append(SensitiveMatch(kind: .address, range: m.range))
            default: break
            }
        }
        return out
    }

    /// The detector calls many numbers phone numbers. A real one has 7 to 15 digits and is
    /// written like one: a leading +, or separators, or at least ten digits.
    static func phoneLooksReal(_ s: String) -> Bool {
        let digits = s.filter(\.isNumber).count
        guard (7...15).contains(digits) else { return false }
        let separated = s.contains { " -.()".contains($0) }
        return s.hasPrefix("+") || separated || digits >= 10
    }

    // MARK: Names (opt-in)

    static func names(in line: String) -> [SensitiveMatch] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = line
        var out: [SensitiveMatch] = []
        tagger.enumerateTags(in: line.startIndex..<line.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName { out.append(SensitiveMatch(kind: .name, range: NSRange(range, in: line))) }
            return true
        }
        return out
    }

    // MARK: Previews

    /// What a finding may show of itself in results, logs and the review list: enough to tell
    /// which one it is, never enough to use. A key keeps a short prefix and its last four
    /// characters ("sk-…9f2a"), a card its last four, an email its first letter and domain.
    public static func preview(_ text: String, kind: SensitiveKind) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        let chars = Array(t)
        switch kind {
        case .email:
            guard let at = chars.firstIndex(of: "@"), at > 0 else { return masked(chars) }
            return "\(chars[0])…" + String(chars[at...])
        case .card, .phone:
            let digits = t.filter(\.isNumber)
            return "••" + String(digits.suffix(kind == .card ? 4 : 2))
        case .iban:
            let compact = Array(t.filter { !$0.isWhitespace })
            return String(compact.prefix(2)) + "…" + String(compact.suffix(4))
        case .ip:
            let first = t.split(whereSeparator: { $0 == "." || $0 == ":" }).first.map(String.init) ?? ""
            return first + (t.contains(".") ? ".…" : ":…")
        case .name:
            return t.split(separator: " ").map { "\($0.prefix(1))." }.joined(separator: " ")
        case .key, .link, .address:
            return masked(chars)
        }
    }

    /// The first few characters and the last four, with no more than a third of the text shown;
    /// just the first character when it is short.
    private static func masked(_ chars: [Character]) -> String {
        guard chars.count >= 12 else { return chars.first.map { "\($0)…" } ?? "…" }
        // A service prefix ("sk-", "ghp_", "xoxb-") says which key it is without giving any of it away.
        var head = 3
        if let sep = chars.prefix(5).firstIndex(where: { "-_".contains($0) }) { head = sep + 1 }
        let budget = chars.count / 3
        head = min(head, budget)
        let tail = min(4, budget - head)
        return String(chars.prefix(head)) + "…" + String(chars.suffix(tail))
    }

    // MARK: Helpers

    private static func regex(_ re: NSRegularExpression, in s: String) -> [NSRange] {
        re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map(\.range)
    }
}
