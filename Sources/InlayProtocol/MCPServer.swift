// The Model Context Protocol over stdio (JSON-RPC 2.0, one message per line): initialize, ping,
// tools/list and tools/call. Pure message handling; the CLI (Sources/InlayCLI/MCPStdio.swift) owns
// stdin, stdout and the socket, and passes a `forward` closure that sends one checked request to the
// app. Kept here so the tests can drive it without processes. Foundation-free.

public struct MCPServer {
    /// Sends one checked request to the app: the command, its normalized args, and the JSON-RPC id
    /// of the call (so a cancellation can find it). The app's result or error comes back.
    public typealias Forward = (_ command: Command, _ args: JSON, _ requestID: JSON) -> Response.Outcome

    /// JSON-RPC's error codes.
    public enum RPCError: Int {
        case parse = -32700
        case invalidRequest = -32600
        case methodNotFound = -32601
        case invalidParams = -32602
        case `internal` = -32603
    }

    /// What a line is, for the CLI while a tool call is in flight: a ping is answered at once, a
    /// cancellation of the call in flight ends it, anything else waits its turn.
    public enum Peek: Equatable {
        case ping(id: JSON)
        case cancel(requestID: JSON)
        case other
    }

    /// Paths in the arguments are checked as the CLI checks them, with `~` expanded from here.
    public var home: String?
    /// Reads a file the app wrote (doc preview's image), to return it as image content.
    public var readFile: (String) -> [UInt8]?
    /// Set by `initialize`.
    public private(set) var negotiatedVersion: String?
    public private(set) var clientName: String?

    private var toolsCache: JSON?

    public init(home: String?, readFile: @escaping (String) -> [UInt8]?) {
        self.home = home
        self.readFile = readFile
    }

    // MARK: - Messages

    public static func peek(_ line: String) -> Peek {
        guard let message = try? JSON.parse(line), let method = message["method"]?.string else { return .other }
        if method == "ping", let id = message["id"], !id.isNull { return .ping(id: id) }
        if method == "notifications/cancelled", let id = message["params"]?["requestId"] { return .cancel(requestID: id) }
        return .other
    }

    /// The reply line to one incoming line, or nil when none is due (notifications, replies).
    public mutating func handle(_ line: String, forward: Forward) -> String? {
        let message: JSON
        do { message = try JSON.parse(line) } catch {
            return Self.error(id: .null, .parse, "Parse error: \(error.message).")
        }
        guard message.object != nil else {
            // JSON-RPC batches were dropped from MCP in 2025-06-18.
            return Self.error(id: .null, .invalidRequest, "Send one JSON-RPC object per line (batches aren't supported).")
        }
        let id = message["id"]
        let hasID = id.map { !$0.isNull } ?? false
        if let id, hasID, id.string == nil, id.double == nil {
            return Self.error(id: .null, .invalidRequest, "id must be a string or a number.")
        }
        guard message["jsonrpc"]?.string == "2.0" else {
            return hasID ? Self.error(id: id!, .invalidRequest, "jsonrpc must be \"2.0\".") : nil
        }
        guard let method = message["method"]?.string else {
            // A reply to a request of ours; this server sends none, so there's nothing to match.
            if message["result"] != nil || message["error"] != nil { return nil }
            return Self.error(id: id ?? .null, .invalidRequest, "method is missing.")
        }
        guard hasID, let id else { return nil }   // notifications: initialized, cancelled (when idle), …
        let params = message["params"] ?? .object([])
        guard params.object != nil else { return Self.error(id: id, .invalidParams, "params must be an object.") }

        switch method {
        case "initialize": return Self.result(id: id, initialize(params))
        case "ping": return Self.result(id: id, .object([]))
        case "tools/list":
            if toolsCache == nil { toolsCache = .array(MCP.tools) }
            return Self.result(id: id, ["tools": toolsCache!])
        case "tools/call":
            guard let name = params["name"]?.string else { return Self.error(id: id, .invalidParams, "params.name is missing.") }
            guard let command = MCP.command(forTool: name) else {
                return Self.error(id: id, .invalidParams, "Unknown tool: \(name).")
            }
            let args = params["arguments"] ?? .object([])
            guard args.isNull || args.object != nil else {
                return Self.error(id: id, .invalidParams, "params.arguments must be an object.")
            }
            return Self.result(id: id, call(command, args.isNull ? .object([]) : args, id: id, forward: forward))
        default:
            return Self.error(id: id, .methodNotFound, "Method not found: \(method).")
        }
    }

    mutating func initialize(_ params: JSON) -> JSON {
        let asked = params["protocolVersion"]?.string
        let version = asked.flatMap { MCP.protocolVersions.contains($0) ? $0 : nil } ?? MCP.protocolVersions[0]
        negotiatedVersion = version
        clientName = params["clientInfo"]?["name"]?.string
        return [
            "protocolVersion": .string(version),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "inlay", "title": "Inlay", "version": .string(Commands.version)],
            "instructions": .string(MCP.instructions),
        ]
    }

    // MARK: - tools/call

    /// Checks the arguments with the CLI's own validator, forwards them, and shapes the outcome as
    /// a tool result. Every failure past this point is a tool error (`isError`), which the model sees.
    func call(_ command: Command, _ args: JSON, id: JSON, forward: Forward) -> JSON {
        let checked: JSON
        do {
            // No cwd, so relative paths stay relative and are refused below. Client-only args
            // (stdout) and `-` for stdin aren't accepted: neither means anything here.
            checked = try Validate.args(args, for: command, context: ValidationContext(cwd: nil, home: home))
        } catch {
            return Self.toolError(error.info, command: command)
        }
        // Checked after validation, so a comma-separated list has been split and every path in it is seen.
        if let bad = relativePath(in: checked, for: command) {
            return Self.toolError(ErrorInfo(code: .usage, message: "\(bad) must be an absolute path (or start with ~/).",
                                            hint: "MCP clients start this server in a folder of their choosing, so relative paths would land somewhere unexpected."))
        }
        switch forward(command, checked, id) {
        case .failure(let info): return Self.toolError(info, command: command)
        case .success(let result): return success(command, result, args: checked)
        }
    }

    /// The first path argument with a relative path in it (any element of a list), by its wire
    /// name. Runs on validated arguments, where `~` is already expanded and lists are split.
    func relativePath(in args: JSON, for command: Command) -> String? {
        for (key, value) in args.object ?? [] {
            let arg = command.args.first { $0.wireName == key }
            var type = arg?.type
            if command.wire == "settings.set", key == "value", let k = args["key"]?.string {
                type = Commands.settings.first { $0.name == k }?.type
            }
            guard type == .path else { continue }
            func relative(_ v: JSON) -> Bool {
                guard let s = v.string, !s.isEmpty, !(arg?.keywords.contains(s) ?? false) else { return false }
                return !s.hasPrefix("/")
            }
            if relative(value) || (value.array ?? []).contains(where: relative) { return key }
        }
        return nil
    }

    /// The result as structured content and as text, plus the image when there is one to see:
    /// doc preview's file, or `data` from base64 (taken out of the JSON, so it isn't sent twice).
    func success(_ command: Command, _ raw: JSON, args: JSON = .object([])) -> JSON {
        var result = raw.object != nil ? raw : ["result": raw]
        var images: [JSON] = []
        var notes: [String] = []
        if let data = result["data"]?.string {
            result = .object((result.object ?? []).filter { $0.key != "data" })
            // Exports say their format; captures don't, so it's the one asked for (png by default).
            let pathExtension = result["path"]?.string?.split(separator: ".").last.map(String.init)
            let mime = Self.mimeType(format: result["format"]?.string ?? args["format"]?.string ?? pathExtension ?? "png")
            if data.utf8.count > MCP.maxImageBytes / 3 * 4 + 4 {
                notes.append("The image is too large to return inline (over \(JSON.format(Double(MCP.maxImageBytes) / 1_000_000)) MB); it's at path.")
            } else if let mime {
                images.append(["type": "image", "data": .string(data), "mimeType": .string(mime)])
            } else {
                notes.append("Only PNG and JPEG come back as image content; this one is at path.")
            }
        } else if command.wire == "doc.preview", let path = result["path"]?.string {
            let mime = Self.mimeType(format: path.split(separator: ".").last.map(String.init))
            if let mime, let bytes = readFile(path) {
                if bytes.count <= MCP.maxImageBytes {
                    images.append(["type": "image", "data": .string(Base64.encode(bytes)), "mimeType": .string(mime)])
                } else {
                    notes.append("The preview is too large to return inline (over \(JSON.format(Double(MCP.maxImageBytes) / 1_000_000)) MB); give a smaller max_side.")
                }
            } else {
                notes.append("The preview couldn't be read back from \(path).")
            }
        }
        var content: [JSON] = [["type": "text", "text": .string(result.serialized())]]
        content += images
        content += notes.map { ["type": "text", "text": .string($0)] }
        return ["content": .array(content), "structuredContent": result, "isError": false]
    }

    static func mimeType(format: String?) -> String? {
        switch format?.lowercased() {
        case "png": "image/png"
        case "jpeg", "jpg": "image/jpeg"
        default: nil
        }
    }

    /// An error the model can act on: the code, the sentence, and a hint in tool terms.
    public static func toolError(_ info: ErrorInfo, command: Command? = nil) -> JSON {
        var info = info
        info.message = MCP.argumentNames(info.message, for: command)
        info.hint = MCP.hint(info.hint)
        var text = "\(info.code.rawValue): \(info.message)"
        if let hint = info.hint { text += " \(hint)" }
        return ["content": [["type": "text", "text": .string(text)]], "structuredContent": ["error": info.json], "isError": true]
    }

    // MARK: - JSON-RPC envelopes

    public static func result(id: JSON, _ result: JSON) -> String {
        JSON.object([("jsonrpc", "2.0"), ("id", id), ("result", result)]).serialized()
    }

    public static func error(id: JSON, _ code: RPCError, _ message: String) -> String {
        JSON.object([("jsonrpc", "2.0"), ("id", id), ("error", ["code": JSON(code.rawValue), "message": .string(message)])]).serialized()
    }
}
