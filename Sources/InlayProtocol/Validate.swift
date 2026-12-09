// Checking and normalizing a command's args against the table: types, ranges, enums, scopes,
// groups and requires. Shared by the argv parser, `inlay batch` and (optionally) the app, so a
// request is judged the same way wherever it comes from. Foundation-free.

/// A request that doesn't fit the command table: always `usage` or `unknown_command` (exit 2).
public struct ArgError: Error, Sendable, Equatable, CustomStringConvertible {
    public var info: ErrorInfo
    public init(_ info: ErrorInfo) { self.info = info }
    public init(_ code: ErrorCode, _ message: String, hint: String? = nil) {
        info = ErrorInfo(code: code, message: message, hint: hint)
    }
    /// A `usage` error.
    public init(_ message: String, hint: String? = nil) {
        info = ErrorInfo(code: .usage, message: message, hint: hint)
    }
    public var description: String { info.message }
}

/// How values are normalized.
public struct ValidationContext: Sendable {
    /// Relative paths are made absolute against this (nil: left as written).
    public var cwd: String?
    /// For `~` and `~/…` in paths (nil: left as written).
    public var home: String?
    /// `-` is accepted for args that read stdin (the CLI replaces it before sending).
    public var allowStdin: Bool
    /// Client-only args (`--stdout`) are accepted.
    public var allowClientOnly: Bool

    public init(cwd: String? = nil, home: String? = nil, allowStdin: Bool = false, allowClientOnly: Bool = false) {
        self.cwd = cwd
        self.home = home
        self.allowStdin = allowStdin
        self.allowClientOnly = allowClientOnly
    }
}

public enum Validate {
    /// Checks a request's `args` (wire names, JSON values) and returns them normalized: values
    /// given as command-line text (`"10,20"`) become their JSON form, paths become absolute.
    /// Unknown args, wrong types, values out of range, args the scoping type doesn't take, and
    /// broken group or requires rules are `usage` errors.
    public static func args(_ args: JSON, for command: Command, context: ValidationContext = ValidationContext())
        throws(ArgError) -> JSON {
        guard let pairs = args.object else { throw ArgError("args must be a JSON object", hint: help(command)) }
        let byWire = Dictionary(command.args.map { ($0.wireName, $0) }, uniquingKeysWith: { a, _ in a })
        let scopeValue = command.scopedBy.flatMap { args[Arg.wireName($0)]?.string }

        var out: [(key: String, value: JSON)] = []
        for (key, value) in pairs {
            guard let arg = byWire[key] else {
                let known = command.args.filter { !$0.clientOnly || context.allowClientOnly }.map(\.wireName)
                var message = "\(command.name) has no argument \(key)."
                if let near = Suggest.closest(key, in: known) { message += " Did you mean \(near)?" }
                throw ArgError(message, hint: help(command))
            }
            if arg.clientOnly, !context.allowClientOnly {
                throw ArgError("\(display(arg)) can't be sent to the app.", hint: help(command))
            }
            if value.isNull { continue }
            if !arg.applies(to: scopeValue), let scopeValue {
                throw ArgError("\(display(arg)) doesn't apply to \(scopeValue); it's for \(arg.scope?.joined(separator: ", ") ?? "").",
                               hint: help(command, scope: scopeValue))
            }
            var target = arg
            if command.wire == "settings.set", arg.name == "value", let key = args["key"]?.string,
               let setting = Commands.settings.first(where: { $0.name == key }) {
                target = setting   // the value is typed by the key
                target.name = "value"
                target.kind = .positional
            }
            out.append((key: key, value: try normalize(value, for: target, command: command, context: context)))
        }
        let result = JSON.object(out)
        try checkRules(result, for: command, scope: scopeValue)
        return result
    }

    /// The args with every fixed default from the table filled in for args that apply (scoped by
    /// `scopedBy`) and weren't given. The CLI never calls this (it sends only what was typed); it's a
    /// convenience for handlers whose defaults really are the table's (not highlight's colour, which
    /// is yellow, nor anything the app guesses).
    public static func filled(_ args: JSON, for command: Command) -> JSON {
        var result = args.object != nil ? args : .object([])
        let scopeValue = command.scopedBy.flatMap { args[Arg.wireName($0)]?.string }
        for arg in command.args where !arg.clientOnly && arg.applies(to: scopeValue) {
            if let d = arg.defaultValue, result[arg.wireName] == nil { result = result.setting(arg.wireName, d) }
        }
        return result
    }

    // MARK: - Rules

    /// "Given" means present and not `false` (a `--no-x` doesn't count towards a group).
    static func given(_ args: JSON, _ arg: Arg) -> Bool {
        guard let v = args[arg.wireName], !v.isNull else { return false }
        return v != .bool(false)
    }

    static func checkRules(_ args: JSON, for command: Command, scope: String?) throws(ArgError) {
        // Required args.
        for arg in command.args where arg.required && arg.applies(to: scope) {
            guard let v = args[arg.wireName], !v.isNull else {
                throw ArgError("\(command.name) needs \(display(arg)).", hint: help(command, scope: scope))
            }
            if arg.type == .bool, v == .bool(false) {
                throw ArgError("\(command.name) needs \(display(arg)).", hint: help(command, scope: scope))
            }
        }
        // requires.
        for arg in command.args where given(args, arg) {
            for r in arg.requires {
                guard let other = command.arg(r), given(args, other) else {
                    throw ArgError("\(display(arg)) needs \(command.arg(r).map(display) ?? r).", hint: help(command, scope: scope))
                }
            }
        }
        // Groups.
        for group in command.groups {
            if let gs = group.scope {
                guard let scope, gs.contains(scope) else { continue }
            }
            let members = group.names.compactMap(command.arg)
            let present = members.filter { given(args, $0) }
            let names = members.map(display)
            let prefix = scope.map { "\(command.name) \($0)" } ?? command.name
            switch group.rule {
            case .exactlyOne:
                if present.isEmpty {
                    throw ArgError("\(prefix) needs one of \(list(names, "or")).", hint: help(command, scope: scope))
                }
                if present.count > 1 {
                    throw ArgError("Give only one of \(list(present.map(display), "and")).", hint: help(command, scope: scope))
                }
            case .atMostOne:
                if present.count > 1 {
                    throw ArgError("\(list(present.map(display), "and")) can't be combined.", hint: help(command, scope: scope))
                }
            case .atLeastOne:
                if present.isEmpty {
                    throw ArgError("\(prefix) needs at least one of \(list(names, "or")).", hint: help(command, scope: scope))
                }
            case .all:
                let missing = members.filter { !given(args, $0) }
                if !missing.isEmpty {
                    throw ArgError("\(prefix) needs \(list(names, "and")).", hint: help(command, scope: scope))
                }
            }
        }
    }

    // MARK: - Values

    /// One value: text from the command line is parsed into the type's JSON form; JSON values are
    /// checked as they are.
    public static func normalize(_ value: JSON, for arg: Arg, command: Command? = nil,
                                 context: ValidationContext = ValidationContext()) throws(ArgError) -> JSON {
        let hint = command.map { help($0) }
        if arg.list {
            let items: [JSON]
            if case .array(let a) = value {
                items = a
            } else if case .string(let s) = value {
                items = arg.kind == .positional ? [.string(s)] : split(s, ",").map { .string($0) }
            } else {
                throw ArgError("\(display(arg)) takes a list.", hint: hint)
            }
            if let lo = arg.minCount, items.count < lo {
                throw ArgError("\(display(arg)) needs at least \(lo) value\(lo == 1 ? "" : "s").", hint: hint)
            }
            if let hi = arg.maxCount, items.count > hi {
                throw ArgError("\(display(arg)) takes at most \(hi) value\(hi == 1 ? "" : "s").", hint: hint)
            }
            var out: [JSON] = []
            for item in items { out.append(try single(item, arg, command, context)) }
            return .array(out)
        }
        return try single(value, arg, command, context)
    }

    private static func single(_ value: JSON, _ arg: Arg, _ command: Command?, _ context: ValidationContext) throws(ArgError) -> JSON {
        let hint = command.map { help($0) }
        func bad(_ what: String) -> ArgError {
            ArgError("\(display(arg)) \(what), not \(describe(value)).", hint: hint)
        }
        // A bare `--export` is sent as true.
        if arg.valueOptional, value == .bool(true) { return value }
        if case .string(let s) = value, arg.keywords.contains(s) { return value }

        switch arg.type {
        case .bool:
            if case .bool = value { return value }
            if case .string(let s) = value {
                switch s.lowercased() {
                case "true", "yes", "on", "1": return true
                case "false", "no", "off", "0": return false
                default: break
                }
            }
            throw bad("must be true or false")

        case .int, .number, .duration, .percent:
            var n: Double?
            if case .number(let x) = value { n = x }
            if case .string(var s) = value {
                if arg.type == .percent, s.hasSuffix("%") { s.removeLast() }
                if arg.type == .duration, s.hasSuffix("s") { s.removeLast() }
                n = number(s)
            }
            guard let n, n.isFinite else {
                let kw = arg.keywords.isEmpty ? "" : " (or \(list(arg.keywords, "or")))"
                throw bad("must be \(arg.type == .int ? "a whole number" : "a number")\(kw)")
            }
            if arg.type == .int, n.rounded(.towardZero) != n { throw bad("must be a whole number") }
            // Args without a bound of their own still get one, so no value can overflow a conversion.
            let lo = arg.min ?? -WireLimits.maxNumber, hi = arg.max ?? WireLimits.maxNumber
            if n < lo { throw ArgError("\(display(arg)) must be at least \(JSON.format(lo)), not \(JSON.format(n)).", hint: hint) }
            if n > hi { throw ArgError("\(display(arg)) must be at most \(JSON.format(hi)), not \(JSON.format(n)).", hint: hint) }
            return .number(n)

        case .string:
            guard case .string = value else { throw bad("must be text") }
            return value

        case .enum:
            guard case .string(let s) = value else { throw bad("must be one of \(arg.values.joined(separator: "|"))") }
            if arg.values.contains(s) { return value }
            var message = "\(display(arg)) must be one of \(arg.values.joined(separator: "|")), not \(s)."
            if let near = Suggest.closest(s, in: arg.values) { message += " Did you mean \(near)?" }
            throw ArgError(message, hint: hint)

        case .point:
            let v = try numbers(value, count: 2, arg, hint)
            return JSON(v)

        case .rect:
            let v = try numbers(value, count: 4, arg, hint)
            if v[2] <= 0 || v[3] <= 0 { throw ArgError("\(display(arg)) needs a positive width and height (x,y,w,h).", hint: hint) }
            return JSON(v)

        case .points:
            var pts: [JSON] = []
            switch value {
            case .string(let s):
                for word in split(s, " ") { pts.append(JSON(try numbers(.string(word), count: 2, arg, hint))) }
            case .array(let items):
                for item in items { pts.append(JSON(try numbers(item, count: 2, arg, hint))) }
            default:
                throw bad("must be points \"x,y x,y …\"")
            }
            if let lo = arg.minCount, pts.count < lo { throw ArgError("\(display(arg)) needs at least \(lo) points.", hint: hint) }
            if let hi = arg.maxCount, pts.count > hi { throw ArgError("\(display(arg)) takes at most \(hi) points.", hint: hint) }
            return .array(pts)

        case .color:
            guard case .string(let raw) = value else { throw bad("must be a colour") }
            let s = raw.lowercased()
            if isHexColor(s) { return .string(raw.uppercased()) }
            if Commands.palette.contains(s) || Commands.highlighterPalette.contains(s) { return .string(s) }
            var message = "\(display(arg)) must be #RRGGBB, #RRGGBBAA or a palette name, not \(raw)."
            if let near = Suggest.closest(s, in: Commands.palette + Commands.highlighterPalette) { message += " Did you mean \(near)?" }
            throw ArgError(message, hint: hint)

        case .path:
            guard case .string(let s) = value, !s.isEmpty else { throw bad("must be a path") }
            if s == "-" {
                guard arg.acceptsStdin else { throw ArgError("\(display(arg)) can't read stdin.", hint: hint) }
                guard context.allowStdin else { throw ArgError("\(display(arg)) can't be - here; give a file.", hint: hint) }
                return value
            }
            return .string(Paths.absolute(s, cwd: context.cwd, home: context.home))

        case .docID:
            guard case .string(let s) = value, s == "last" || isID(s, prefix: "d") else { throw bad("must be a document id (d<N>) or last") }
            return value

        case .annotationID:
            guard case .string(let s) = value, isID(s, prefix: "a") else {
                let kw = arg.keywords.isEmpty ? "" : " or \(list(arg.keywords, "or"))"
                throw bad("must be an annotation id (a<N>)\(kw)")
            }
            return value

        case .historyID:
            guard case .string(let s) = value, isHistoryID(s) else { throw bad("must be a history entry id, latest or latest~N") }
            return value
        }
    }

    // MARK: - Helpers

    private static func numbers(_ value: JSON, count: Int, _ arg: Arg, _ hint: String?) throws(ArgError) -> [Double] {
        let form = count == 2 ? "x,y" : "x,y,w,h"
        var out: [Double] = []
        switch value {
        case .string(let s):
            let parts = s.split(separator: ",", omittingEmptySubsequences: false)
            for p in parts {
                guard let n = number(String(p).trimmingSpaces()) else { out = []; break }
                out.append(n)
            }
            if out.count != parts.count { out = [] }
        case .array:
            out = value.doubles ?? []
        default: break
        }
        guard out.count == count, out.allSatisfy(\.isFinite) else {
            throw ArgError("\(display(arg)) must be \(form), not \(describe(value)).", hint: hint)
        }
        let limit = WireLimits.maxCoordinate
        guard out.allSatisfy({ abs($0) <= limit }) else {
            throw ArgError("\(display(arg)) values must be within ±\(JSON.format(limit)), not \(describe(value)).", hint: hint)
        }
        return out
    }

    /// Decimal numbers as written on a command line (no hex, inf or nan).
    static func number(_ s: String) -> Double? {
        guard !s.isEmpty else { return nil }
        for ch in s.utf8 {
            guard (ch >= UInt8(ascii: "0") && ch <= UInt8(ascii: "9")) || ch == UInt8(ascii: ".") || ch == UInt8(ascii: "-")
                || ch == UInt8(ascii: "+") || ch == UInt8(ascii: "e") || ch == UInt8(ascii: "E") else { return nil }
        }
        return Double(s)
    }

    static func split(_ s: String, _ sep: Character) -> [String] {
        s.split(separator: sep).map { String($0).trimmingSpaces() }.filter { !$0.isEmpty }
    }

    static func isHexColor(_ s: String) -> Bool {
        guard s.first == "#", s.count == 7 || s.count == 9 else { return false }
        return s.dropFirst().allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }
    }

    static func isID(_ s: String, prefix: Character) -> Bool {
        s.count >= 2 && s.first == prefix && s.dropFirst().allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    static func isHistoryID(_ s: String) -> Bool {
        if s == "latest" { return true }
        if s.hasPrefix("latest~") {
            let n = s.dropFirst(7)
            return !n.isEmpty && n.allSatisfy { $0 >= "0" && $0 <= "9" }
        }
        return !s.isEmpty && s.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") || ($0 >= "A" && $0 <= "F") || $0 == "-" }
    }

    /// `--name` for a flag, `NAME` for a positional.
    public static func display(_ arg: Arg) -> String {
        arg.kind == .flag ? "--\(arg.name)" : arg.name.uppercased()
    }

    static func describe(_ value: JSON) -> String {
        if case .string(let s) = value { return s.isEmpty ? "an empty string" : s }
        return value.serialized()
    }

    static func list(_ items: [String], _ conjunction: String) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        case 2: "\(items[0]) \(conjunction) \(items[1])"
        default: items.dropLast().joined(separator: ", ") + " \(conjunction) " + items[items.count - 1]
        }
    }

    /// The help command to suggest for a command (and its scoping type).
    public static func help(_ command: Command, scope: String? = nil) -> String {
        // `inlay doc add arrow --help` shows only what arrow takes.
        if let scope, command.scopedBy != nil { return "inlay \(command.name) \(scope) --help" }
        return "inlay \(command.name) --help"
    }
}

// MARK: - Paths

public enum Paths {
    /// `p` made absolute against `cwd`, with `~` expanded from `home` and `.`/`..` resolved
    /// lexically (symlinks are left alone). Unchanged when `cwd` is nil and `p` is relative.
    public static func absolute(_ p: String, cwd: String?, home: String?) -> String {
        var path = p
        if let home, path == "~" || path.hasPrefix("~/") { path = home + path.dropFirst() }
        if !path.hasPrefix("/") {
            guard let cwd else { return p }
            path = cwd + "/" + path
        }
        var parts: [Substring] = []
        for comp in path.split(separator: "/", omittingEmptySubsequences: true) {
            if comp == "." { continue }
            if comp == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(comp)
        }
        let joined = "/" + parts.joined(separator: "/")
        // Keep a trailing slash: it says "a folder" (e.g. --dir out/).
        return (p.hasSuffix("/") && joined != "/") ? joined + "/" : joined
    }
}

// MARK: - Suggestions

enum Suggest {
    /// The candidate within a small edit distance of `word`, if there's a clear one.
    static func closest(_ word: String, in candidates: [String]) -> String? {
        var best: (String, Int)?
        for c in candidates {
            let d = distance(word, c)
            if best == nil || d < best!.1 { best = (c, d) }
        }
        guard let best else { return nil }
        let limit = max(1, min(3, word.count / 3))
        return best.1 <= limit ? best.0 : nil
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a.utf8), b = Array(b.utf8)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

extension String {
    func trimmingSpaces() -> String {
        var s = Substring(self)
        while s.first == " " || s.first == "\t" { s.removeFirst() }
        while s.last == " " || s.last == "\t" { s.removeLast() }
        return String(s)
    }
}

extension JSON {
    /// A number as JSON writes it (`2`, `0.5`), for messages and summaries.
    public static func text(_ n: Double) -> String { format(n) }
}
