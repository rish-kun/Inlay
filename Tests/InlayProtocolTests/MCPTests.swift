// `inlay mcp`: tools generated from the command table, JSON-RPC handling, tool results (errors,
// images), and the built CLI talking MCP over pipes to a fake app (FakeApp, in ClientTests.swift).
import Darwin
import Foundation
import Testing
@testable import InlayProtocol

private func rpc(_ id: Int, _ method: String, _ params: JSON = .object([])) -> String {
    JSON.object([("jsonrpc", "2.0"), ("id", JSON(id)), ("method", .string(method)), ("params", params)]).serialized()
}

private func call(_ id: Int, _ tool: String, _ args: JSON = .object([])) -> String {
    rpc(id, "tools/call", ["name": .string(tool), "arguments": args])
}

/// Handles one line with a forward that records what it was given and answers `answer`.
private func handle(_ line: String, answer: Response.Outcome = .success(["ok": true]), readFile: @escaping (String) -> [UInt8]? = { _ in nil })
    -> (reply: JSON?, forwarded: [(String, JSON)]) {
    var server = MCPServer(home: "/Users/someone", readFile: readFile)
    var forwarded: [(String, JSON)] = []
    let reply = server.handle(line) { command, args, _ in
        forwarded.append((command.wire, args))
        return answer
    }
    return (reply.map { try! JSON.parse($0) }, forwarded)
}

private func tool(_ name: String) throws -> JSON {
    try #require(MCP.tools.first { $0["name"]?.string == name })
}

// MARK: - Tools from the table

@Test func everyAppCommandIsAToolExceptTheExcludedOnes() throws {
    let names = MCP.tools.compactMap { $0["name"]?.string }
    #expect(names.contains("capture_window") && names.contains("doc_add") && names.contains("status") && names.contains("ocr"))
    // Client commands and the excluded ones aren't tools.
    for absent in ["app_quit", "history_clear", "describe", "batch", "install", "uninstall", "mcp"] { #expect(!names.contains(absent), "\(absent)") }
    #expect(names.count == Set(names).count)
    #expect(names.count == Commands.all.filter { $0.needsApp }.count - MCP.excluded.count)
    // Names hosts accept, and schemas they accept: an object with no top-level combinators.
    for t in MCP.tools {
        let name = try #require(t["name"]?.string)
        #expect(name.count <= 64 && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }, "\(name)")
        let schema = try #require(t["inputSchema"])
        #expect(schema["type"] == "object" && schema["anyOf"] == nil && schema["oneOf"] == nil && schema["allOf"] == nil, "\(name)")
        #expect(schema["properties"]?.object != nil)
        // Client-only args (stdout) never appear.
        #expect(schema["properties"]?["stdout"] == nil, "\(name)")
    }
}

@Test func schemasCarryTypesEnumsRangesAndPositionals() throws {
    let add = try tool("doc_add")["inputSchema"]
    #expect(add?["required"] == ["doc", "type"])
    #expect(add?["properties"]?["doc"]?["pattern"] == "^(d[0-9]+|last)$")
    #expect(add?["properties"]?["type"]?["enum"]?.array?.count == Commands.annotationTypes.count)
    // Scoped flags say which types they're for; geometry is in its JSON form.
    let from = try #require(add?["properties"]?["from"])
    #expect(from["type"] == "array" && from["minItems"] == 2 && from["maxItems"] == 2)
    #expect(from["description"]?.string?.hasPrefix("For arrow, line, ruler.") == true)
    #expect(add?["properties"]?["export"]?["anyOf"] != nil)   // true, or a path

    let area = try tool("capture_area")["inputSchema"]
    #expect(area?["properties"]?["rect"]?["maxItems"] == 4)
    let display = try #require(area?["properties"]?["display"]?["anyOf"]?.array)
    #expect(display[0]["type"] == "integer" && display[0]["minimum"] == 1 && display[1]["enum"] == ["main", "mouse"])
    #expect(area?["properties"]?["then"]?["type"] == "array" && area?["properties"]?["then"]?["maxItems"] == 5)

    let undo = try tool("doc_undo")["inputSchema"]
    #expect(undo?["properties"]?["steps"] == ["type": "integer", "minimum": 1, "maximum": 1000, "default": 1,
                                              "description": "How many steps."])
    let delete = try tool("doc_delete")["inputSchema"]
    #expect(delete?["properties"]?["annotation"]?["items"]?["pattern"] == "^(a[0-9]+)$")
    #expect(try tool("settings_set")["inputSchema"]?["properties"]?["value"]?["type"] == ["boolean", "number", "string"])
    // Rules over several args live in the description, in argument names.
    let description = try #require(try tool("capture_area")["description"]?.string)
    #expect(description.contains("Give exactly one of rect, from, interactive"))
    #expect(!description.contains("--"))
}

@Test func toolsListStaysSmall() throws {
    // Every tool's schema goes to the model with each tools/list: about 84 KB for 76 tools in
    // round 17 (down from 102 KB), most of it the schemas themselves. A bound with a little room,
    // so a new command fits but long prose doesn't creep back.
    let size = JSON.array(MCP.tools).serialized().utf8.count
    #expect(size < 88_000, "tools/list is \(size) bytes")
    for t in MCP.tools {
        let name = t["name"]?.string ?? ""
        #expect(t["title"] == nil && t["annotations"]?["title"] == nil, "\(name): the name says it")
        #expect((t["description"]?.string?.count ?? 0) < 700, "\(name)")
        for (arg, p) in t["inputSchema"]?["properties"]?.object ?? [] {
            #expect((p["description"]?.string?.count ?? 0) < 240, "\(name).\(arg)")
        }
    }
    // Trimmed, not changed: enums, ranges and rules are all still there.
    let backdrop = try tool("doc_backdrop")
    #expect(backdrop["inputSchema"]?["properties"]?["background_finish"]?["enum"]?.array?.count == 11)
    #expect(backdrop["inputSchema"]?["properties"]?["background_finish"]?["description"] == "A finish for the background only.")
    #expect(backdrop["description"]?.string?.contains("at most one of off, padding") == true)
    let colors = try #require(try tool("doc_add")["inputSchema"]?["properties"]?["color"]?["anyOf"]?[1]?["enum"]?.array)
    #expect(colors.count == Set(colors.compactMap(\.string)).count, "each colour name once")
    #expect(MCP.firstSentence("Rect x,y,w,h. Repeat the flag (e.g. Twice. Or more).") == "Rect x,y,w,h.")
    #expect(MCP.firstSentence("Pick one, e.g. a window. Then more.") == "Pick one, e.g. a window.")
}

@Test func annotationsFollowWhatACommandChanges() throws {
    func hints(_ name: String) throws -> JSON { try #require(try tool(name)["annotations"]) }
    for readOnly in ["status", "doc_list", "doc_info", "doc_preview", "ocr", "windows_list"] {
        #expect(try hints(readOnly)["readOnlyHint"] == true, "\(readOnly)")
    }
    #expect(try hints("doc_export")["readOnlyHint"] == false)   // writes where it's told
    #expect(try hints("doc_add")["destructiveHint"] == false)
    for destructive in ["doc_delete", "doc_close", "history_delete"] { #expect(try hints(destructive)["destructiveHint"] == true) }
    #expect(try hints("doc_backdrop")["openWorldHint"] == true)   // Unsplash
    #expect(try hints("capture_window")["openWorldHint"] == false)
}

// MARK: - JSON-RPC

@Test func initializeNegotiatesTheVersion() {
    let params: JSON = ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "test", "version": "1"]]
    let r = handle(rpc(1, "initialize", params)).reply
    #expect(r?["id"] == 1 && r?["result"]?["protocolVersion"] == "2025-06-18")
    #expect(r?["result"]?["serverInfo"]?["name"] == "inlay" && r?["result"]?["serverInfo"]?["version"] == .string(Commands.version))
    #expect(r?["result"]?["capabilities"]?["tools"] != nil)
    #expect(r?["result"]?["instructions"]?.string?.contains("Allow command-line control") == true)
    // An unknown version gets the newest.
    let newer = handle(rpc(2, "initialize", ["protocolVersion": "2099-01-01"])).reply
    #expect(newer?["result"]?["protocolVersion"] == .string(MCP.protocolVersions[0]))
}

@Test func badMessagesGetJSONRPCErrors() {
    #expect(handle("{nope").reply?["error"]?["code"] == -32700)
    #expect(handle("[]").reply?["error"]?["code"] == -32600)
    #expect(handle(#"{"jsonrpc":"2.0","id":{},"method":"ping"}"#).reply?["error"]?["code"] == -32600)
    #expect(handle(#"{"jsonrpc":"1.0","id":3,"method":"ping"}"#).reply?["error"]?["code"] == -32600)
    #expect(handle(rpc(4, "resources/list")).reply?["error"]?["code"] == -32601)
    #expect(handle(call(5, "no_such_tool")).reply?["error"]?["code"] == -32602)
    #expect(handle(rpc(6, "tools/call", ["name": "doc_list", "arguments": "x"])).reply?["error"]?["code"] == -32602)
    // Notifications and stray replies get nothing back; ping gets an empty result; string ids round-trip.
    #expect(handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).reply == nil)
    #expect(handle(#"{"jsonrpc":"2.0","id":9,"result":{}}"#).reply == nil)
    #expect(handle(#"{"jsonrpc":"2.0","id":"p","method":"ping"}"#).reply == ["jsonrpc": "2.0", "id": "p", "result": [:]])
    #expect(MCPServer.peek(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#) == .cancel(requestID: 7))
}

// MARK: - tools/call

@Test func callsAreCheckedBeforeTheyReachTheApp() {
    // The CLI's validator: wrong types never go out, and the message names arguments, not flags.
    let bad = handle(call(1, "doc_info", ["doc": "nope"]))
    #expect(bad.forwarded.isEmpty && bad.reply?["result"]?["isError"] == true)
    #expect(bad.reply?["result"]?["structuredContent"]?["error"]?["code"] == "usage")
    #expect(bad.reply?["result"]?["content"]?[0]?["text"]?.string?.contains("doc must be a document id") == true)
    let rules = handle(call(2, "capture_area", ["rect": [0, 0, 10, 10], "interactive": true]))
    #expect(rules.forwarded.isEmpty && rules.reply?["result"]?["content"]?[0]?["text"]?.string?.contains("--") == false)
    // Relative paths are refused; ~ is expanded.
    let relative = handle(call(3, "doc_export", ["doc": "d1", "out": "shot.png"]))
    #expect(relative.forwarded.isEmpty && relative.reply?["result"]?["isError"] == true)
    let home = handle(call(4, "doc_export", ["doc": "d1", "out": "~/shot.png"]))
    #expect(home.forwarded.first?.1 == ["doc": "d1", "out": "/Users/someone/shot.png"])
    // Every path in a list counts, whether it comes as an array or as comma-separated text.
    for files: JSON in ["/tmp/a.png,relative.png", ["/tmp/a.png", "relative.png"]] {
        let listed = handle(call(6, "layout", ["file": files]))
        #expect(listed.forwarded.isEmpty && listed.reply?["result"]?["isError"] == true, "\(files)")
        #expect(listed.reply?["result"]?["content"]?[0]?["text"]?.string?.contains("file must be an absolute path") == true)
    }
    let absolute = handle(call(7, "layout", ["file": "/tmp/a.png,~/b.png"]))
    #expect(absolute.forwarded.first?.1["file"] == ["/tmp/a.png", "/Users/someone/b.png"])
    // A success: structured content plus the same JSON as text.
    let ok = handle(call(5, "doc_add", ["doc": "d1", "type": "arrow", "from": [1, 2], "to": [30, 40]]), answer: .success(["doc": "d1"]))
    #expect(ok.forwarded.first?.0 == "doc.add")
    #expect(ok.reply?["result"]?["structuredContent"] == ["doc": "d1"] && ok.reply?["result"]?["isError"] == false)
    #expect(ok.reply?["result"]?["content"]?[0] == ["type": "text", "text": #"{"doc":"d1"}"#])
}

@Test func appErrorsBecomeToolErrors() {
    let off = ErrorInfo(code: .disabled, message: "Inlay is running, but command-line control is off.",
                        hint: "In Inlay: Settings ▸ Advanced ▸ Command line ▸ Allow command-line control")
    let r = handle(call(1, "doc_list"), answer: .failure(off)).reply?["result"]
    #expect(r?["isError"] == true && r?["structuredContent"]?["error"]?["code"] == "disabled")
    #expect(r?["content"]?[0]?["text"]?.string?.contains("Allow command-line control") == true)
    // CLI hints become tool hints.
    let missing = handle(call(2, "doc_list"), answer: .failure(ErrorInfo(code: .appUnreachable, message: "Inlay isn't running.", hint: "inlay app launch")))
    #expect(missing.reply?["result"]?["structuredContent"]?["error"]?["hint"] == "Call app_launch.")
}

@Test func previewsAndBase64ComeBackAsImages() {
    let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3]
    let preview = handle(call(1, "doc_preview", ["doc": "d1", "labels": true]),
                         answer: .success(["path": "/tmp/d1-1.png", "width": 10]), readFile: { $0 == "/tmp/d1-1.png" ? png : nil })
    let content = preview.reply?["result"]?["content"]?.array ?? []
    #expect(content.count == 2 && content[1] == ["type": "image", "data": .string(Base64.encode(png)), "mimeType": "image/png"])
    // Too large: no image, a note instead.
    let huge = handle(call(2, "doc_preview", ["doc": "d1"]), answer: .success(["path": "/tmp/big.png"]),
                      readFile: { _ in [UInt8](repeating: 0, count: MCP.maxImageBytes + 1) })
    #expect(huge.reply?["result"]?["content"]?.array?.contains { $0["type"] == "image" } == false)
    // base64: the data moves out of the JSON into image content.
    let export = handle(call(3, "doc_export", ["doc": "d1", "base64": true, "format": "jpeg"]),
                        answer: .success(["path": "/tmp/a.jpg", "format": "jpeg", "data": "AAAA"]))
    #expect(export.reply?["result"]?["structuredContent"] == ["path": "/tmp/a.jpg", "format": "jpeg"])
    #expect(export.reply?["result"]?["content"]?[1] == ["type": "image", "data": "AAAA", "mimeType": "image/jpeg"])
    // A capture's result has no format: it's the one asked for, png by default.
    let capture = handle(call(4, "capture_fullscreen", ["base64": true]), answer: .success(["doc": "d2", "path": .null, "data": "BBBB"]))
    #expect(capture.reply?["result"]?["content"]?[1]?["mimeType"] == "image/png")
}

@Test func base64MatchesFoundation() {
    for n in 0..<8 {
        let bytes = (0..<n).map { UInt8(truncatingIfNeeded: $0 * 77 + 3) }
        #expect(Base64.encode(bytes) == Data(bytes).base64EncodedString())
    }
}

// MARK: - The built CLI over pipes

/// `inlay mcp` with a pipe for stdin the test writes to in steps, and stdout read line by line.
private final class MCPProcess {
    let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()

    init(_ args: [String]) throws {
        process.executableURL = URL(fileURLWithPath: try cliPath())
        process.arguments = ["mcp"] + args
        process.currentDirectoryURL = URL(fileURLWithPath: "/tmp")
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    func send(_ line: String) { input.fileHandleForWriting.write(Data((line + "\n").utf8)) }

    /// The next reply line, or nil after 10 s.
    func next() -> JSON? {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let nl = buffer.firstIndex(of: 10) {
                let line = buffer[..<nl]
                buffer.removeSubrange(...nl)
                return try? JSON.parse(String(decoding: line, as: UTF8.self))
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buffer += chunk
        }
        return nil
    }

    /// Closes stdin and waits for the exit status.
    func finish() -> Int32 {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

@Test func mcpOverPipesForwardsToTheApp() throws {
    let app = try FakeApp { req in .success(req.id, ["docs": [["id": "d1"]], "cmd": .string(req.cmd)]) }
    defer { app.stop() }
    let mcp = try MCPProcess(["--socket", app.path])
    mcp.send(rpc(1, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "t", "version": "1"]]))
    #expect(mcp.next()?["result"]?["serverInfo"]?["name"] == "inlay")
    mcp.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
    mcp.send(rpc(2, "tools/list"))
    #expect((mcp.next()?["result"]?["tools"]?.array?.count ?? 0) > 40)
    mcp.send(call(3, "doc_list"))
    let r = mcp.next()
    #expect(r?["id"] == 3 && r?["result"]?["structuredContent"]?["cmd"] == "doc.list")
    let sent = try Request(line: try #require(app.received.first))
    #expect(sent.cmd == "doc.list" && sent.timeoutMs == 30_000)
    #expect(mcp.finish() == 0)   // EOF ends it
}

@Test func mcpCancelsAndAnswersPingsMidCall() throws {
    let app = try FakeApp { _ in nil }   // never answers
    defer { app.stop() }
    let mcp = try MCPProcess(["--socket", app.path])
    mcp.send(call(1, "doc_list"))
    let deadline = Date().addingTimeInterval(10)
    while app.received.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
    mcp.send(rpc(2, "ping"))
    #expect(mcp.next() == ["jsonrpc": "2.0", "id": 2, "result": [:]])
    mcp.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#)
    mcp.send(rpc(3, "ping"))
    // No reply to the cancelled call: the next line is the ping's.
    #expect(mcp.next()?["id"] == 3)
    Thread.sleep(forTimeInterval: 0.2)
    #expect(app.hangUps == 1)   // the closed socket tells the app to cancel
    #expect(mcp.finish() == 0)
}

@Test func mcpSeesACancelSentInTheSameWriteAsTheCall() throws {
    let app = try FakeApp { req in .success(req.id, ["cmd": .string(req.cmd)]) }
    defer { app.stop() }
    let mcp = try MCPProcess(["--socket", app.path])
    // One write: a call, its cancellation, a ping, another call, a call cancelled while waiting its turn, a last call.
    mcp.send([call(1, "doc_list"), #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#,
              rpc(2, "ping"), call(3, "doc_list"), call(4, "doc_list"),
              #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":4}}"#, call(5, "status")].joined(separator: "\n"))
    #expect(mcp.next() == ["jsonrpc": "2.0", "id": 2, "result": [:]])
    #expect(mcp.next()?["id"] == 3, "queued requests keep their order")
    #expect(mcp.next()?["id"] == 5, "no reply to the cancelled calls")
    #expect(app.received.compactMap { try? Request(line: $0).cmd } == ["doc.list", "status"], "cancelled calls never reach the app")
    #expect(mcp.finish() == 0)
}

@Test func mcpWithoutTheAppNeverLaunchesIt() throws {
    let missing = "/tmp/inlay-test-missing-\(getpid()).sock"
    let mcp = try MCPProcess(["--socket", missing])
    mcp.send(call(1, "status"))
    #expect(mcp.next()?["result"]?["structuredContent"]?["running"] == false)
    mcp.send(call(2, "doc_list"))
    let r = mcp.next()?["result"]
    #expect(r?["isError"] == true && r?["structuredContent"]?["error"]?["code"] == "app_unreachable")
    #expect(r?["structuredContent"]?["error"]?["hint"] == "Call app_launch.")
    #expect(mcp.finish() == 0)
}
