// The wire format between `inlay` and the app: newline-delimited JSON over a per-user Unix socket.
// One request line, one reply line, answered in order (spec §1.2).

#if canImport(Darwin)
import Darwin
#endif

/// The protocol's major version. Within a major, changes are additive only.
public let protocolVersion = 1

/// The app's bundle identifier (unchanged by the Snapline → Inlay rename).
public let appBundleIdentifier = "dev.snapline.Snapline"

public enum WireLimits {
    /// Longest request or reply line, in bytes (excluding the newline). Larger is `too_large`.
    public static let maxLineBytes = 1 << 20
    /// Queued (non-control) requests waiting behind the one running; more get `busy`.
    public static let maxQueued = 16
    /// Request lines one connection may have read but not yet started (it's answered in order);
    /// past this the server stops reading from it until it catches up.
    public static let maxPendingLinesPerConnection = 32
    /// Bytes of those lines, per connection and across all connections.
    public static let maxPendingBytesPerConnection = 4 << 20
    public static let maxPendingBytesTotal = 16 << 20
    /// Reply bytes buffered for a client that isn't reading; past this it's disconnected.
    public static let maxUnsentReplyBytes = 32 << 20
    /// Connections open at once; more are closed at once.
    public static let maxConnections = 64
    /// Coordinates, offsets and sizes (points, rects, `points`), in points or pixels: at most this
    /// far from zero. Far beyond any screen or image, small enough for any integer conversion.
    public static let maxCoordinate: Double = 1_000_000
    /// Any number arg without its own bound (window and display ids are 32-bit).
    public static let maxNumber: Double = 4_294_967_295
    /// `timeout_ms` the CLI and batch accept (and the app's clamp): 2 h.
    public static let maxTimeoutMs = 7_200_000
    /// Largest image `--base64` will inline.
    public static let maxBase64Bytes = 8 << 20
    /// Default deadline for most commands, and for interactive/scrolling/delayed ones.
    public static let defaultTimeoutSeconds = 30
    public static let longTimeoutSeconds = 300
    /// How long the CLI waits for the socket after launching the app.
    public static let launchWaitSeconds = 10
    /// Hidden agent documents: at most this many stay open, each closed after this long idle.
    public static let maxHiddenDocuments = 8
    public static let idleDocumentSeconds = 30 * 60
}

// MARK: - Errors

/// Every error the CLI or the app reports, with its exit code (spec §3.2).
public enum ErrorCode: String, Sendable, CaseIterable {
    case `internal` = "internal"
    case ioError = "io_error"
    case invalidState = "invalid_state"
    case noText = "no_text"
    case tooLarge = "too_large"
    case usage
    case unknownCommand = "unknown_command"
    case appUnreachable = "app_unreachable"
    case permissionDenied = "permission_denied"
    case cancelled
    case notFound = "not_found"
    case busy
    case disabled
    case protocolMismatch = "protocol_mismatch"
    case timeout

    public var exitCode: Int32 {
        switch self {
        case .internal, .ioError, .invalidState, .noText, .tooLarge: 1
        case .usage, .unknownCommand: 2
        case .appUnreachable: 3
        case .permissionDenied: 4
        case .cancelled: 5
        case .notFound: 6
        case .busy: 7
        case .disabled: 8
        case .protocolMismatch: 9
        case .timeout: 124
        }
    }

    /// The exit codes `describe` lists, with a word for each.
    public static let exitCodeMeanings: [(code: Int32, meaning: String)] = [
        (0, "ok"), (1, "failed"), (2, "usage"), (3, "app_unreachable"), (4, "permission_denied"), (5, "cancelled"),
        (6, "not_found"), (7, "busy"), (8, "disabled"), (9, "protocol_mismatch"), (124, "timeout"),
    ]
}

/// What `permission_denied` is about.
public enum PermissionKind: String, Sendable, CaseIterable {
    case screenRecording = "screen_recording"
    case accessibility
}

/// The `error` object of a failed reply.
public struct ErrorInfo: Sendable, Equatable {
    public var code: ErrorCode
    /// One sentence.
    public var message: String
    /// A command to run next, where useful.
    public var hint: String?
    /// Set with `permission_denied`.
    public var permission: PermissionKind?
    /// Anything else the error wants to say (for example `"existing"` ids); kept in order.
    public var details: [(key: String, value: JSON)]

    public init(code: ErrorCode, message: String, hint: String? = nil, permission: PermissionKind? = nil,
                details: [(key: String, value: JSON)] = []) {
        self.code = code
        self.message = message
        self.hint = hint
        self.permission = permission
        self.details = details
    }

    public static func == (a: ErrorInfo, b: ErrorInfo) -> Bool {
        a.code == b.code && a.message == b.message && a.hint == b.hint && a.permission == b.permission
            && JSON.object(a.details) == JSON.object(b.details)
    }

    public var json: JSON {
        var pairs: [(key: String, value: JSON)] = [("code", .string(code.rawValue)), ("message", .string(message))]
        if let hint { pairs.append(("hint", .string(hint))) }
        if let permission { pairs.append(("permission", .string(permission.rawValue))) }
        pairs += details
        return .object(pairs)
    }

    public init(json: JSON) throws(WireError) {
        guard let raw = json["code"]?.string else { throw WireError("error.code is missing") }
        // An unknown code (a newer app) still fails, as `internal`.
        code = ErrorCode(rawValue: raw) ?? .internal
        message = json["message"]?.string ?? raw
        hint = json["hint"]?.string
        permission = json["permission"]?.string.flatMap(PermissionKind.init(rawValue:))
        details = (json.object ?? []).filter { !["code", "message", "hint", "permission"].contains($0.key) }
    }
}

/// A line that isn't a valid request or reply.
public struct WireError: Error, Sendable, Equatable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

// MARK: - Request and response

/// `{"v":1,"id":"r1","cmd":"doc.add","args":{…},"timeout_ms":30000}`
public struct Request: Sendable, Equatable {
    public var v: Int
    public var id: String
    /// The wire name, e.g. `doc.add`.
    public var cmd: String
    /// Always an object; keys are the args' wire names (snake_case), values typed per the command table.
    public var args: JSON
    public var timeoutMs: Int?

    public init(id: String, cmd: String, args: JSON = .object([]), timeoutMs: Int? = nil, v: Int = protocolVersion) {
        self.v = v
        self.id = id
        self.cmd = cmd
        self.args = args
        self.timeoutMs = timeoutMs
    }

    public subscript(arg: String) -> JSON? {
        guard let value = args[arg], !value.isNull else { return nil }
        return value
    }

    public var json: JSON {
        var pairs: [(key: String, value: JSON)] = [("v", JSON(v)), ("id", .string(id)), ("cmd", .string(cmd)), ("args", args)]
        if let timeoutMs { pairs.append(("timeout_ms", JSON(timeoutMs))) }
        return .object(pairs)
    }

    /// One line, newline excluded.
    public var line: String { json.serialized() }

    public init(json: JSON) throws(WireError) {
        guard json.object != nil else { throw WireError("A request must be a JSON object") }
        guard let v = json["v"]?.int else { throw WireError("Request field v is missing") }
        guard let cmd = json["cmd"]?.string, !cmd.isEmpty else { throw WireError("Request field cmd is missing") }
        self.v = v
        self.id = json["id"]?.string ?? ""
        self.cmd = cmd
        let args = json["args"] ?? .object([])
        guard args.object != nil else { throw WireError("Request field args must be an object") }
        self.args = args
        self.timeoutMs = json["timeout_ms"]?.int
    }

    public init(line: String) throws(WireError) {
        let value: JSON
        do { value = try JSON.parse(line) } catch { throw WireError("Request is not valid JSON: \(error)") }
        try self.init(json: value)
    }
}

/// `{"v":1,"id":"r1","ok":true,"result":{…}}` or `{"v":1,"id":"r1","ok":false,"error":{…}}`
public struct Response: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case success(JSON)
        case failure(ErrorInfo)
    }

    public var v: Int
    public var id: String
    public var outcome: Outcome

    public init(id: String, outcome: Outcome, v: Int = protocolVersion) {
        self.v = v
        self.id = id
        self.outcome = outcome
    }

    public static func success(_ id: String, _ result: JSON) -> Response { Response(id: id, outcome: .success(result)) }
    public static func failure(_ id: String, _ error: ErrorInfo) -> Response { Response(id: id, outcome: .failure(error)) }

    public var ok: Bool { if case .success = outcome { true } else { false } }
    public var result: JSON? { if case .success(let r) = outcome { r } else { nil } }
    public var error: ErrorInfo? { if case .failure(let e) = outcome { e } else { nil } }

    public var json: JSON {
        switch outcome {
        case .success(let result): ["v": JSON(v), "id": .string(id), "ok": true, "result": result]
        case .failure(let error): ["v": JSON(v), "id": .string(id), "ok": false, "error": error.json]
        }
    }

    public var line: String { json.serialized() }

    public init(json: JSON) throws(WireError) {
        guard json.object != nil else { throw WireError("A reply must be a JSON object") }
        guard let ok = json["ok"]?.bool else { throw WireError("Reply field ok is missing") }
        v = json["v"]?.int ?? protocolVersion
        id = json["id"]?.string ?? ""
        if ok {
            outcome = .success(json["result"] ?? .object([]))
        } else {
            guard let e = json["error"] else { throw WireError("Reply field error is missing") }
            outcome = .failure(try ErrorInfo(json: e))
        }
    }

    public init(line: String) throws(WireError) {
        let value: JSON
        do { value = try JSON.parse(line) } catch { throw WireError("Reply is not valid JSON: \(error)") }
        try self.init(json: value)
    }
}

// MARK: - Paths

/// Where the socket and default output live (spec §1.2, §1.6). Read with `confstr`, not `$TMPDIR`,
/// because agents often override `TMPDIR`.
public enum WirePaths {
    public static let socketName = "inlay.sock"
    /// The self-test build's socket, so it never collides with the user's running app.
    public static let selfTestSocketName = "inlay-selftest.sock"
    /// Overrides the socket path (tests, the e2e script).
    public static let socketEnvironmentKey = "INLAY_SOCKET"
    /// Overrides the default output directory.
    public static let outDirEnvironmentKey = "INLAY_OUT_DIR"
    /// `sun_path` holds 104 bytes including the terminator.
    public static let maxSocketPathBytes = 103

    /// The per-user temp dir (`/var/folders/…/T/`), with a trailing slash; `/tmp/` if it can't be read.
    public static func userTempDirectory() -> String {
        #if canImport(Darwin)
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            if confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, size) > 0 {
                let path = String(decoding: buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !path.isEmpty { return path.hasSuffix("/") ? path : path + "/" }
            }
        }
        #endif
        return "/tmp/"
    }

    /// `<user temp dir>/dev.snapline.Snapline/` — created 0700 by the app.
    public static func appDirectory(tempDirectory: String = userTempDirectory()) -> String {
        let base = tempDirectory.hasSuffix("/") ? tempDirectory : tempDirectory + "/"
        return base + appBundleIdentifier + "/"
    }

    /// The socket path: `$INLAY_SOCKET` if set and non-empty, else `inlay.sock` (or the self-test name)
    /// in the app directory.
    public static func socketPath(environment: [String: String] = currentEnvironment(), selfTest: Bool = false,
                                  tempDirectory: String = userTempDirectory()) -> String {
        if let override = environment[socketEnvironmentKey], !override.isEmpty { return override }
        return appDirectory(tempDirectory: tempDirectory) + (selfTest ? selfTestSocketName : socketName)
    }

    /// Default directory for exported images: `$INLAY_OUT_DIR`, else `out/` in the app directory.
    /// Always ends in a slash.
    public static func outDirectory(environment: [String: String] = currentEnvironment(),
                                    tempDirectory: String = userTempDirectory()) -> String {
        if let override = environment[outDirEnvironmentKey], !override.isEmpty {
            return override.hasSuffix("/") ? override : override + "/"
        }
        return appDirectory(tempDirectory: tempDirectory) + "out/"
    }

    /// Only the variables these paths read, without Foundation.
    public static func currentEnvironment() -> [String: String] {
        var env: [String: String] = [:]
        #if canImport(Darwin)
        for key in [socketEnvironmentKey, outDirEnvironmentKey] {
            if let v = getenv(key) { env[key] = String(cString: v) }
        }
        #endif
        return env
    }
}
