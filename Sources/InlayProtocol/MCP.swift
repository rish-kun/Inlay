// `inlay mcp`'s tools: every app command in the command table, offered to MCP clients (Claude
// Desktop, Cursor, Zed, …) as a tool with a JSON Schema built from its args. The table stays the one
// source of truth: a command added there (by any lane) becomes a tool with no change here.
// Foundation-free, like the rest of the protocol, and nothing here runs unless `inlay mcp` asks:
// the CLI's ordinary commands never touch it.

public enum MCP {
    /// Protocol versions this server speaks, newest first. A client asking for one of them gets it
    /// back; any other gets the newest (the spec's rule), and the client decides whether to go on.
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// Inline images are capped well below the app's 8 MB `--base64` limit: MCP clients pass them to
    /// a model, and the common hosts refuse images past about 5 MB of base64.
    public static let maxImageBytes = 3_750_000

    /// What a client shows the model before it uses any tool: the privacy rules from the agent skill
    /// (skills/inlay/SKILL.md) and the shortest useful loop, in tool names.
    public static let instructions = """
        Inlay takes and edits screenshots on this Mac through the running Inlay app, locally (no network, \
        except an Unsplash background asked for by name). The screen can show private things: ask the user \
        before every capture unless they asked for this one, prefer one window or a small area to a whole \
        display, and never copy, save or send an image elsewhere unless asked. Start with status (it never \
        launches the app; app_launch does). Then windows_list or displays_list, a capture (capture_window \
        with a window_id, capture_area), doc_preview with labels and grid to see your work, doc_add to annotate, \
        doc_export with an absolute out path, and doc_close when done. Annotation coordinates are pixels \
        of the captured image, origin top-left. Paths must be absolute. If a call fails with disabled, ask \
        the user to turn on Settings ▸ Advanced ▸ Allow command-line control in Inlay; you can't.
        """

    /// App commands that aren't tools, and why. (Commands the CLI answers itself, `describe`,
    /// `batch`, `install`, `uninstall` and `mcp`, aren't tools either: they have no app handler.)
    public static let excluded: [(wire: String, reason: String)] = [
        ("app.quit", "Quitting the user's app isn't a model's call; it would end the session for every client."),
        ("history.clear", "Deletes every kept capture at once; its --yes is a human's confirmation, which a tool call can't give."),
    ]

    /// Commands that change nothing in the app but write a file where the caller says: not read-only.
    static let writesFiles: Set<String> = ["doc.export"]

    /// Commands whose effect can't be undone from Inlay: they delete or discard something kept.
    static let destructive: Set<String> = ["history.delete", "doc.delete", "doc.close", "doc.rasterize", "prefs.forget"]

    // MARK: - Tools

    /// Whether a command is offered as a tool.
    public static func isTool(_ c: Command) -> Bool {
        c.needsApp && !excluded.contains { $0.wire == c.wire }
    }

    /// The commands offered as tools, in the table's order.
    public static var toolCommands: [Command] { Commands.all.filter(isTool) }

    /// `capture.window` → `capture_window`. Underscores, because several hosts allow only
    /// `[A-Za-z0-9_-]` in tool names.
    public static func toolName(_ c: Command) -> String {
        String(c.wire.map { $0 == "." || $0 == " " ? "_" : $0 })
    }

    public static func command(forTool name: String) -> Command? {
        toolCommands.first { toolName($0) == name }
    }

    /// One tool, as `tools/list` lists it.
    public static func tool(_ c: Command) -> JSON {
        // No title: "Doc add" says no more than doc_add, and every byte here goes to the model.
        [
            "name": .string(toolName(c)),
            "description": .string(description(c)),
            "inputSchema": inputSchema(c),
            "annotations": annotations(c),
        ]
    }

    public static var tools: [JSON] { toolCommands.map(tool) }

    /// The summary's first sentence and the rules a schema can't say (groups, scopes). Kept
    /// short: every tool's description goes to the model with each tools/list, so the long help
    /// (`inlay describe`) stays out, and so do the result's fields (results describe themselves).
    static func description(_ c: Command) -> String {
        var s = mcpText(firstSentence(c.summary))
        let rules = c.groups.compactMap { g -> String? in
            let names = g.names.compactMap { c.arg($0) }.filter { !$0.clientOnly }.map(\.wireName)
            guard names.count > 1 else { return nil }
            let list = names.joined(separator: ", ")
            let text: String
            switch g.rule {
            case .exactlyOne: text = "exactly one of \(list)"
            case .atMostOne: text = "at most one of \(list)"
            case .atLeastOne: text = "at least one of \(list)"
            case .all: text = "all of \(list)"
            }
            return g.scope.map { "\(text) (for \($0.joined(separator: ", ")))" } ?? text
        }
        if !rules.isEmpty { s += " Give " + rules.joined(separator: "; ") + "." }
        if let by = c.scopedBy { s += " Arguments marked \"For …\" apply only to those \(Arg.wireName(by)) values." }
        return s
    }

    /// `text` up to the end of its first sentence: a full stop outside brackets followed by a
    /// capital (so "e.g. a window" and "x,y." mid-sentence don't end it).
    static func firstSentence(_ text: String) -> String {
        let chars = Array(text)
        var depth = 0
        for (i, c) in chars.enumerated() {
            if c == "(" || c == "[" { depth += 1 } else if c == ")" || c == "]" { depth = max(0, depth - 1) }
            guard c == ".", depth == 0, i + 2 < chars.count, chars[i + 1] == " ", chars[i + 2].isUppercase else { continue }
            return String(chars[...i])
        }
        return text
    }

    /// MCP's hints. Read-only means the app's state is untouched (`mutates` in the table); a file
    /// written to the default output directory, as `doc preview` does, doesn't count, one written
    /// where the caller says does. Only commands that use the network are open-world.
    static func annotations(_ c: Command) -> JSON {
        let readOnly = !c.mutates && !writesFiles.contains(c.wire)
        // No title here: the tool's own says it.
        var o: [(key: String, value: JSON)] = [("readOnlyHint", .bool(readOnly))]
        // destructiveHint and idempotentHint mean something only for tools that change things, and
        // destructive defaults to true there, so it's always said.
        if !readOnly { o.append(("destructiveHint", .bool(destructive.contains(c.wire)))) }
        o.append(("openWorldHint", .bool(c.arg("unsplash") != nil)))
        return .object(o)
    }

    // MARK: - Input schema

    /// The command's args as a JSON Schema object. Rules across several args (groups, scopes)
    /// are in the descriptions instead: hosts reject `oneOf`/`allOf` at a tool schema's top level.
    public static func inputSchema(_ c: Command) -> JSON {
        var props: [(key: String, value: JSON)] = []
        var required: [JSON] = []
        for a in c.args where !a.clientOnly {
            props.append((a.wireName, property(a, in: c)))
            if a.required && a.scope == nil { required.append(.string(a.wireName)) }
        }
        var o: [(key: String, value: JSON)] = [("type", "object"), ("properties", .object(props))]
        if !required.isEmpty { o.append(("required", .array(required))) }
        o.append(("additionalProperties", false))
        return .object(o)
    }

    static func property(_ a: Arg, in c: Command) -> JSON {
        var p: [(key: String, value: JSON)]
        if c.wire == "settings.set", a.name == "value" {
            // Typed by the key (bool, number or text); settings_list lists each key's type.
            p = [("type", ["boolean", "number", "string"])]
        } else if a.valueOptional {
            // `--export` bare or with a path: true, or a path.
            p = [("anyOf", [["type": "boolean", "const": true], single(a)])]
        } else if a.list {
            p = [("type", "array"), ("items", single(a))]
            if let lo = a.minCount { p.append(("minItems", JSON(lo))) }
            if let hi = a.maxCount { p.append(("maxItems", JSON(hi))) }
        } else {
            p = single(a).object ?? []
        }
        if let d = a.defaultValue { p.append(("default", d)) }
        let description = argDescription(a)
        if !description.isEmpty { p.append(("description", .string(description))) }
        return .object(p)
    }

    /// One value of the arg's type, as JSON (the wire form: points `[x,y]`, rects `[x,y,w,h]`).
    static func single(_ a: Arg) -> JSON {
        func bounded(_ type: String) -> JSON {
            var o: [(key: String, value: JSON)] = [("type", .string(type))]
            if let lo = a.min { o.append(("minimum", .number(lo))) }
            if let hi = a.max { o.append(("maximum", .number(hi))) }
            return .object(o)
        }
        let numbers: (Int) -> JSON = { n in ["type": "array", "items": ["type": "number"], "minItems": JSON(n), "maxItems": JSON(n)] }
        switch a.type {
        case .int, .number, .duration, .percent:
            let n = bounded(a.type == .int ? "integer" : "number")
            // `main`/`mouse` for a display, besides its number.
            if a.keywords.isEmpty { return n }
            return ["anyOf": [n, ["type": "string", "enum": .array(a.keywords.map { .string($0) })]]]
        case .bool: return ["type": "boolean"]
        case .string: return ["type": "string"]
        case .enum: return ["type": "string", "enum": .array(a.values.map { .string($0) })]
        case .point: return numbers(2)
        case .rect: return numbers(4)
        case .points:
            var o: [(key: String, value: JSON)] = [("type", "array"), ("items", numbers(2))]
            if let lo = a.minCount { o.append(("minItems", JSON(lo))) }
            if let hi = a.maxCount { o.append(("maxItems", JSON(hi))) }
            return .object(o)
        case .color:
            return ["anyOf": [["type": "string", "pattern": "^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"],
                              ["type": "string", "enum": .array(colorNames.map { .string($0) })]]]
        case .path: return ["type": "string"]
        case .docID: return ["type": "string", "pattern": "^(d[0-9]+|last)$"]
        case .annotationID:
            let alternatives = (["a[0-9]+"] + a.keywords).joined(separator: "|")
            return ["type": "string", "pattern": .string("^(\(alternatives))$")]
        case .historyID: return ["type": "string", "pattern": "^(latest(~[0-9]+)?|[0-9A-Fa-f-]+)$"]
        }
    }

    /// The summary's first sentence, with what the schema can't say: the values it's for, its unit,
    /// what it needs. Ids whose pattern says it all have none of their own.
    /// The palette names a colour takes, each once (yellow is in both palettes).
    static let colorNames: [String] = {
        var seen = Set<String>()
        return (Commands.palette + Commands.highlighterPalette).filter { seen.insert($0).inserted }
    }()

    /// For an arg with a fixed set of values: `text` without a list of those values after a colon
    /// ("A finish: risograph, newsprint, …"), which the schema's enum already gives.
    static func withoutValueList(_ text: String, values: [String]) -> String {
        guard values.count > 1, let colon = text.firstIndex(of: ":") else { return text }
        let head = text[..<colon], tail = text[text.index(after: colon)...]
        guard values.filter({ tail.contains($0) }).count >= min(3, values.count) else { return text }
        var kept = String(head)
        while kept.last == " " { kept.removeLast() }
        return kept + "."
    }

    /// `text` without bracketed asides longer than `limit` characters (examples, background), which
    /// cost more than they tell; short ones (a default, a unit) stay.
    static func withoutLongAsides(_ text: String, limit: Int = 40) -> String {
        var out = "", aside = "", depth = 0
        for c in text {
            if c == "(" { depth += 1 }
            if depth > 0 { aside.append(c) } else { out.append(c) }
            if c == ")", depth > 0 {
                depth -= 1
                if depth == 0 {
                    if aside.count <= limit || aside.lowercased().contains("default") { out += aside } else if out.last == " " { out.removeLast() }
                    aside = ""
                }
            }
        }
        return out + aside
    }

    static func argDescription(_ a: Arg) -> String {
        var parts: [String] = []
        if let scope = a.scope { parts.append("For \(scope.joined(separator: ", ")).") }
        if a.name == "base64" {
            parts.append("Return the image as image content (at most \(JSON.format(Double(maxImageBytes) / 1_000_000)) MB); the file is written too.")
        } else if a.name == "export", a.valueOptional {
            parts.append("Export after the edit: true for the default output directory, or a path (overwritten each step).")
        } else if ![.docID, .historyID].contains(a.type) {
            var text = withoutLongAsides(mcpText(firstSentence(a.summary)))
            if a.type == .enum { text = withoutValueList(text, values: a.values) }
            parts.append(text)
        }
        switch a.type {
        case .path: parts.append("Absolute.")
        case .rect where !a.summary.contains("x,y,w,h"): parts.append("[x, y, width, height].")
        case .duration: parts.append("Seconds.")
        case .percent: parts.append("Percent.")
        default: break
        }
        if !a.requires.isEmpty { parts.append("Needs " + a.requires.map(Arg.wireName).joined(separator: " and ") + ".") }
        return parts.joined(separator: " ")
    }

    /// The table's text speaks the command line (`--max-height`, `--no-shadow`); a tool's caller
    /// sees argument names (`max_height`, `shadow: false`).
    static func mcpText(_ text: String) -> String {
        var out = ""
        let chars = Array(text)
        var i = 0
        func isNameChar(_ c: Character) -> Bool { (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "-" }
        while i < chars.count {
            if chars[i] == "-", i + 2 < chars.count, chars[i + 1] == "-", chars[i + 2] >= "a", chars[i + 2] <= "z",
               i == 0 || !isNameChar(chars[i - 1]) {
                var j = i + 2
                while j < chars.count, isNameChar(chars[j]) { j += 1 }
                var name = String(chars[(i + 2)..<j])
                while name.hasSuffix("-") { name.removeLast(); j -= 1 }
                if name.hasPrefix("no-") {
                    out += Arg.wireName(String(name.dropFirst(3))) + ": false"
                } else {
                    out += Arg.wireName(name)
                }
                i = j
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return commandNames(out)
    }

    /// `inlay cancel` in running text → `cancel`, the tool.
    static func commandNames(_ text: String) -> String {
        let parts = text.split(separator: "inlay ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1 else { return text }
        var out = parts[0]
        for part in parts.dropFirst() {
            let words = part.split(separator: " ", maxSplits: 2).map(String.init)
            var replaced = false
            for n in stride(from: min(words.count, 2), through: 1, by: -1) {
                let name = words.prefix(n).joined(separator: " ")
                if let c = Commands.command(named: name), c.name == name, isTool(c) {
                    out += toolName(c) + (words.count > n ? " " + words.dropFirst(n).joined(separator: " ") : "")
                    replaced = true
                    break
                }
            }
            if !replaced { out += "inlay " + part }
        }
        return out
    }

    /// The validator names positionals as the command line shows them (`DOC`); a tool's caller
    /// knows them by argument name (`doc`).
    static func argumentNames(_ text: String, for command: Command?) -> String {
        var out = mcpText(text)
        for a in command?.positionals ?? [] {
            out = replacingWord(a.name.uppercased(), with: a.wireName, in: out)
        }
        return out
    }

    static func replacingWord(_ word: String, with replacement: String, in text: String) -> String {
        let chars = Array(text), target = Array(word)
        func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "-" }
        var out = ""
        var i = 0
        while i < chars.count {
            if i + target.count <= chars.count, Array(chars[i..<(i + target.count)]) == target,
               i == 0 || !isWordChar(chars[i - 1]), i + target.count == chars.count || !isWordChar(chars[i + target.count]) {
                out += replacement
                i += target.count
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    /// The CLI's hints name `inlay` commands; a tool's caller needs the tool instead.
    public static func hint(_ hint: String?) -> String? {
        guard let hint else { return nil }
        guard hint.hasPrefix("inlay ") else { return mcpText(hint) }
        let words = hint.dropFirst(6).split(separator: " ").map(String.init)
        for n in stride(from: min(words.count, 2), through: 1, by: -1) {
            let name = words.prefix(n).joined(separator: " ")
            guard let c = Commands.command(named: name), c.name == name else { continue }
            let rest = words.dropFirst(n)
            guard isTool(c) else { break }
            if rest.contains("--help") { return "Check the arguments against the \(toolName(c)) tool's input schema." }
            return rest.isEmpty ? "Call \(toolName(c))." : "Call \(toolName(c)) (\(mcpText(rest.joined(separator: " "))))."
        }
        if hint == "inlay describe" { return "tools/list lists every tool." }
        return hint
    }
}

// MARK: - Base64

public enum Base64 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

    /// Standard base64 with padding, for image content (no Foundation in the CLI).
    public static func encode(_ bytes: [UInt8]) -> String {
        var out = [UInt8]()
        out.reserveCapacity((bytes.count + 2) / 3 * 4)
        var i = 0
        while i + 2 < bytes.count {
            let n = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
            out += [alphabet[Int(n >> 18 & 63)], alphabet[Int(n >> 12 & 63)], alphabet[Int(n >> 6 & 63)], alphabet[Int(n & 63)]]
            i += 3
        }
        let left = bytes.count - i
        if left > 0 {
            let n = UInt32(bytes[i]) << 16 | (left == 2 ? UInt32(bytes[i + 1]) << 8 : 0)
            out += [alphabet[Int(n >> 18 & 63)], alphabet[Int(n >> 12 & 63)],
                    left == 2 ? alphabet[Int(n >> 6 & 63)] : UInt8(ascii: "="), UInt8(ascii: "=")]
        }
        return String(decoding: out, as: UTF8.self)
    }
}
