// `inlay batch`: JSON lines `{"cmd":…,"args":…}` (optionally `"id"`, `"timeout_ms"`) on stdin,
// one reply line `{"id":…,"ok":…,"result"|"error":…}` per request on stdout, over one connection.
// Each request is checked against the command table first, and relative paths are made absolute
// against the caller's cwd. Stops at the first failure unless --keep-going; the exit code is the
// first failure's (0 if all succeeded).
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

enum Batch {
    static func run(_ inv: Invocation, input: [UInt8], context: ValidationContext, socket: String) -> Int32 {
        let keepGoing = inv.args["keep_going"]?.bool == true
        var connection: Connection?
        var firstFailure: Int32 = 0
        var n = 0

        func reply(_ id: String, _ outcome: Response.Outcome) {
            var pairs: [(key: String, value: JSON)] = [("id", .string(id))]
            switch outcome {
            case .success(let r): pairs += [("ok", true), ("result", r)]
            case .failure(let e): pairs += [("ok", false), ("error", e.json)]
            }
            IO.write(1, JSON.object(pairs).serialized() + "\n")
        }

        var lineNumber = 0
        for rawLine in input.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            lineNumber += 1
            let text = String(decoding: rawLine, as: UTF8.self).trimmingWhitespace()
            if text.isEmpty || text.hasPrefix("#") { continue }
            n += 1
            var id = "b\(n)"
            var failure: ClientError?
            do throws(ClientError) {
                let request = try makeRequest(text, line: lineNumber, defaultID: id, inv: inv, context: context)
                id = request.id
                if connection == nil {
                    connection = try Launcher.connect(socket, launch: inv.options.launch).0
                }
                let response = try connection!.roundTrip(request, timeoutSeconds: Double(request.timeoutMs ?? 30_000) / 1000)
                reply(id, response.outcome)
                if let e = response.error { failure = ClientError(e) }
            } catch {
                reply(id, .failure(error.info))
                failure = error
                // A timeout or broken connection leaves the socket unusable; reconnect next time.
                if error.info.code != .usage && error.info.code != .unknownCommand { connection = nil }
                if error.exitCode == 130 { return 130 }
            }
            if let failure {
                if firstFailure == 0 { firstFailure = failure.exitCode }
                if !keepGoing { break }
            }
        }
        return firstFailure
    }

    static func makeRequest(_ text: String, line: Int, defaultID: String, inv: Invocation,
                            context: ValidationContext) throws(ClientError) -> Request {
        let json: JSON
        do { json = try JSON.parse(text) } catch {
            throw ClientError(.usage, "Line \(line) isn't valid JSON: \(error).", hint: "inlay batch --help")
        }
        guard json.object != nil, let name = json["cmd"]?.string else {
            throw ClientError(.usage, "Line \(line) needs {\"cmd\":…,\"args\":{…}}.", hint: "inlay batch --help")
        }
        guard let command = Commands.command(named: name) else {
            throw ClientError(.unknownCommand, "Line \(line): unknown command \(name).", hint: "inlay describe")
        }
        guard command.needsApp else {
            throw ClientError(.usage, "Line \(line): \(command.name) can't run inside batch.", hint: "inlay batch --help")
        }
        let args: JSON
        do { args = try Validate.args(json["args"] ?? .object([]), for: command, context: context) } catch {
            var info = error.info
            info.message = "Line \(line): " + info.message
            throw ClientError(info)
        }
        let id = json["id"]?.string ?? defaultID
        let own = try timeoutSeconds(json["timeout_ms"], line: line)
        let seconds = inv.options.timeout ?? own ?? ArgParser.defaultTimeout(command, args: args)
        return Request(id: id, cmd: command.wire, args: args, timeoutMs: Int(seconds * 1000))
    }

    /// A line's own `timeout_ms`, in seconds: a number of milliseconds from 1 to 2 h (nil if absent).
    static func timeoutSeconds(_ value: JSON?, line: Int) throws(ClientError) -> Double? {
        guard let value, !value.isNull else { return nil }
        guard let ms = value.double, ms.isFinite, ms >= 1, ms <= Double(WireLimits.maxTimeoutMs) else {
            throw ClientError(.usage, "Line \(line): timeout_ms must be a number of milliseconds from 1 to \(WireLimits.maxTimeoutMs).",
                              hint: "inlay batch --help")
        }
        return ms / 1000
    }
}

extension String {
    func trimmingWhitespace() -> String {
        var s = Substring(self)
        while let f = s.first, f == " " || f == "\t" || f == "\r" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\t" || l == "\r" { s.removeLast() }
        return String(s)
    }
}
