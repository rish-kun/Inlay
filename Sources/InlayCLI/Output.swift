// Printing results and errors (spec §3.1, §1.6): one JSON object on stdout by default,
// `--pretty` indented, `--text` a short summary; errors also get one line on stderr. With
// `--stdout` the image bytes go to stdout and the JSON to stderr.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

struct Output {
    var options: GlobalOptions
    /// `--stdout`: stdout carries image bytes, so JSON goes to stderr.
    var jsonToStderr = false

    init(options: GlobalOptions) { self.options = options }

    private var jsonFD: Int32 { jsonToStderr ? 2 : 1 }

    /// Prints `json` as is (describe), honouring --pretty.
    func raw(_ json: JSON) {
        IO.write(1, json.serialized(pretty: options.pretty) + "\n")
    }

    /// `{"ok":true,"result":…}`, or the text summary. Returns the exit code (0).
    @discardableResult
    func success(_ result: JSON, command: Command) -> Int32 {
        if options.output == .text, !jsonToStderr {
            let text = TextSummary.render(result, command: command)
            if !text.isEmpty { IO.write(1, text.hasSuffix("\n") ? text : text + "\n") }
        } else {
            let envelope: JSON = ["ok": true, "result": result]
            IO.write(jsonFD, envelope.serialized(pretty: options.pretty) + "\n")
        }
        return 0
    }

    /// `{"ok":false,"error":…}` on stdout (or the text form), plus one line on stderr. Returns
    /// the exit code.
    @discardableResult
    func failure(_ error: ErrorInfo, exitCode: Int32? = nil) -> Int32 {
        if options.output == .text {
            IO.write(2, Output.line(error) + "\n")
        } else {
            let envelope: JSON = ["ok": false, "error": error.json]
            IO.write(jsonFD, envelope.serialized(pretty: options.pretty) + "\n")
            if !jsonToStderr { IO.write(2, Output.line(error) + "\n") }
        }
        return exitCode ?? error.code.exitCode
    }

    func failure(_ e: ClientError) -> Int32 { failure(e.info, exitCode: e.exitCode) }

    /// `inlay: message (try: hint)`, on one line.
    static func line(_ e: ErrorInfo) -> String {
        var s = "inlay: " + e.message
        if let hint = e.hint { s += " (try: \(hint))" }
        return s.split(separator: "\n").joined(separator: " ")
    }

    static func warn(_ message: String) { IO.write(2, "inlay: warning: \(message)\n") }
}

/// `--text`: a few readable lines instead of JSON.
enum TextSummary {
    static func render(_ result: JSON, command: Command) -> String {
        if command.wire == "status" { return status(result) }
        guard let pairs = result.object else { return value(result) }
        var lines: [String] = []
        for (key, v) in pairs {
            if case .array(let items) = v, items.contains(where: { $0.object != nil }) {
                if items.isEmpty { lines.append("\(key): none") }
                for item in items { lines.append(row(item)) }
            } else if case .array(let items) = v, items.isEmpty {
                lines.append("\(key): none")
            } else {
                lines.append("\(key): \(value(v))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// One list item: its id first, then key=value pairs.
    static func row(_ item: JSON) -> String {
        guard let pairs = item.object else { return value(item) }
        var parts: [String] = []
        for (k, v) in pairs where !v.isNull {
            parts.append(k == "id" || k == "key" ? value(v) : "\(k)=\(value(v))")
        }
        return parts.joined(separator: "  ")
    }

    static func value(_ v: JSON) -> String {
        switch v {
        case .null: return "-"
        case .bool(let b): return b ? "yes" : "no"
        case .number(let n): return JSON.text(n)
        case .string(let s): return s
        case .array(let items):
            if let nums = v.doubles { return nums.map { JSON.text($0) }.joined(separator: ",") }
            return items.map(value).joined(separator: ", ")
        case .object: return v.serialized()
        }
    }

    static func status(_ r: JSON) -> String {
        guard r["running"]?.bool == true else { return "Inlay isn't running." }
        var parts = ["Inlay \(r["app_version"]?.string ?? "?") is running"]
        parts.append(r["cli_enabled"]?.bool == true ? "command-line control is on" : "command-line control is OFF (Settings ▸ Advanced)")
        if let p = r["permissions"] {
            parts.append("screen recording \(p["screen_recording"]?.bool == true ? "granted" : "NOT granted")")
            parts.append("accessibility \(p["accessibility"]?.bool == true ? "granted" : "not granted")")
        }
        if r["busy"]?.bool == true { parts.append("busy") }
        if let d = r["docs"]?.int { parts.append("\(d) document\(d == 1 ? "" : "s") open") }
        return parts.joined(separator: "; ") + "."
    }
}
