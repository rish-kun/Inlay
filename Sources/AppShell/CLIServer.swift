import Darwin
import Foundation
import InlayProtocol
import os

// The app's end of the `inlay` command line (spec §1.2–1.5): a per-user Unix socket carrying JSON
// lines. It exists only while Settings ▸ Advanced ▸ Allow command-line control is on: with the
// setting off there's no socket, no file descriptor and no dispatch source, so it costs nothing.
// While on, it's one listening fd and a dispatch source on a private serial queue: no thread runs
// until a client connects.
//
// - Peers must have our uid (`getpeereid`), or they're closed without a reply. No TCP, ever.
// - Two lanes: control commands (status, cancel, app launch/settings) are answered at once;
//   everything else goes through one FIFO on the main actor, one at a time, at most 16 waiting.
// - A connection's requests are answered in order: its next line waits for the reply to the last.
// - Deadlines: `timeout_ms` (or the command's default); past it the work is cancelled and the
//   reply is `timeout`. A client that hangs up cancels its request (it ends a countdown, closes the
//   overlay, stops a scrolling capture); `inlay cancel` cancels the running one, whoever sent it.

/// The listening socket, its connections and the request queue.
@MainActor
public final class CLIServer {
    /// The running server, for `cancel`.
    static weak var active: CLIServer?

    let path: String
    private let handlers: [String: CLIHandler]
    private let context: @MainActor () -> CLIContext
    private let isEnabled: @MainActor () -> Bool
    private let ownUID: uid_t
    private let log = Logger(subsystem: "dev.snapline.Snapline", category: "cli")

    /// Socket I/O runs here; requests are handled on the main actor.
    private let io = DispatchQueue(label: "dev.snapline.cli", qos: .userInitiated)
    private var listenSource: DispatchSourceRead?
    /// The socket file's inode once bound: only that file is unlinked on stop.
    private var boundInode: ino_t?

    private var connections: [Int: ConnectionState] = [:]
    private var nextConnectionID = 0
    /// Queue-lane jobs waiting, oldest first, and the one running.
    private var waiting: [Job] = []
    private(set) var running: Job?
    /// Told when the queue starts working and when it has been idle a moment (the menu-bar dot).
    var onActivity: (@MainActor (Bool) -> Void)?
    private var activityShown = false
    private var idleCheck: Task<Void, Never>?

    public init(path: String, handlers: [String: CLIHandler], context: @escaping @MainActor () -> CLIContext,
                isEnabled: @escaping @MainActor () -> Bool, ownUID: uid_t = getuid()) {
        self.path = path
        self.handlers = handlers
        self.context = context
        self.isEnabled = isEnabled
        self.ownUID = ownUID
    }

    // MARK: - Policy (pure, unit-tested)

    /// Only processes of our own user may talk to us.
    nonisolated static func peerAllowed(peerUID: uid_t, ownUID: uid_t) -> Bool { peerUID == ownUID }

    /// The deadline for a request: what the client sent, else the command's default (raised for
    /// interactive, delayed and manual-scroll captures), within 1 ms … 2 h.
    nonisolated static func deadlineMilliseconds(_ request: Request, command: Command) -> Int {
        if let ms = request.timeoutMs, ms > 0 { return min(ms, WireLimits.maxTimeoutMs) }
        var seconds = command.timeoutSeconds
        for flag in Commands.longTimeoutFlags {
            switch request.args[Arg.wireName(flag)] {
            case .bool(true)?: seconds = max(seconds, WireLimits.longTimeoutSeconds)
            case .number(let n)? where n > 0: seconds = max(seconds, WireLimits.longTimeoutSeconds)
            default: break
            }
        }
        return seconds * 1000
    }

    /// What a request line comes to before any handler runs: the command, its handler and the
    /// request with its args checked against the command table, or the error to answer with.
    enum Route {
        case run(Command, CLIHandler, Request)
        case fail(ErrorInfo)
    }

    /// Every request is checked here as the CLI checks it (`Validate`), whatever sent it: a raw
    /// socket client gets the same `usage` errors, and handlers only ever see values in range.
    static func route(_ request: Request, handlers: [String: CLIHandler], enabled: Bool) -> Route {
        guard request.v == protocolVersion else {
            return .fail(ErrorInfo(code: .protocolMismatch,
                                   message: "This app speaks protocol \(protocolVersion); the CLI sent \(request.v).",
                                   hint: "Use the inlay inside the running Inlay.app (Settings ▸ Advanced ▸ Install Command-Line Tool…)"))
        }
        guard let command = Commands.byWire[request.cmd], command.handler != .client else {
            return .fail(ErrorInfo(code: .unknownCommand, message: "Unknown command \(request.cmd).", hint: "inlay --help"))
        }
        if command.gated, !enabled {
            return .fail(ErrorInfo(code: .disabled, message: "Command-line control is turned off.",
                                   hint: "Turn on Settings ▸ Advanced ▸ Allow command-line control"))
        }
        guard let handler = handlers[command.wire] else {
            return .fail(ErrorInfo(code: .internal, message: "This version of Inlay can't do \(command.name) yet."))
        }
        var checked = request
        do throws(ArgError) {
            // No cwd or home: the CLI has made paths absolute; `-` (stdin) never reaches the app.
            checked.args = try Validate.args(request.args, for: command, context: ValidationContext())
        } catch {
            return .fail(error.info)
        }
        return .run(command, handler, checked)
    }

    // MARK: - Start and stop

    public enum StartError: Error, Equatable, CustomStringConvertible {
        /// Another Inlay answers on the socket.
        case inUse
        case pathTooLong
        case system(String, Int32)

        public var description: String {
            switch self {
            case .inUse: "another instance answers on the socket"
            case .pathTooLong: "the socket path is too long"
            case .system(let call, let e): "\(call) failed: \(String(cString: strerror(e)))"
            }
        }
    }

    /// Binds and listens. A socket file nobody answers on is stale and replaced; one that answers
    /// belongs to another instance, which keeps it (`inUse`).
    public func start() throws(StartError) {
        guard listenSource == nil else { return }
        guard path.utf8.count <= WirePaths.maxSocketPathBytes else { throw .pathTooLong }
        try Self.prepareDirectory(for: path)
        if Self.someoneAnswers(at: path) { throw .inUse }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        var addr = Self.address(path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = errno; close(fd); throw .system("bind", e) }
        chmod(path, 0o600)
        var st = stat()
        if stat(path, &st) == 0 { boundInode = st.st_ino }
        guard listen(fd, 16) == 0 else { let e = errno; close(fd); unlink(path); throw .system("listen", e) }
        Self.setNonBlocking(fd)

        let source = Self.makeListener(fd: fd, queue: io, ownUID: ownUID) { [weak self] client in
            Task { @MainActor in
                if let self { self.accepted(client) } else { close(client) }
            }
        }
        source.resume()
        listenSource = source
        Self.active = self
        log.notice("command line: listening on \(self.path, privacy: .public)")
        Self.sweepOutputDirectory()
    }

    /// The listening socket's source. Nonisolated, so its handlers run on `queue` and not as
    /// main-actor code: accepts everything pending, checking each peer before anything is read.
    nonisolated private static func makeListener(fd: Int32, queue: DispatchQueue, ownUID: uid_t,
                                                 accepted: @escaping @Sendable (Int32) -> Void) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { break }
                var uid: uid_t = 0, gid: gid_t = 0
                guard getpeereid(client, &uid, &gid) == 0, peerAllowed(peerUID: uid, ownUID: ownUID) else {
                    close(client)
                    continue
                }
                setNonBlocking(client)
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                accepted(client)
            }
        }
        source.setCancelHandler { close(fd) }
        return source
    }

    /// Closes the socket and every connection, cancelling their work. Idempotent.
    public func stop() {
        guard let source = listenSource else { return }
        source.cancel()
        listenSource = nil
        var st = stat()
        if let inode = boundInode, stat(path, &st) == 0, st.st_ino == inode { unlink(path) }
        boundInode = nil
        for id in Array(connections.keys) { dropConnection(id) }
        idleCheck?.cancel()
        idleCheck = nil
        if activityShown { activityShown = false; onActivity?(false) }
        if Self.active === self { Self.active = nil }
        log.notice("command line: stopped")
    }

    public var isListening: Bool { listenSource != nil }

    // MARK: - Connections

    private final class ConnectionState {
        let channel: Channel
        /// Lines not yet started, oldest first, with their sizes (the channel stops reading while
        /// too many or too large are waiting here, `Channel.consumed` lets it go on).
        var lines: [(text: String, bytes: Int)] = []
        /// A request of this connection is being answered.
        var inFlight: Job?
        init(channel: Channel) { self.channel = channel }
    }

    /// Lines read but not yet started, across every connection (I/O queue only).
    private let budget = ChannelBudget()

    /// Connections open now (tests).
    var connectionCount: Int { connections.count }

    private func accepted(_ fd: Int32) {
        let channel = Channel(fd: fd, queue: io, maxLine: WireLimits.maxLineBytes, budget: budget)
        guard listenSource != nil, connections.count < WireLimits.maxConnections else {
            // Too many clients at once: this one is told so and closed, never registered.
            channel.start(onLine: { _, _ in }, onOversize: {}, onClose: {})
            channel.send(Response.failure("", CLIError.busy("Too many command-line connections are open.", hint: "Retry in a moment").info).line)
            channel.closeAfterFlush()
            return
        }
        nextConnectionID += 1
        let id = nextConnectionID
        connections[id] = ConnectionState(channel: channel)
        channel.start(onLine: { [weak self] line, bytes in
            Task { @MainActor in self?.received(line, bytes: bytes, on: id) }
        }, onOversize: { [weak self] in
            Task { @MainActor in self?.oversize(on: id) }
        }, onClose: { [weak self] in
            // Every way a channel ends (hang-up, a write error, an oversize line, a client that
            // won't read its replies, stop) comes here exactly once.
            Task { @MainActor in self?.dropConnection(id) }
        })
    }

    private func received(_ line: String, bytes: Int, on id: Int) {
        guard let conn = connections[id] else { return }
        conn.lines.append((line, bytes))
        pump(id)
    }

    private func oversize(on id: Int) {
        guard let conn = connections[id] else { return }
        conn.channel.send(Response.failure("", ErrorInfo(code: .tooLarge, message: "A request line is longer than 1 MiB.")).line)
        conn.channel.closeAfterFlush()
        conn.lines.removeAll()
    }

    /// The peer hung up (or the server stops): its request is cancelled, its waiting lines dropped.
    private func dropConnection(_ id: Int) {
        guard let conn = connections.removeValue(forKey: id) else { return }
        conn.lines.removeAll()
        if let job = conn.inFlight {
            job.abandoned = true
            if let i = waiting.firstIndex(where: { $0 === job }) {
                waiting.remove(at: i)
            } else {
                job.task?.cancel()
            }
        }
        conn.channel.close()
    }

    /// Starts the connection's next line, unless one is already being answered.
    private func pump(_ id: Int) {
        guard let conn = connections[id], conn.inFlight == nil, !conn.lines.isEmpty else { return }
        let (line, bytes) = conn.lines.removeFirst()
        conn.channel.consumed(bytes)
        let request: Request
        do {
            request = try Request(line: line)
        } catch {
            reply(Response.failure("", ErrorInfo(code: .usage, message: error.message)), to: id)
            pump(id)
            return
        }
        switch Self.route(request, handlers: handlers, enabled: Self.enabledOverride ?? isEnabled()) {
        case .fail(let info):
            reply(.failure(request.id, info), to: id)
            pump(id)
        case .run(let command, let handler, let request):
            let job = Job(connection: id, request: request, command: command, handler: handler,
                          deadlineMs: Self.deadlineMilliseconds(request, command: command))
            conn.inFlight = job
            if command.lane == .control {
                execute(job)
            } else if running == nil, waiting.isEmpty {
                running = job
                setBusy()
                execute(job)
            } else if waiting.count >= WireLimits.maxQueued {
                conn.inFlight = nil
                reply(.failure(request.id, CLIError.busy("Too many commands are waiting.", hint: "Retry in a moment").info), to: id)
                pump(id)
            } else {
                waiting.append(job)
            }
        }
    }

    private func reply(_ response: Response, to id: Int) {
        connections[id]?.channel.send(response.line)
    }

    // MARK: - Jobs

    final class Job {
        let connection: Int
        let request: Request
        let command: Command
        let handler: CLIHandler
        let deadlineMs: Int
        var task: Task<Response, Never>?
        /// Answered already (by a timeout), or nobody is left to answer.
        var replied = false
        var abandoned = false

        init(connection: Int, request: Request, command: Command, handler: @escaping CLIHandler, deadlineMs: Int) {
            self.connection = connection
            self.request = request
            self.command = command
            self.handler = handler
            self.deadlineMs = deadlineMs
        }
    }

    private func execute(_ job: Job) {
        let ctx = context()
        let handler = job.handler, request = job.request
        let task = Task { @MainActor () -> Response in
            do throws(CLIError) {
                return .success(request.id, try await handler(request, ctx))
            } catch {
                // A cancelled request whose handler didn't notice still says so.
                return .failure(request.id, error.info)
            }
        }
        job.task = task
        let deadline = Task { @MainActor [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(job.deadlineMs))) != nil else { return }
            self?.timedOut(job)
        }
        Task { @MainActor [weak self] in
            let response = await task.value
            deadline.cancel()
            self?.finished(job, response)
        }
    }

    private func timedOut(_ job: Job) {
        guard !job.replied, !job.abandoned else { return }
        job.task?.cancel()
        let seconds = Double(job.deadlineMs) / 1000
        answer(job, .failure(job.request.id, ErrorInfo(code: .timeout, message: "\(job.command.name) didn't finish within \(seconds.formatted()) s.",
                                                        hint: "Pass a longer --timeout")))
    }

    private func finished(_ job: Job, _ response: Response) {
        if !job.replied, !job.abandoned { answer(job, response) }
        if running === job {
            running = nil
            startNext()
            if running == nil { setIdleSoon() }
        }
    }

    /// Sends the job's reply and lets its connection go on to its next line.
    private func answer(_ job: Job, _ response: Response) {
        job.replied = true
        reply(response, to: job.connection)
        if let conn = connections[job.connection], conn.inFlight === job {
            conn.inFlight = nil
            pump(job.connection)
        }
    }

    private func startNext() {
        guard running == nil, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        running = job
        execute(job)
    }

    private func setBusy() {
        idleCheck?.cancel()
        idleCheck = nil
        guard !activityShown else { return }
        activityShown = true
        onActivity?(true)
    }

    /// Clears the activity a moment after the queue empties, so a burst of commands shows one
    /// steady dot instead of a flicker.
    private func setIdleSoon() {
        idleCheck?.cancel()
        idleCheck = Task { @MainActor [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil, let self, running == nil, activityShown else { return }
            activityShown = false
            onActivity?(false)
        }
    }

    /// `inlay cancel`: the queue's running request is cancelled. True if there was one.
    @discardableResult
    func cancelRunning() -> Bool {
        guard let job = running, !job.replied else { return false }
        job.task?.cancel()
        return true
    }

    // MARK: - Setup helpers

    #if SNAPLINE_SELFTEST
    /// Self-test builds share the app's defaults: `INLAY_ALLOW_CLI=1` turns the gate on for the
    /// e2e run without touching the user's setting.
    static let enabledOverride: Bool? = ProcessInfo.processInfo.environment["INLAY_ALLOW_CLI"] == "1" ? true : nil
    #else
    static let enabledOverride: Bool? = nil
    #endif

    /// The socket's folder, created 0700 (and our own app folder kept 0700).
    private static func prepareDirectory(for path: String) throws(StartError) {
        let dir = (path as NSString).deletingLastPathComponent
        guard !dir.isEmpty else { return }
        if !FileManager.default.fileExists(atPath: dir) {
            do {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                throw .system("mkdir", (error as NSError).code == NSFileWriteNoPermissionError ? EACCES : EIO)
            }
        }
        if dir + "/" == WirePaths.appDirectory() { chmod(dir, 0o700) }
    }

    /// Whether something accepts connections at `path` (another instance).
    nonisolated static func someoneAnswers(at path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = address(path)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return r == 0
    }

    nonisolated static func address(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8.prefix(WirePaths.maxSocketPathBytes))
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    nonisolated static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }

    /// Images left in the default output folder for more than a day go (spec §1.6). Only that
    /// folder (Inlay's own, in the per-user temp dir), never one named with `INLAY_OUT_DIR`, and
    /// only files Inlay names there itself (`isGeneratedOutput`): no folders, links or anything else.
    private static var swept = false
    private static func sweepOutputDirectory() {
        guard !swept else { return }
        swept = true
        let dir = URL(fileURLWithPath: WirePaths.outDirectory(environment: [:]), isDirectory: true)
        DispatchQueue.global(qos: .background).async {
            sweepOutputDirectory(dir, olderThan: 24 * 3600, now: Date())
        }
    }

    /// Deletes the generated output files in `dir` last modified more than `age` before `now`.
    @discardableResult
    nonisolated static func sweepOutputDirectory(_ dir: URL, olderThan age: TimeInterval, now: Date) -> [String] {
        var st = stat()
        // The folder itself must be a real folder, not a link to somewhere else.
        guard lstat(dir.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return [] }
        var removed: [String] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where isGeneratedOutput(name) {
            let path = dir.appending(path: name).path
            guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { continue }
            let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            guard now.timeIntervalSince(modified) > age, unlink(path) == 0 else { continue }
            removed.append(name)
        }
        return removed
    }

    /// A name Inlay gives an output file: `d<N>-<n>.<ext>` and `d<N>-preview-<n>.png` (captures,
    /// exports, previews), or the hidden `.<that>.<8>.tmp` of one being written.
    nonisolated static func isGeneratedOutput(_ name: String) -> Bool {
        var name = Substring(name)
        if name.hasPrefix(".") {
            guard name.hasSuffix(".tmp") else { return false }
            name = name.dropFirst().dropLast(4)
            guard let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) == 9 else { return false }
            name = name[..<dot]
        }
        guard let dot = name.lastIndex(of: "."), ["png", "jpg", "jpeg", "heic"].contains(name[name.index(after: dot)...]) else { return false }
        let parts = name[..<dot].split(separator: "-", omittingEmptySubsequences: false)
        func digits(_ s: Substring) -> Bool { !s.isEmpty && s.allSatisfy { $0 >= "0" && $0 <= "9" } }
        guard parts.count == 2 || (parts.count == 3 && parts[1] == "preview"), let first = parts.first, first.first == "d",
              digits(first.dropFirst()), let last = parts.last, digits(last) else { return false }
        return true
    }
}

// MARK: - App wiring

extension CLIServer {
    /// The server for the app: every handler table, at the per-user socket (the self-test build's
    /// own name in self-test builds; `INLAY_SOCKET` overrides both). Nil, and logged, if it can't
    /// listen (another instance has the socket, say).
    static func startForApp(coordinator: CaptureCoordinator, settings: Settings, sessions: CLISessions) -> CLIServer? {
        #if SNAPLINE_SELFTEST
        let path = WirePaths.socketPath(selfTest: true)
        #else
        let path = WirePaths.socketPath()
        #endif
        let merged = CLIHandlers.merged()
        let server = CLIServer(path: path, handlers: merged.handlers,
                               context: { [weak coordinator, settings, sessions] in
                                   CLIContext(coordinator: coordinator!, settings: settings, sessions: sessions)
                               },
                               isEnabled: { [weak settings] in settings?.allowCommandLine ?? false })
        do throws(StartError) {
            try server.start()
            return server
        } catch {
            Logger(subsystem: "dev.snapline.Snapline", category: "cli").error("command line: not listening: \(error.description, privacy: .public)")
            return nil
        }
    }
}

// MARK: - One connection's bytes

/// Bytes of request lines read but not yet started, across every channel of one server. Touched
/// only on the server's I/O queue, which all its channels share.
final class ChannelBudget: @unchecked Sendable {
    let maxBytes: Int
    var bytes = 0
    /// Channels that stopped reading for want of room, to try again when some frees up.
    var waiting: [ObjectIdentifier: Channel] = [:]

    init(maxBytes: Int = WireLimits.maxPendingBytesTotal) { self.maxBytes = maxBytes }
}

/// A client socket: reads lines, writes replies. Everything here runs on the server's I/O queue;
/// callbacks hop to the main actor themselves.
///
/// Bounded: a line handed over counts against this channel (lines and bytes) and the server's
/// budget until the server starts it (`consumed`); while either is full the channel stops reading,
/// so a client that pipelines faster than it's answered just waits in its socket buffer. Replies
/// a client doesn't read pile up only to `maxUnsent`; past that it's disconnected.
final class Channel: @unchecked Sendable {
    private let fd: Int32
    private let queue: DispatchQueue
    private let maxLine: Int
    private let maxLines: Int
    private let maxBytes: Int
    private let maxUnsent: Int
    private let budget: ChannelBudget
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    /// The read source is suspended: no room for more lines.
    private var suspended = false
    private var inBuffer: [UInt8] = []
    private var outBuffer: [UInt8] = []
    private var outOffset = 0
    private var closed = false
    private var closeWhenFlushed = false
    /// Past an oversize line: the rest is ignored.
    private var discarding = false
    /// Lines handed over and not yet started, and their bytes.
    private var pendingLines = 0
    private var pendingBytes = 0
    private var onLine: (@Sendable (String, Int) -> Void)?
    private var onOversize: (@Sendable () -> Void)?
    private var onClose: (@Sendable () -> Void)?

    init(fd: Int32, queue: DispatchQueue, maxLine: Int, budget: ChannelBudget = ChannelBudget(),
         maxLines: Int = WireLimits.maxPendingLinesPerConnection, maxBytes: Int = WireLimits.maxPendingBytesPerConnection,
         maxUnsent: Int = WireLimits.maxUnsentReplyBytes) {
        self.fd = fd
        self.queue = queue
        self.maxLine = maxLine
        self.budget = budget
        self.maxLines = maxLines
        self.maxBytes = maxBytes
        self.maxUnsent = maxUnsent
    }

    /// Starts reading. `onLine` gets each line and its size in bytes (pass that to `consumed`);
    /// `onClose` runs once, whichever way the channel ends.
    func start(onLine: @escaping @Sendable (String, Int) -> Void, onOversize: @escaping @Sendable () -> Void,
               onClose: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard !closed else { onClose(); return }
            self.onLine = onLine
            self.onOversize = onOversize
            self.onClose = onClose
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [self] in readAvailable() }
            readSource = source
            source.resume()
        }
    }

    /// The server started a line of `bytes`: room for another.
    func consumed(_ bytes: Int) {
        queue.async { [self] in
            guard !closed else { return }
            pendingLines -= 1
            pendingBytes -= bytes
            budget.bytes -= bytes
            resumeIfRoom()
            // Room in the shared budget may let another channel go on.
            for other in budget.waiting.values where other !== self { other.resumeIfRoom() }
        }
    }

    private var hasRoom: Bool {
        pendingLines < maxLines && pendingBytes < maxBytes && budget.bytes < budget.maxBytes
    }

    private func readAvailable() {
        guard !closed, !suspended else { return }
        guard drainLines() else { pause(); return }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while !closed {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 {
                guard !discarding else { continue }
                inBuffer.append(contentsOf: chunk[0..<n])
                guard drainLines() else { pause(); return }
                if discarding { return }
                if inBuffer.count > maxLine { oversize(); return }
            } else if n < 0, errno == EAGAIN || errno == EINTR {
                return
            } else {
                // EOF or an error: the peer is gone.
                shutDown()
                return
            }
        }
    }

    /// Hands over the complete lines buffered, while there's room. False if it had to stop with
    /// lines (or the start of one) still buffered.
    private func drainLines() -> Bool {
        var start = 0
        defer { if start > 0 { inBuffer.removeSubrange(..<start) } }
        while !discarding, let nl = inBuffer[start...].firstIndex(of: UInt8(ascii: "\n")) {
            var end = nl
            if end > start, inBuffer[end - 1] == UInt8(ascii: "\r") { end -= 1 }
            let count = end - start
            if count > maxLine { start = 0; oversize(); return true }
            if count == 0 { start = nl + 1; continue }
            guard hasRoom else { return false }
            let line = String(decoding: inBuffer[start..<end], as: UTF8.self)
            start = nl + 1
            pendingLines += 1
            pendingBytes += count
            budget.bytes += count
            onLine?(line, count)
        }
        return true
    }

    private func oversize() {
        discarding = true
        inBuffer.removeAll()
        onOversize?()
    }

    private func pause() {
        guard !suspended, let readSource else { return }
        readSource.suspend()
        suspended = true
        budget.waiting[ObjectIdentifier(self)] = self
    }

    private func resumeIfRoom() {
        guard suspended, !closed, drainLines() else { return }
        suspended = false
        budget.waiting[ObjectIdentifier(self)] = nil
        readSource?.resume()
    }

    /// Queues `line` and a newline for the peer. A peer with more than `maxUnsent` bytes of
    /// replies it hasn't read is disconnected.
    func send(_ line: String) {
        queue.async { [self] in
            guard !closed else { return }
            if outBuffer.count - outOffset + line.utf8.count + 1 > maxUnsent { shutDown(); return }
            if outOffset > 0 {
                outBuffer.removeSubrange(..<outOffset)
                outOffset = 0
            }
            outBuffer.append(contentsOf: line.utf8)
            outBuffer.append(UInt8(ascii: "\n"))
            flush()
        }
    }

    private func flush() {
        while outOffset < outBuffer.count {
            let n = outBuffer.withUnsafeBytes { write(fd, $0.baseAddress! + outOffset, $0.count - outOffset) }
            if n > 0 {
                outOffset += n
            } else if n < 0, errno == EAGAIN || errno == EINTR {
                // The peer isn't reading yet: carry on when it can take more.
                if writeSource == nil {
                    let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
                    source.setEventHandler { [self] in flush() }
                    writeSource = source
                    source.resume()
                }
                return
            } else {
                shutDown()
                return
            }
        }
        outBuffer.removeAll(keepingCapacity: false)
        outOffset = 0
        writeSource?.cancel()
        writeSource = nil
        if closeWhenFlushed { shutDown() }
    }

    func closeAfterFlush() {
        queue.async { [self] in
            closeWhenFlushed = true
            if outBuffer.count == outOffset { shutDown() }
        }
    }

    func close() {
        queue.async { [self] in shutDown() }
    }

    /// The one way a channel ends: sources cancelled, its pending lines returned to the budget,
    /// the fd closed, and `onClose` told (once).
    private func shutDown() {
        guard !closed else { return }
        closed = true
        // A suspended source must be resumed before it's cancelled and released.
        if suspended, let readSource { readSource.resume() }
        suspended = false
        budget.waiting[ObjectIdentifier(self)] = nil
        readSource?.cancel()
        writeSource?.cancel()
        readSource = nil
        writeSource = nil
        budget.bytes -= pendingBytes
        pendingBytes = 0
        pendingLines = 0
        inBuffer = []
        outBuffer = []
        outOffset = 0
        Darwin.close(fd)
        let notify = onClose
        onLine = nil
        onOversize = nil
        onClose = nil
        notify?()
    }
}

// MARK: - Reading args

/// Typed reads of a request's args (wire names, snake_case). The CLI has checked them against the
/// command table; these only convert.
extension Request {
    func argBool(_ name: String) -> Bool? { self[name]?.bool }
    func argString(_ name: String) -> String? { self[name]?.string }
    func argDouble(_ name: String) -> Double? { self[name]?.double }
    func argInt(_ name: String) -> Int? { self[name]?.int }
    func argStrings(_ name: String) -> [String] {
        if let a = self[name]?.array { return a.compactMap(\.string) }
        return self[name]?.string.map { [$0] } ?? []
    }
    /// `[x,y,w,h]`.
    func argRect(_ name: String) -> CGRect? {
        guard let v = self[name]?.doubles, v.count == 4 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }
    /// `[x,y]`.
    func argPoint(_ name: String) -> CGPoint? {
        guard let v = self[name]?.doubles, v.count == 2 else { return nil }
        return CGPoint(x: v[0], y: v[1])
    }
}
