// `inlay --help`, `inlay <noun> --help` and `inlay <command> --help`, generated from the command
// table (spec §4). Plain text, about 100 columns. Foundation-free.

public enum Help {
    public static func text(_ topic: HelpTopic) -> String {
        switch topic {
        case .top: top()
        case .noun(let noun): self.noun(noun)
        case .command(let name, let scope):
            Commands.command(named: name).map { command($0, scope: scope) } ?? top()
        }
    }

    /// Every noun, one line each.
    public static func top() -> String {
        var s = "inlay \(Commands.version) — drive the Inlay screenshot app from a shell.\n\n"
        s += "Usage: inlay <noun> <verb> [arguments] [--flags]\n\n"
        let width = Commands.nouns.map(\.name.count).max() ?? 0
        s += "Commands:\n"
        for (name, summary) in Commands.nouns { s += "  \(pad(name, width))  \(summary)\n" }
        let version = Arg("version", .bool, summary: "Print the version.", clientOnly: true)
        s += "\nGlobal flags:\n" + flagLines(Commands.globalFlags + [version], scope: nil)
        s += """

            Start with `inlay status`, then `inlay displays list` (screens and their frames in points), then e.g.
            `inlay capture area --display 1 --from 0,0 --to 800,600 --out ./a.png` or
            `inlay capture window --app Safari --out ./w.png` (covered windows too, never raised).

            Quiet by default: captures and edits are silent and headless (no sound, toast, editor or
            activation). --show (a visible editor) and --interactive (the human selects) opt in.

            Output is one JSON object on stdout: {"ok":true,"result":{…}} or {"ok":false,"error":{…}}.
            Exit codes: 0 ok, 1 failed, 2 usage, 3 app unreachable, 4 permission denied, 5 cancelled,
            6 not found, 7 busy, 8 disabled, 9 protocol mismatch, 124 timeout.

            Run `inlay <noun> --help` for its verbs, `inlay <noun> <verb> --help` for a command's flags,
            and `inlay describe` for the machine-readable reference.

            """
        return s
    }

    /// A noun's verbs.
    public static func noun(_ noun: String) -> String {
        let commands = Commands.all.filter { $0.noun == noun }
        guard !commands.isEmpty else { return top() }
        if commands.count == 1, commands[0].words.count == 1 { return command(commands[0], scope: nil) }
        let summary = Commands.nouns.first { $0.name == noun }?.summary ?? ""
        var s = "inlay \(noun) — \(summary)\n\nCommands:\n"
        let width = commands.map(\.name.count).max() ?? 0
        for c in commands { s += "  \(pad(c.name, width))  \(c.summary)\n" }
        s += "\nRun `inlay \(noun) <verb> --help` for a command's flags.\n"
        return s
    }

    /// One command: usage, arguments, flags (only those that apply to `scope`, if given), rules,
    /// examples and result.
    public static func command(_ c: Command, scope: String?) -> String {
        var s = "Usage: \(synopsis(c, scope: scope))\n\n\(c.summary)\n"
        let positionals = c.positionals
        if !positionals.isEmpty {
            s += "\nArguments:\n"
            let width = positionals.map { Validate.display($0).count }.max() ?? 0
            for p in positionals {
                var line = "  \(pad(Validate.display(p), width))  \(p.summary)"
                if p.type == .enum { line += " One of: \(p.values.joined(separator: ", "))." }
                if p.required { line += " Required." }
                s += line + "\n"
            }
        }
        let flags = c.flags.filter { $0.applies(to: scope) }
        if !flags.isEmpty {
            s += "\nFlags\(scope.map { " for \($0)" } ?? ""):\n" + flagLines(flags, scope: scope, showScope: scope == nil && c.scopedBy != nil)
        }
        let rules = c.groups.filter { g in scope == nil || g.scope == nil || g.scope!.contains(scope!) }
            .map { rule($0, c, showScope: scope == nil) }
        let requires = flags.filter { !$0.requires.isEmpty }
            .map { "\(Validate.display($0)) needs \($0.requires.compactMap { c.arg($0) }.map(Validate.display).joined(separator: " and "))" }
        if !rules.isEmpty || !requires.isEmpty {
            s += "\nRules:\n" + (rules + requires).map { "  \($0)\n" }.joined()
        }
        var examples = c.examples
        if let scope { examples = examples.filter { $0.contains(" \(scope) ") || $0.hasSuffix(" \(scope)") } }
        if !examples.isEmpty { s += "\nExamples:\n" + examples.map { "  \($0)\n" }.joined() }
        if !c.result.isEmpty { s += "\nResult: {" + c.result.map(\.name).joined(separator: ", ") + "}\n" }
        var notes: [String] = []
        let optIns = ["show", "interactive"].filter { c.arg($0) != nil }.map { "--\($0)" }
        if c.handler == .capture || c.handler == .doc {
            notes.append(optIns.isEmpty ? "silent and headless" : "silent and headless unless \(optIns.joined(separator: " or "))")
        }
        if c.interactive { notes.append("may wait for the human") }
        if c.handler != .client { notes.append(c.launchesApp ? "launches the app if needed" : "never launches the app") }
        notes.append("timeout \(c.timeoutSeconds) s")
        s += "\n" + notes.joined(separator: "; ").capitalizedFirst + ". Global flags: inlay --help.\n"
        return s
    }

    /// `inlay doc add DOC TYPE [flags]`.
    public static func synopsis(_ c: Command, scope: String? = nil) -> String {
        var parts = ["inlay", c.name]
        for p in c.positionals {
            var w = (scope != nil && p.name == c.scopedBy) ? scope! : Validate.display(p)
            if p.list { w += "…" }
            parts.append(p.required ? w : "[\(w)]")
        }
        if !c.flags.isEmpty { parts.append("[flags]") }
        return parts.joined(separator: " ")
    }

    /// How a value is written on the command line: `X,Y`, `PATH`, `a|b|c`.
    public static func placeholder(_ a: Arg) -> String {
        var base: String
        switch a.type {
        case .bool: return ""
        case .int, .number: base = "N"
        case .duration: base = "SECONDS"
        case .percent: base = "PERCENT"
        case .string: base = "TEXT"
        case .enum: base = a.values.count <= 6 && !a.list ? a.values.joined(separator: "|") : "VALUE"
        case .point: base = "X,Y"
        case .rect: base = "X,Y,W,H"
        case .points: base = "\"X,Y X,Y …\""
        case .color: base = "COLOR"
        case .path: base = "PATH"
        case .docID: base = "DOC"
        case .annotationID: base = "ID"
        case .historyID: base = "ID"
        }
        if a.list { base += ",…" }
        if a.valueOptional { base = "[\(base)]" }
        return base
    }

    static func flagLines(_ flags: [Arg], scope: String?, showScope: Bool = false) -> String {
        let heads = flags.map { f -> String in
            let ph = placeholder(f)
            var head = "--\(f.name)"
            if f.type == .bool, f.defaultValue == .bool(true) || f.defaultFrom != nil || f.defaultValue == nil { head = "--[no-]\(f.name)" }
            return ph.isEmpty ? head : "\(head) \(ph)"
        }
        let width = min(max(heads.map(\.count).max() ?? 0, 16), 30)
        var s = ""
        for (f, head) in zip(flags, heads) {
            var line = f.summary
            var extras: [String] = []
            if f.type == .enum, placeholder(f).hasPrefix("VALUE") { extras.append("one of: \(f.values.joined(separator: ", "))") }
            if !f.keywords.isEmpty, f.type != .enum { extras.append("or \(f.keywords.joined(separator: ", "))") }
            if f.min != nil || f.max != nil {
                extras.append("\(f.min.map { JSON.format($0) } ?? "")…\(f.max.map { JSON.format($0) } ?? "")")
            }
            if let d = f.defaultValue, !(f.type == .bool && d == .bool(false)) {
                extras.append("default \(d.string ?? d.serialized())")
            } else if let from = f.defaultFrom {
                extras.append("default from \(from)")
            }
            if f.list, let lo = f.minCount, let hi = f.maxCount, lo == hi { extras.append("\(lo) values") }
            if f.acceptsStdin { extras.append("- reads stdin") }
            if showScope, let fs = f.scope { extras.append("for \(fs.joined(separator: ", "))") }
            if !extras.isEmpty { line += " [\(extras.joined(separator: "; "))]" }
            s += head.count > width ? "  \(head)\n  \(pad("", width))  \(line)\n" : "  \(pad(head, width))  \(line)\n"
        }
        return s
    }

    static func rule(_ g: ArgGroup, _ c: Command, showScope: Bool) -> String {
        let names = g.names.compactMap { c.arg($0) }.map(Validate.display)
        let list = names.joined(separator: ", ")
        var text: String
        switch g.rule {
        case .exactlyOne: text = names.count == 1 ? "\(list) is required" : "exactly one of \(list)"
        case .atMostOne: text = "at most one of \(list)"
        case .atLeastOne: text = "at least one of \(list)"
        case .all: text = names.count == 1 ? "\(list) is required" : "\(names.joined(separator: " and ")) are required"
        }
        if showScope, let scope = g.scope { text = "\(scope.joined(separator: ", ")): \(text)" }
        return text
    }

    static func pad(_ s: String, _ width: Int) -> String {
        s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
    }
}

extension String {
    var capitalizedFirst: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst()
    }
}
