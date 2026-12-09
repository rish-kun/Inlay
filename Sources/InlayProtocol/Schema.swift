// The shape of the command table (Commands.swift): commands, their args and types, and the flags
// the CLI and the app read from it. One source of truth for parsing, validation, --help, describe
// and dispatch (spec §1, §4).

/// What an argument's value is. On the command line, points are `x,y`, rects `x,y,w,h` and lists
/// comma-separated; on the wire points are `[x,y]` and rects `[x,y,w,h]`.
public enum ArgType: String, Sendable, CaseIterable {
    /// A whole number (JSON number).
    case int
    /// Any number (JSON number).
    case number
    /// `--x` / `--no-x` on the command line (JSON bool).
    case bool
    /// Free text (JSON string).
    case string
    /// One of `Arg.values` (JSON string).
    case `enum`
    /// `x,y` → `[x,y]`.
    case point
    /// `x,y,w,h` → `[x,y,w,h]`; width and height must be positive.
    case rect
    /// `"x,y x,y …"` (space-separated points) → `[[x,y],…]`.
    case points
    /// `#RRGGBB`, `#RRGGBBAA` or a palette name (JSON string, sent as written).
    case color
    /// A file or folder; the CLI makes it absolute against its cwd before sending (JSON string).
    case path
    /// `d<N>` or `last` (JSON string).
    case docID = "doc_id"
    /// `a<N>` (JSON string).
    case annotationID = "annotation_id"
    /// Seconds, fractions allowed (JSON number, in seconds).
    case duration
    /// A percentage, `150` or `150%` (JSON number, the percentage).
    case percent
    /// A capture-history entry: its id (`0001765265012345678-1A2B3C4D`), `latest` or `latest~N` (JSON string).
    case historyID = "history_id"
}

/// Positional (in order, after the verb) or a `--flag`.
public enum ArgKind: String, Sendable {
    case positional
    case flag
}

/// One argument of a command.
public struct Arg: Sendable {
    /// Kebab-case, as typed (`max-height`). Flags are `--name`.
    public var name: String
    public var kind: ArgKind
    public var type: ArgType
    public var summary: String
    public var required: Bool
    /// The allowed values of an `enum` (kebab-case).
    public var values: [String]
    /// Literal words accepted besides the type's own form, e.g. `none` for an annotation id,
    /// `main`/`mouse` for a display number, `auto` for a language.
    public var keywords: [String]
    /// Inclusive bounds for `int`, `number`, `duration` and `percent`.
    public var min: Double?
    public var max: Double?
    /// The value used when the arg is left out, if it's fixed.
    public var defaultValue: JSON?
    /// Where the value comes from when it's left out and isn't fixed, e.g. `settings:capture-cursor`
    /// or `editor` (the editor's current style).
    public var defaultFrom: String?
    /// Takes several values: comma-separated for a flag, the rest of the words for a positional
    /// (sent as a JSON array).
    public var list: Bool
    /// For lists (and `points`): how many values are allowed.
    public var minCount: Int?
    public var maxCount: Int?
    /// Applies only when the command's `scopedBy` positional has one of these values (e.g. the
    /// annotation type of `doc add`). Nil: always applies.
    public var scope: [String]?
    /// Other args (by name) this one needs.
    public var requires: [String]
    /// A flag that may be given bare (`--export` as well as `--export PATH`); bare is sent as `true`.
    public var valueOptional: Bool
    /// `-` reads stdin: the CLI reads it into a temp file (`path`) or the string itself (`string`).
    public var acceptsStdin: Bool
    /// Handled by the CLI itself and never sent (e.g. `--stdout`).
    public var clientOnly: Bool

    public init(_ name: String, _ type: ArgType, kind: ArgKind = .flag, summary: String, required: Bool = false,
                values: [String] = [], keywords: [String] = [], min: Double? = nil, max: Double? = nil,
                default defaultValue: JSON? = nil, defaultFrom: String? = nil, list: Bool = false,
                minCount: Int? = nil, maxCount: Int? = nil, for scope: [String]? = nil, requires: [String] = [],
                valueOptional: Bool = false, acceptsStdin: Bool = false, clientOnly: Bool = false) {
        self.name = name
        self.kind = kind
        self.type = type
        self.summary = summary
        self.required = required
        self.values = values
        self.keywords = keywords
        self.min = min
        self.max = max
        self.defaultValue = defaultValue
        self.defaultFrom = defaultFrom
        self.list = list
        self.minCount = minCount
        self.maxCount = maxCount
        self.scope = scope
        self.requires = requires
        self.valueOptional = valueOptional
        self.acceptsStdin = acceptsStdin
        self.clientOnly = clientOnly
    }

    /// The key in the request's `args`: the name in snake_case (`max-height` → `max_height`).
    public var wireName: String { Arg.wireName(name) }

    public static func wireName(_ name: String) -> String { String(name.map { $0 == "-" ? "_" : $0 }) }

    /// Whether this arg applies when the scoping positional has `value` (nil: unknown, so it applies).
    public func applies(to value: String?) -> Bool {
        guard let scope, let value else { return true }
        return scope.contains(value)
    }
}

/// A rule over several args (by name; positionals and flags alike).
public struct ArgGroup: Sendable {
    public enum Rule: String, Sendable {
        /// Exactly one of them must be given.
        case exactlyOne = "exactly_one"
        /// At most one of them may be given.
        case atMostOne = "at_most_one"
        /// At least one of them must be given.
        case atLeastOne = "at_least_one"
        /// All of them must be given.
        case all
    }

    public var rule: Rule
    public var names: [String]
    /// Applies only for these values of the command's `scopedBy` positional (nil: always).
    public var scope: [String]?

    public init(_ rule: Rule, _ names: [String], for scope: [String]? = nil) {
        self.rule = rule
        self.names = names
        self.scope = scope
    }
}

/// Answered at once, or through the single FIFO queue on the main actor (spec §1.5).
public enum Lane: String, Sendable {
    case control
    case queue
}

/// Which handler table in the app answers a command; `client` commands run in the CLI alone.
public enum HandlerGroup: String, Sendable, CaseIterable {
    case capture, system, history, doc, client
}

/// A named field of a command's result, with a short type description.
public struct ResultField: Sendable {
    public var name: String
    public var type: String
    public init(_ name: String, _ type: String) {
        self.name = name
        self.type = type
    }
}

/// One command: `inlay <name…> [positionals] [--flags]`.
public struct Command: Sendable {
    /// Space-separated words as typed: `doc add`, `status`.
    public var name: String
    public var summary: String
    /// Positionals in order, then flags.
    public var args: [Arg]
    public var groups: [ArgGroup]
    /// The positional whose value scopes args and groups (`type` for `doc add`). Nil when the
    /// scope can't be known in the CLI (e.g. `doc update`, where the app checks it against the
    /// annotation's own type).
    public var scopedBy: String?
    public var result: [ResultField]
    /// Changes app state: documents, history, settings, the clipboard, pins or what's on screen.
    /// (Writing an image file to an output path doesn't count.)
    public var mutates: Bool
    /// Changes a document's content (an undo step, or rasterize); these also take `--export [PATH]`.
    public var edits: Bool
    /// May wait for the human (the overlay, a manual scroll, the All-in-One picker).
    public var interactive: Bool
    public var lane: Lane
    public var handler: HandlerGroup
    /// Launches the app on demand when it isn't running (`status` and `cancel` don't).
    public var launchesApp: Bool
    /// Refused with `disabled` while Allow command-line control is off.
    public var gated: Bool
    /// The default `--timeout`, in seconds; flags in `Commands.longTimeoutFlags` raise it to
    /// `WireLimits.longTimeoutSeconds`.
    public var timeoutSeconds: Int
    public var examples: [String]

    public init(_ name: String, summary: String, args: [Arg] = [], groups: [ArgGroup] = [], scopedBy: String? = nil,
                result: [ResultField] = [], mutates: Bool = false, edits: Bool = false, interactive: Bool = false,
                lane: Lane = .queue, handler: HandlerGroup, launchesApp: Bool = true, gated: Bool = true,
                timeoutSeconds: Int = WireLimits.defaultTimeoutSeconds, examples: [String]) {
        self.name = name
        self.summary = summary
        self.args = args
        self.groups = groups
        self.scopedBy = scopedBy
        self.result = result
        self.mutates = mutates || edits
        self.edits = edits
        self.interactive = interactive
        self.lane = lane
        self.handler = handler
        self.launchesApp = launchesApp
        self.gated = gated
        self.timeoutSeconds = timeoutSeconds
        self.examples = examples
        if edits, !args.contains(where: { $0.name == "export" }) {
            self.args.append(Arg("export", .path, summary: "Export right after the edit (to PATH, or the default output directory); the result gains `export`.",
                                 valueOptional: true))
        }
    }

    /// `doc.add`.
    public var wire: String { Command.wire(name) }
    public static func wire(_ name: String) -> String { String(name.map { $0 == " " ? "." : $0 }) }

    /// The first word: `doc` for `doc add`, `status` for `status`.
    public var noun: String { name.split(separator: " ").first.map(String.init) ?? name }
    public var words: [String] { name.split(separator: " ").map(String.init) }

    public var positionals: [Arg] { args.filter { $0.kind == .positional } }
    public var flags: [Arg] { args.filter { $0.kind == .flag } }
    public func arg(_ name: String) -> Arg? { args.first { $0.name == name } }

    /// Runs in the app (has a handler there).
    public var needsApp: Bool { handler != .client }
}

// MARK: - Canonical JSON (describe, schema hash)

extension Arg {
    /// This arg as `describe` prints it; only fields that say something are included.
    public var json: JSON {
        var o: [(key: String, value: JSON)] = [("name", .string(name)), ("type", .string(type.rawValue))]
        if kind == .flag { o.append(("wire", .string(wireName))) }
        if required { o.append(("required", true)) }
        if !values.isEmpty { o.append(("values", .array(values.map { .string($0) }))) }
        if !keywords.isEmpty { o.append(("keywords", .array(keywords.map { .string($0) }))) }
        if let min { o.append(("min", .number(min))) }
        if let max { o.append(("max", .number(max))) }
        if let defaultValue { o.append(("default", defaultValue)) }
        if let defaultFrom { o.append(("default_from", .string(defaultFrom))) }
        if list { o.append(("list", true)) }
        if let minCount { o.append(("min_count", JSON(minCount))) }
        if let maxCount { o.append(("max_count", JSON(maxCount))) }
        if let scope { o.append(("for", .array(scope.map { .string($0) }))) }
        if !requires.isEmpty { o.append(("requires", .array(requires.map { .string($0) }))) }
        if valueOptional { o.append(("value_optional", true)) }
        if acceptsStdin { o.append(("stdin", true)) }
        if clientOnly { o.append(("client_only", true)) }
        o.append(("summary", .string(summary)))
        return .object(o)
    }
}

extension ArgGroup {
    public var json: JSON {
        var o: [(key: String, value: JSON)] = [("rule", .string(rule.rawValue)), ("args", .array(names.map { .string($0) }))]
        if let scope { o.append(("for", .array(scope.map { .string($0) }))) }
        return .object(o)
    }
}

extension Command {
    /// This command as `describe` prints it (spec §4).
    public var json: JSON {
        var o: [(key: String, value: JSON)] = [
            ("name", .string(name)), ("wire", .string(wire)), ("summary", .string(summary)),
            ("positionals", .array(positionals.map(\.json))), ("flags", .array(flags.map(\.json))),
        ]
        if !groups.isEmpty { o.append(("groups", .array(groups.map(\.json)))) }
        if let scopedBy { o.append(("scoped_by", .string(scopedBy))) }
        o.append(("result", .object(result.map { (key: $0.name, value: .string($0.type)) })))
        o += [
            ("mutates", .bool(mutates)), ("edits", .bool(edits)), ("needs_app", .bool(needsApp)),
            ("interactive", .bool(interactive)), ("lane", .string(lane.rawValue)), ("gated", .bool(gated)),
            ("timeout_s", JSON(timeoutSeconds)), ("examples", .array(examples.map { .string($0) })),
        ]
        return .object(o)
    }
}

// MARK: - Schema hash

public enum SchemaHash {
    /// FNV-1a, 64-bit: tiny, Foundation-free and stable across runs (unlike `Hasher`).
    public static func fnv1a64(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in text.utf8 {
            h ^= UInt64(b)
            h &*= 0x0000_0100_0000_01B3
        }
        return h
    }

    /// 16 lowercase hex digits.
    public static func hex(_ v: UInt64) -> String {
        let s = String(v, radix: 16)
        return String(repeating: "0", count: 16 - s.count) + s
    }
}
