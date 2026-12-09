// argv → a checked request, from the command table (spec §3.1). Foundation-free.
//
// Grammar: `inlay [global flags] <noun> [<verb>] [positionals] [--flags]`. Global flags may also
// come after the command; a command's own flag shadows a global flag of the same name (only
// `--text` on `doc add`/`doc update`, Step 0 notes). Flags are long only (`-h` aside), booleans take
// `--x`/`--no-x`, and `--name=value` works for any flag. `--` ends flags.

/// The CLI's own options (`Commands.globalFlags`).
public struct GlobalOptions: Sendable, Equatable {
    public enum Output: Sendable, Equatable { case json, text }
    public var output: Output = .json
    public var pretty = false
    /// `--timeout`, in seconds.
    public var timeout: Double?
    public var launch = true
    /// `--socket`, made absolute.
    public var socket: String?
    public init() {}
}

/// What `--help` (or `inlay help …`) asks about.
public enum HelpTopic: Sendable, Equatable {
    case top
    case noun(String)
    /// A command, and the scoping value if one was given (`inlay doc add arrow --help`).
    case command(String, scope: String?)
}

/// A parsed, checked command line.
public struct Invocation: Sendable {
    public var command: Command
    /// Checked args by wire name, client-only ones included.
    public var args: JSON
    public var options: GlobalOptions
    /// The wire name of the arg given as `-` (reads stdin), if any.
    public var stdinArg: String?

    /// `--timeout`, else the command's default (raised for interactive, manual or delayed work).
    public var timeoutSeconds: Double {
        options.timeout ?? ArgParser.defaultTimeout(command, args: args)
    }

    /// A client-only bool such as `--stdout`.
    public func clientFlag(_ name: String) -> Bool { args[Arg.wireName(name)]?.bool == true }

    /// The request to send: client-only args dropped, `timeout_ms` set.
    public func request(id: String) -> Request {
        let clientOnly = Set(command.args.filter(\.clientOnly).map(\.wireName))
        let sent = (args.object ?? []).filter { !clientOnly.contains($0.key) }
        return Request(id: id, cmd: command.wire, args: .object(sent), timeoutMs: Int(timeoutSeconds * 1000))
    }
}

public enum ParseOutcome: Sendable {
    case help(HelpTopic)
    case version
    case run(Invocation)
}

public enum ArgParser {
    /// Parses `argv` (without the program name). The options are returned even when parsing fails,
    /// so the error can be printed the way the caller asked (`--text`, `--pretty`).
    public static func parse(_ argv: [String], context: ValidationContext = ValidationContext())
        -> (options: GlobalOptions, outcome: Result<ParseOutcome, ArgError>) {
        var p = Parser(argv: argv, context: context)
        do {
            let outcome = try p.run()
            return (p.options, .success(outcome))
        } catch {
            return (p.options, .failure(error))
        }
    }

    /// The command's default timeout for these args, in seconds (spec §1.5).
    public static func defaultTimeout(_ command: Command, args: JSON) -> Double {
        var long = false
        for name in Commands.longTimeoutFlags where command.arg(name) != nil {
            guard let v = args[Arg.wireName(name)] else { continue }
            if v == .bool(true) || (v.double ?? 0) > 0 { long = true }
        }
        return Double(long ? WireLimits.longTimeoutSeconds : command.timeoutSeconds)
    }
}

private struct Parser {
    let argv: [String]
    let context: ValidationContext
    var options = GlobalOptions()
    var i = 0
    var help = false
    var flagsEnded = false
    var sawJSON = false, sawText = false
    /// The first mistake in the words, reported unless `--help` turns up later.
    var deferred: ArgError?

    init(argv: [String], context: ValidationContext) {
        self.argv = argv
        self.context = context
    }

    mutating func next() -> String? {
        guard i < argv.count else { return nil }
        defer { i += 1 }
        return argv[i]
    }

    /// `--name`, `--name=value` → (name, inline value); nil for anything else.
    func flagName(_ tok: String) -> (name: String, inline: String?)? {
        guard !flagsEnded, tok.hasPrefix("--"), tok.count > 2 else { return nil }
        let body = tok.dropFirst(2)
        if let eq = body.firstIndex(of: "=") { return (String(body[..<eq]), String(body[body.index(after: eq)...])) }
        return (String(body), nil)
    }

    /// The flag `name` (or `no-name` of a bool) among `args`, and the value a bare `--no-x` means.
    static func lookup(_ name: String, in args: [Arg]) -> (arg: Arg, negated: Bool)? {
        if let a = args.first(where: { $0.name == name && $0.kind == .flag }) { return (a, false) }
        if name.hasPrefix("no-"), let a = args.first(where: { $0.name == String(name.dropFirst(3)) && $0.kind == .flag && $0.type == .bool }) {
            return (a, true)
        }
        return nil
    }

    /// The flag's value as text (or JSON true for a bare bool / value-optional flag).
    mutating func value(for arg: Arg, negated: Bool, inline: String?, hint: String) throws(ArgError) -> JSON {
        if arg.type == .bool {
            if negated {
                if inline != nil { throw ArgError("--no-\(arg.name) doesn't take a value.", hint: hint) }
                return false
            }
            return inline.map { .string($0) } ?? true
        }
        if negated { throw ArgError("--no-\(arg.name) isn't a flag; \(Validate.display(arg)) takes a value.", hint: hint) }
        if let inline { return .string(inline) }
        if arg.valueOptional {
            if i < argv.count, !argv[i].hasPrefix("-") { return .string(next()!) }
            return true
        }
        guard let v = next() else { throw ArgError("\(Validate.display(arg)) needs a value.", hint: hint) }
        return .string(v)
    }

    mutating func applyGlobal(_ arg: Arg, _ v: JSON) throws(ArgError) {
        let value = try Validate.normalize(v, for: arg, context: context)
        switch arg.name {
        case "json":
            if value.bool == true { sawJSON = true; options.output = .json }
        case "text":
            if value.bool == true { sawText = true; options.output = .text } else { options.output = .json }
        case "pretty": options.pretty = value.bool ?? false
        case "timeout": options.timeout = value.double
        case "launch": options.launch = value.bool ?? true
        case "socket": options.socket = value.string
        case "help": if value.bool == true { help = true }
        default: break
        }
    }

    /// Handles a global flag or `-h`; false if `tok` isn't one.
    mutating func global(_ tok: String) throws(ArgError) -> Bool {
        if !flagsEnded, tok == "-h" { help = true; return true }
        guard let (name, inline) = flagName(tok), let (arg, negated) = Parser.lookup(name, in: Commands.globalFlags) else { return false }
        try applyGlobal(arg, try value(for: arg, negated: negated, inline: inline, hint: "inlay --help"))
        return true
    }

    mutating func run() throws(ArgError) -> ParseOutcome {
        // 1. The command words, with global flags allowed among them.
        var words: [String] = []
        var command: Command?
        var helpWords = false
        while command == nil, let tok = next() {
            if !flagsEnded, tok == "--" { flagsEnded = true; continue }
            if try global(tok) { continue }
            if !flagsEnded, tok == "--version" { return .version }
            if !flagsEnded, tok.hasPrefix("-"), tok != "-" {
                let error = ArgError("\(tok) isn't a global flag; put a command's flags after the command.", hint: "inlay --help")
                // Its value (if any) would be misread as the command, so only carry on to find --help.
                guard help || argv[i...].contains(where: { $0 == "--help" || $0 == "-h" }) else { throw error }
                if deferred == nil { deferred = error }
                continue
            }
            if words.isEmpty, tok == "help", !helpWords { helpWords = true; help = true; continue }
            words.append(tok)
            let name = words.joined(separator: " ")
            if let c = Commands.command(named: name), c.name == name {
                command = c
            } else if words.count == 1, Commands.all.contains(where: { $0.noun == tok }) {
                continue   // a noun: the verb comes next
            } else {
                if help, words.count > 1, Commands.all.contains(where: { $0.noun == words[0] }) { return .help(.noun(words[0])) }
                throw unknown(words)
            }
        }
        guard let command else {
            if help, words.isEmpty { return .help(.top) }
            if let deferred { throw deferred }
            if words.isEmpty { return .help(.top) }
            // A noun without its verb.
            if help { return .help(.noun(words[0])) }
            let verbs = Commands.all.filter { $0.noun == words[0] }.map { $0.words.dropFirst().joined(separator: " ") }
            throw ArgError("inlay \(words[0]) needs one of: \(verbs.joined(separator: ", ")).", hint: "inlay \(words[0]) --help")
        }
        let hint = "inlay \(command.name) --help"

        // 2. Positionals and flags.
        var positionals: [String] = []
        var flags: [(key: String, value: JSON)] = []
        while let tok = next() {
            if !flagsEnded, tok == "--" { flagsEnded = true; continue }
            if let (name, inline) = flagName(tok) {
                if let (arg, negated) = Parser.lookup(name, in: command.flags) {
                    var v = try value(for: arg, negated: negated, inline: inline, hint: hint)
                    // `\n` in --text means a new line (a shell can't easily pass one).
                    if arg.name == "text", arg.type == .string, case .string(let s) = v { v = .string(Parser.unescape(s)) }
                    if let k = flags.firstIndex(where: { $0.key == arg.wireName }) {
                        guard arg.list, case .string(let old) = flags[k].value, case .string(let new) = v else {
                            if deferred == nil { deferred = ArgError("\(Validate.display(arg)) is given twice.", hint: hint) }
                            continue
                        }
                        flags[k].value = .string(old + "," + new)
                    } else {
                        flags.append((key: arg.wireName, value: v))
                    }
                    continue
                }
                if try global(tok) { continue }
                var message = "\(command.name) has no flag --\(name)."
                let names = command.flags.map(\.name) + Commands.globalFlags.map(\.name)
                if let near = Suggest.closest(name, in: names) { message += " Did you mean --\(near)?" }
                if deferred == nil { deferred = ArgError(message, hint: hint) }
                continue
            }
            if try global(tok) { continue }
            if !flagsEnded, tok.hasPrefix("-"), tok != "-", Validate.number(tok) == nil {
                if deferred == nil { deferred = ArgError("Unknown option \(tok); flags are long (--name), and -h is help.", hint: hint) }
                continue
            }
            positionals.append(tok)
        }

        if help {
            var scope: String?
            if let s = command.scopedBy, let scoping = command.arg(s) {
                scope = positionals.first(where: { scoping.values.contains($0) })
            }
            return .help(.command(command.name, scope: scope))
        }
        if let deferred { throw deferred }
        if sawJSON, sawText, !(command.arg("text")?.kind == .flag) {
            throw ArgError("--json and --text can't be combined.", hint: hint)
        }

        // 3. Positionals by place; a list positional takes the rest.
        var pairs: [(key: String, value: JSON)] = []
        var rest = positionals[...]
        for p in command.positionals {
            guard let first = rest.first else { break }
            if p.list {
                pairs.append((key: p.wireName, value: .array(rest.map { .string($0) })))
                rest = []
            } else {
                pairs.append((key: p.wireName, value: .string(first)))
                rest = rest.dropFirst()
            }
        }
        if let extra = rest.first {
            let names = command.positionals.map { Validate.display($0) }
            let takes = names.isEmpty ? "takes no arguments" : "takes \(names.joined(separator: " "))"
            throw ArgError("Unexpected argument \(extra): \(command.name) \(takes).", hint: hint)
        }
        pairs += flags

        // 4. Check and normalize against the table.
        var ctx = context
        ctx.allowStdin = true
        ctx.allowClientOnly = true
        let args = try Validate.args(.object(pairs), for: command, context: ctx)
        let stdinArgs = (args.object ?? []).filter { pair in
            pair.value == "-" && command.args.contains { $0.wireName == pair.key && $0.acceptsStdin }
        }.map(\.key)
        if stdinArgs.count > 1 { throw ArgError("Only one argument can read stdin (-).", hint: hint) }
        return .run(Invocation(command: command, args: args, options: options, stdinArg: stdinArgs.first))
    }

    func unknown(_ words: [String]) -> ArgError {
        let typed = words.joined(separator: " ")
        var message = "Unknown command: \(typed)."
        var hint = "inlay --help"
        if words.count >= 2, Commands.all.contains(where: { $0.noun == words[0] }) {
            let verbs = Commands.all.filter { $0.noun == words[0] }.map(\.name)
            if let near = Suggest.closest(typed, in: verbs) { message += " Did you mean \(near)?" }
            hint = "inlay \(words[0]) --help"
        } else {
            let names = Commands.nouns.map(\.name)
            if let near = Suggest.closest(words[0], in: names) { message += " Did you mean \(near)?" }
        }
        return ArgError(.unknownCommand, message, hint: hint)
    }

    /// `\n` → new line, `\t` → tab, `\\` → `\`; any other backslash stays.
    static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        var escaping = false
        for ch in s {
            if escaping {
                switch ch {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                default: out.append("\\"); out.append(ch)
                }
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else {
                out.append(ch)
            }
        }
        if escaping { out.append("\\") }
        return out
    }
}
