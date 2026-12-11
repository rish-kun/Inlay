import InlayProtocol

// The seam between the CLI server (WP2) and the command handlers each package writes in its own
// `CLIHandlers+….swift` file (spec §8, step 0).

/// What a handler can reach in the app.
@MainActor
public struct CLIContext {
    public let coordinator: CaptureCoordinator
    public let settings: Settings
    /// The `d<N>`/`a<N>` registry of documents (CLISessions.swift).
    public let sessions: CLISessions

    public init(coordinator: CaptureCoordinator, settings: Settings, sessions: CLISessions) {
        self.coordinator = coordinator
        self.settings = settings
        self.sessions = sessions
    }
}

/// Answers one request. `request.cmd` is the wire name and `request.args` is already checked
/// against the command table by the CLI; handlers still check what only the app can know.
/// Returns the reply's `result` object.
public typealias CLIHandler = @MainActor (Request, CLIContext) async throws(CLIError) -> JSON

/// A failed request: becomes the reply's `error` object, and the CLI's exit code (`ErrorCode.exitCode`).
public struct CLIError: Error, Sendable, Equatable {
    public var info: ErrorInfo

    public init(_ code: ErrorCode, _ message: String, hint: String? = nil, permission: PermissionKind? = nil,
                details: [(key: String, value: JSON)] = []) {
        info = ErrorInfo(code: code, message: message, hint: hint, permission: permission, details: details)
    }

    public init(_ info: ErrorInfo) { self.info = info }

    public var code: ErrorCode { info.code }
    public var message: String { info.message }

    public static func usage(_ message: String, hint: String? = nil) -> CLIError { CLIError(.usage, message, hint: hint) }
    public static func notFound(_ message: String, hint: String? = nil) -> CLIError { CLIError(.notFound, message, hint: hint) }
    public static func invalidState(_ message: String, hint: String? = nil) -> CLIError { CLIError(.invalidState, message, hint: hint) }
    public static func io(_ message: String, hint: String? = nil) -> CLIError { CLIError(.ioError, message, hint: hint) }
    public static func busy(_ message: String = "Inlay is busy with another capture.", hint: String? = nil) -> CLIError {
        CLIError(.busy, message, hint: hint)
    }
    public static let cancelled = CLIError(.cancelled, "Cancelled.")
    public static func permissionDenied(_ permission: PermissionKind) -> CLIError {
        switch permission {
        case .screenRecording:
            CLIError(.permissionDenied, "Inlay doesn't have Screen Recording permission.",
                     hint: "Turn on Inlay in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording, or run: inlay permissions request screen-recording",
                     permission: .screenRecording)
        case .accessibility:
            CLIError(.permissionDenied, "Inlay doesn't have Accessibility permission.",
                     hint: "Turn on Inlay in System Settings ▸ Privacy & Security ▸ Accessibility, or run: inlay permissions request accessibility",
                     permission: .accessibility)
        }
    }
    public static func `internal`(_ message: String) -> CLIError { CLIError(.internal, message) }
}

/// Handler tables by package, keyed by wire name. Each package fills in its own table in its own
/// file: `capture` (CLIHandlers+Capture.swift), `system` (+System), `history` (+History) and
/// `doc` (+Doc). `HandlerGroup` in the command table says which table owns each command.
public enum CLIHandlers {
    /// Every table, and its group.
    public static var tables: [(group: HandlerGroup, handlers: [String: CLIHandler])] {
        [(.capture, capture), (.system, system), (.history, history), (.doc, doc), (.doc, layout), (.doc, effects), (.doc, mockup), (.system, prefs), (.doc, docStyle), (.system, record), (.doc, redact), (.system, pins), (.system, guide), (.doc, storeImage), (.system, brand), (.doc, diff), (.capture, captureAfter)]
    }

    /// All handlers in one map, plus any wire name more than one table answers (which is a bug;
    /// a test checks there are none).
    public static func merged() -> (handlers: [String: CLIHandler], duplicates: [String]) {
        var all: [String: CLIHandler] = [:]
        var duplicates: [String] = []
        for (_, table) in tables {
            for (name, handler) in table {
                if all[name] != nil { duplicates.append(name) }
                all[name] = handler
            }
        }
        return (all, duplicates.sorted())
    }
}
