// `inlay mcp`: the MCP server's stdio side. Reads JSON-RPC lines from stdin, answers on stdout (and
// nothing else goes to stdout), and forwards tool calls to the app over the same socket and launcher
// as every other command. One call runs at a time, as in the app's own queue; while it runs, stdin is
// still read, so a ping is answered at once and a client's `notifications/cancelled` ends the call
// (closing the socket is how the app learns to cancel, as with Ctrl-C). EOF on stdin, SIGINT or
// SIGTERM end the server.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

final class MCPStdio {
    /// A request line longer than this is dropped; no MCP message to this server comes near it.
    static let maxLineBytes = 8 << 20

    private let socket: String
    private var server: MCPServer
    private var buffer: [UInt8] = []
    /// Lines read while a call was in flight, handled once it ends, in order.
    private var pending: [String] = []
    private var eof = false
    private var stopping = false
    /// The JSON-RPC id of the tool call in flight, and whether the client cancelled it.
    private var inFlight: JSON?
    private var cancelled = false
    private var sent = 0

    init(socket: String, home: String?) {
        self.socket = socket
        server = MCPServer(home: home, readFile: { IO.readFile($0) })
    }

    static func run(socket: String, home: String?) -> Int32 {
        Interrupt.install()
        return MCPStdio(socket: socket, home: home).loop()
    }

    private func loop() -> Int32 {
        while true {
            while !pending.isEmpty, !stopping { handle(pending.removeFirst()) }
            if stopping || eof { return 0 }
            var fds = [pollfd(fd: 0, events: Int16(POLLIN), revents: 0), pollfd(fd: Interrupt.readFD, events: Int16(POLLIN), revents: 0)]
            let n = poll(&fds, 2, -1)
            if n < 0 {
                if errno == EINTR { continue }
                return 1
            }
            if fds[1].revents != 0 { return 0 }
            if fds[0].revents != 0 { readInput() }
        }
    }

    /// Reads what stdin has and splits it into `pending` lines; sets `eof` at the end of input.
    private func readInput() {
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        let n = chunk.withUnsafeMutableBytes { Darwin.read(0, $0.baseAddress, $0.count) }
        if n < 0 {
            if errno == EINTR || errno == EAGAIN { return }
            eof = true
            return
        }
        if n == 0 {
            // A last line without its newline still counts.
            if !buffer.isEmpty { pending.append(String(decoding: buffer, as: UTF8.self)); buffer = [] }
            eof = true
            return
        }
        buffer += chunk[0..<n]
        while let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            var line = String(decoding: buffer[..<nl], as: UTF8.self)
            buffer.removeSubrange(...nl)
            if line.hasSuffix("\r") { line.removeLast() }
            if !line.trimmingWhitespace().isEmpty { pending.append(line) }
        }
        if buffer.count > Self.maxLineBytes {
            buffer = []
            send(MCPServer.error(id: .null, .invalidRequest, "Message too long."))
        }
    }

    private func handle(_ line: String) {
        cancelled = false
        let reply = server.handle(line) { command, args, id in self.forward(command, args, id) }
        // A cancelled request gets no reply (the MCP spec's rule); the client has moved on.
        if let reply, !cancelled { send(reply) }
    }

    private func send(_ line: String) {
        if !IO.write(1, line + "\n") { stopping = true }   // the client closed stdout: nobody to answer
    }

    // MARK: - Forwarding

    /// One request to the app, the way `remote()` in main.swift sends it, except that only
    /// app_launch ever launches the app: a model shouldn't start it as a side effect of another tool.
    private func forward(_ command: Command, _ args: JSON, _ id: JSON) -> Response.Outcome {
        sent += 1
        let timeout = ArgParser.defaultTimeout(command, args: args)
        let request = Request(id: "m\(sent)", cmd: command.wire, args: args, timeoutMs: Int(timeout * 1000))
        inFlight = id
        defer { inFlight = nil }
        // A cancel or ping may have come in the same read as this call, queued behind it.
        takeControlMessages()
        if cancelled { return .failure(ClientError(.cancelled, "The client cancelled the call.").info) }
        do throws(ClientError) {
            let connection: Connection
            var launched = false
            if command.launchesApp {
                (connection, launched) = try Launcher.connect(socket, launch: command.wire == "app.launch")
            } else {
                switch Launcher.connectOnce(socket) {
                case .success(let c): connection = c
                case .failure(.notRunning):
                    // status and cancel answer without the app, as the CLI's do.
                    if Launcher.appRunningWithControlOff(socket) {
                        guard command.wire == "status" else { throw Launcher.controlOff }
                        return .success(notRunning(command).setting("running", true).setting("cli_enabled", false))
                    }
                    return .success(notRunning(command))
                case .failure(let other): throw Launcher.error(other, path: socket)
                }
            }
            connection.watch = Connection.Watch(fd: 0) { () throws(ClientError) in try self.readWhileBusy() }
            let response = try connection.roundTrip(request, timeoutSeconds: timeout)
            if command.wire == "app.launch", let r = response.result { return .success(r.setting("launched", .bool(launched))) }
            return response.outcome
        } catch {
            if error.exitCode == 130 { stopping = true }   // SIGINT/SIGTERM while waiting
            return .failure(error.info)
        }
    }

    /// Stdin became readable during a call: answer pings, honour a cancellation of this call, and
    /// keep the rest for later. Throwing closes the socket, which cancels the request in the app.
    private func readWhileBusy() throws(ClientError) {
        readInput()
        takeControlMessages()
        if cancelled { throw ClientError(.cancelled, "The client cancelled the call.") }
        if eof { throw ClientError(.cancelled, "The client went away; the call was cancelled.") }
    }

    /// While a call is in flight: answers the pings waiting in `pending`, notes a cancellation of
    /// the call, and drops a request still waiting its turn when it's cancelled (it gets no reply).
    /// Everything else stays queued, in order.
    private func takeControlMessages() {
        var kept: [String] = []
        for line in pending {
            switch MCPServer.peek(line) {
            case .ping(let id): send(MCPServer.result(id: id, .object([])))
            case .cancel(let requestID) where requestID == inFlight: cancelled = true
            case .cancel(let requestID):
                if let i = kept.firstIndex(where: { (try? JSON.parse($0))?["id"] == requestID }) { kept.remove(at: i) }
            case .other: kept.append(line)
            }
        }
        pending = kept
    }
}
