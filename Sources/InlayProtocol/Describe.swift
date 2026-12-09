// `inlay describe`: the command table as one JSON document (spec §4), one command, or a readable
// Markdown reference. Runs without the app; deterministic (no paths or machine state), so a
// checked-in copy (docs/agents/inlay-commands.json) can be compared with it. Foundation-free.

public enum Describe {
    /// The whole reference.
    public static func document() -> JSON {
        [
            "name": "inlay",
            "version": .string(Commands.version),
            "protocol": JSON(protocolVersion),
            "schema_hash": .string(Commands.schemaHash),
            "usage": "inlay <noun> <verb> [positionals] [--flags]",
            "conventions": conventions,
            "exit_codes": .object(ErrorCode.exitCodeMeanings.map { (key: String($0.code), value: .string($0.meaning)) }),
            "error_codes": .object(ErrorCode.allCases.map { (key: $0.rawValue, value: JSON(Int($0.exitCode))) }),
            "global_flags": .array(Commands.globalFlags.map(\.json)),
            "commands": .array(Commands.all.map(\.json)),
            "settings": .array(Commands.settings.map(\.json)),
            "types": types,
        ]
    }

    /// One command, as it appears in `commands`.
    public static func command(_ c: Command) -> JSON { c.json }

    static var conventions: JSON {
        [
            "output": "One JSON object on stdout: {\"ok\":true,\"result\":{…}} or {\"ok\":false,\"error\":{\"code\",\"message\",\"hint\"?}}. Errors also print one line on stderr. --pretty indents; --text prints a short summary instead.",
            "flags": "Long form only (-h aside). Booleans take --x / --no-x. Points are x,y, rects x,y,w,h, lists comma-separated. --name=value works too. A command's own --text shadows the global one.",
            "wire": "Args are sent with snake_case names (max-height → max_height); points [x,y], rects [x,y,w,h]. Only the flags given are sent; the app applies defaults (those listed here are documentation; highlight's colour defaults to yellow).",
            "coordinates": [
                "screen": "global points, origin top-left of the main display, y down (capture rects, window frames, displays)",
                "document": "image pixels of the document's base image, origin top-left, y down (annotations, crop); may go past the image",
                "preview": "document pixel = origin + preview pixel / preview_scale (doc preview's origin and preview_scale); --grid labels are document pixels",
            ],
            "ids": [
                "doc": "d<N> (unique for the app run) or last",
                "annotation": "a<N> (unique within its document, never reused)",
                "history": "entry id, latest or latest~N",
                "window": "CGWindowID (windows list)",
                "display": "main, mouse, an index from 1, or a CGDirectDisplayID",
            ],
            "colors": [
                "forms": ["#RRGGBB", "#RRGGBBAA", "palette name"],
                "palette": .array(Commands.palette.map { .string($0) }),
                "palette_hex": .object(zip(Commands.palette, Commands.paletteHex).map { (key: $0, value: .string($1)) }),
                "highlighter": .array(Commands.highlighterPalette.map { .string($0) }),
                "highlighter_hex": .object(zip(Commands.highlighterPalette, Commands.highlighterPaletteHex).map { (key: $0, value: .string($1)) }),
            ],
            "size_steps": [
                "stroke_pt": JSON(Commands.strokeWidths),
                "font_pt": JSON(Commands.fontSizes),
                "counter_radius_pt": JSON(Commands.counterRadii),
                "magnifier_zoom": JSON(Commands.magnifierZooms),
            ],
            "backdrop": [
                "presets": .array(Commands.backdropPresets.map { .string($0) }),
                "aspects": .array(Commands.backdropAspects.map { .string($0) }),
            ],
            "files": "The app writes images itself: to --out PATH, else <doc>-<n>.png in the per-user output directory ($INLAY_OUT_DIR overrides; files older than 24 h are swept). --stdout streams the bytes (JSON then goes to stderr); --base64 adds `data` (at most 8 MB). Relative paths are resolved against the caller's working directory. Files are never overwritten without --force.",
            "app": "The running Inlay app does the work over a per-user Unix socket; the CLI launches it hidden when needed (not for status, cancel or app quit; --no-launch never does). Allow command-line control must be on in Settings ▸ Advanced, or commands fail with disabled.",
            "quiet": "Command-line work is silent and headless: no sound, flash, countdown, toast, editor or card, and nothing is activated or raised. --show (a visible editor) and --interactive (the human selects) are the opt-ins for anything visible; --then copy,save,edit,pin,card runs only the actions asked for. Settings key notify-on-command-line-capture (off by default) shows a toast for each capture.",
            "workflow": "1. inlay status. 2. inlay displays list: the screens and their frames in points. 3. capture: capture area --display N --from X,Y --to X,Y (or --rect), capture window --app NAME|BUNDLE_ID [--title T] or --window-id ID (from windows list; works for covered windows, without raising them), or capture fullscreen --display N. 4. doc add / doc preview --labels --grid 200 to check / doc export --out PATH.",
            "idempotence":"update, delete, crop, backdrop, resize, spotlight and settings set set state; doc add --key K returns the annotation already added with K (existing: true).",
        ]
    }

    /// Value forms, and the annotation JSON form (§3.4) as a JSON Schema built from `doc add`'s flags.
    static var types: JSON {
        var forms: [(key: String, value: JSON)] = [
            ("int", "whole number"), ("number", "number"), ("bool", "--x / --no-x (JSON true/false)"),
            ("string", "text"), ("enum", "one of `values`"),
            ("point", "x,y (JSON [x,y])"), ("rect", "x,y,w,h with w,h > 0 (JSON [x,y,w,h])"),
            ("points", "\"x,y x,y …\" (JSON [[x,y],…])"), ("color", "#RRGGBB, #RRGGBBAA or a palette name"),
            ("path", "file or folder; made absolute against the caller's cwd; - reads stdin where `stdin` is true"),
            ("doc_id", "d<N> or last"), ("annotation_id", "a<N>"), ("history_id", "entry id, latest or latest~N"),
            ("duration", "seconds, fractions allowed"), ("percent", "150 or 150%"),
        ]
        forms.append(("annotation", annotationSchema))
        return .object(forms)
    }

    static var annotationSchema: JSON {
        var props: [(key: String, value: JSON)] = [
            ("id", ["type": "string", "pattern": "^a[0-9]+$"]),
            ("type", ["type": "string", "enum": .array(Commands.annotationTypes.map { .string($0) })]),
        ]
        let addOnly: Set<String> = ["recognize", "file", "clipboard", "source-scale", "key", "select", "export"]
        if let add = Commands.command(named: "doc add") {
            for a in add.flags where !addOnly.contains(a.name) {
                var p: [(key: String, value: JSON)] = []
                switch a.type {
                case .int: p.append(("type", "integer"))
                case .number, .duration, .percent: p.append(("type", "number"))
                case .bool: p.append(("type", "boolean"))
                case .point: p += [("type", "array"), ("items", ["type": "number"]), ("minItems", 2), ("maxItems", 2)]
                case .rect: p += [("type", "array"), ("items", ["type": "number"]), ("minItems", 4), ("maxItems", 4)]
                case .points:
                    p += [("type", "array"), ("items", ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2])]
                default: p.append(("type", "string"))
                }
                if !a.values.isEmpty { p.append(("enum", .array(a.values.map { .string($0) }))) }
                if let lo = a.min { p.append(("minimum", .number(lo))) }
                if let hi = a.max { p.append(("maximum", .number(hi))) }
                if let scope = a.scope { p.append(("x-for", .array(scope.map { .string($0) }))) }
                p.append(("description", .string(a.summary)))
                if a.name == "via" { p[0].value = ["array", "null"] }
                props.append((a.wireName, .object(p)))
            }
        }
        props.append(("words", ["type": "integer", "x-for": ["blur"],
                                "description": "Words covered (blur's -text modes only; output only)."]))
        props.append(("bounds", ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4,
                                 "description": "Bounding box x,y,w,h in document pixels (output only)."]))
        return [
            "type": "object",
            "description": "An annotation as doc annotations prints it and batch accepts; fields mirror doc add's flags.",
            "properties": .object(props),
            "required": ["id", "type"],
        ]
    }

    // MARK: - Markdown

    /// A readable reference: conventions, global flags, then every command.
    public static func markdown(only: Command? = nil) -> String {
        if let only { return commandMarkdown(only) }
        var s = "# inlay \(Commands.version) command reference\n\n"
        s += "`inlay <noun> <verb> [positionals] [--flags]`. Protocol \(protocolVersion), schema `\(Commands.schemaHash)`.\n\n"
        s += "## Conventions\n\n"
        if let conv = conventions.object {
            for (k, v) in conv {
                if let text = v.string { s += "- **\(k)**: \(text)\n" }
            }
        }
        s += "- **coordinates**: screen = global points, top-left of the main display, y down; document = image pixels, top-left, y down.\n"
        s += "- **colors**: \(Commands.palette.joined(separator: " ")); highlighter: \(Commands.highlighterPalette.joined(separator: " ")).\n"
        s += "- **sizes** (`--size 0…7`): stroke \(Commands.strokeWidths.map { JSON.format($0) }.joined(separator: "/")) pt, font \(Commands.fontSizes.map { JSON.format($0) }.joined(separator: "/")) pt.\n\n"
        s += "## Exit codes\n\n| Exit | Meaning |\n|---|---|\n"
        for (code, meaning) in ErrorCode.exitCodeMeanings { s += "| \(code) | \(meaning) |\n" }
        s += "\n## Global flags\n\n" + argTable(Commands.globalFlags)
        for (noun, summary) in Commands.nouns {
            s += "\n## \(noun)\n\n\(summary)\n"
            for c in Commands.all where c.noun == noun { s += "\n" + commandMarkdown(c, level: "###") }
        }
        s += "\n## Settings keys\n\n" + argTable(Commands.settings)
        return s
    }

    static func commandMarkdown(_ c: Command, level: String = "##") -> String {
        var s = "\(level) `\(Help.synopsis(c))`\n\n\(c.summary)\n\n"
        if !c.args.isEmpty { s += argTable(c.args) + "\n" }
        let rules = c.groups.map { Help.rule($0, c, showScope: true) }
        if !rules.isEmpty { s += "Rules: " + rules.joined(separator: "; ") + ".\n\n" }
        if !c.result.isEmpty { s += "Result: `{" + c.result.map { "\($0.name): \($0.type)" }.joined(separator: ", ") + "}`\n\n" }
        s += "```sh\n" + c.examples.joined(separator: "\n") + "\n```\n"
        return s
    }

    static func argTable(_ args: [Arg]) -> String {
        var s = "| Argument | Type | Default | Description |\n|---|---|---|---|\n"
        for a in args {
            var type = a.type.rawValue
            if !a.values.isEmpty { type = a.values.joined(separator: " \\| ") }
            if let lo = a.min, let hi = a.max { type += " \(JSON.format(lo))…\(JSON.format(hi))" }
            if a.list { type += " (list)" }
            let name = a.kind == .flag ? "`--\(a.name)`" : "`\(a.name.uppercased())`"
            var d = a.defaultValue.map { $0.string ?? $0.serialized() } ?? a.defaultFrom.map { "from \($0)" } ?? ""
            if a.required { d = "required" }
            var desc = a.summary
            if let scope = a.scope { desc += " For: \(scope.joined(separator: ", "))." }
            if a.acceptsStdin { desc += " `-` reads stdin." }
            s += "| \(name) | \(type) | \(d) | \(desc.replacingPipes) |\n"
        }
        return s
    }
}

extension String {
    var replacingPipes: String {
        var out = ""
        for ch in self { if ch == "|" { out += "\\|" } else { out.append(ch) } }
        return out
    }
}
