// The socket client: connect, send one JSON line, read one reply line, with a deadline and Ctrl-C
// cancellation (spec §1.2, §1.5). Closing the socket mid-request is how the app learns to cancel.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

/// A failure on the CLI's side, with the exit code to use (an error's own, or 130 for Ctrl-C).
struct ClientError: Error {
    var info: ErrorInfo
    var exitCode: Int32

    init(_ code: ErrorCode, _ message: String, hint: String? = nil) {
        info = ErrorInfo(code: code, message: message, hint: hint)
        exitCode = code.exitCode
    }

    init(_ info: ErrorInfo) {
        self.info = info
        exitCode = info.code.exitCode
    }

    /// Ctrl-C (or SIGTERM): the request is abandoned and the app cancels it when the socket closes.
    static var interrupted: ClientError {
        var e = ClientError(.cancelled, "Interrupted; the request was cancelled.")
        e.exitCode = 130
        return e
    }
}

// MARK: - Ctrl-C

/// The write end of a self-pipe the signal handler pokes; polled next to the socket.
nonisolated(unsafe) private var interruptWriteFD: Int32 = -1

enum Interrupt {
    nonisolated(unsafe) static var readFD: Int32 = -1

    /// Routes SIGINT and SIGTERM to the self-pipe, and ignores SIGPIPE. Call once stdin has been
    /// read (before that, Ctrl-C should simply end the process).
    static func install() {
        guard readFD < 0 else { return }
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { return }
        for fd in fds {
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        readFD = fds[0]
        interruptWriteFD = fds[1]
        let handler: @convention(c) (Int32) -> Void = { _ in
            var b: UInt8 = 1
            _ = Darwin.write(interruptWriteFD, &b, 1)
        }
        signal(SIGINT, handler)
        signal(SIGTERM, handler)
        signal(SIGPIPE, SIG_IGN)
    }

    /// Sleeps up to `ms`; throws if interrupted meanwhile.
    static func sleep(ms: Int32) throws(ClientError) {
        var fds = [pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)]
        if readFD < 0 { usleep(UInt32(ms) * 1000); return }
        let n = poll(&fds, 1, ms)
        if n > 0 { throw .interrupted }
    }
}

// MARK: - Connection

final class Connection {
    let fd: Int32
    private var buffer: [UInt8] = []

    /// Another fd to read while waiting for the app: `inlay mcp` keeps reading stdin during a call,
    /// so it can answer pings and notice a cancellation. Throwing from `onReadable` abandons the
    /// request, and the closed socket tells the app to cancel it.
    struct Watch {
        var fd: Int32
        var onReadable: () throws(ClientError) -> Void
    }

    var watch: Watch?

    private init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    /// Connects to the socket at `path`; the errno on failure.
    static func open(_ path: String) -> Result<Connection, Int32Error> {
        let bytes = Array(path.utf8)
        var addr = sockaddr_un()
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return .failure(Int32Error(ENAMETOOLONG)) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(Int32Error(errno)) }
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc != 0 {
            let e = errno
            close(fd)
            return .failure(Int32Error(e))
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return .success(Connection(fd: fd))
    }

    /// Waits until the socket is ready for `events`, the deadline passes, or Ctrl-C.
    private func wait(_ events: Int32, deadline: UInt64, timeoutMessage: () -> ClientError) throws(ClientError) {
        while true {
            let now = IO.nowMs()
            guard now < deadline else { throw timeoutMessage() }
            let remaining = Int32(min(deadline - now, UInt64(Int32.max)))
            // poll skips entries whose fd is negative: no interrupt pipe yet, or nothing to watch.
            var fds = [pollfd(fd: fd, events: Int16(events), revents: 0), pollfd(fd: Interrupt.readFD, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: watch?.fd ?? -1, events: Int16(POLLIN), revents: 0)]
            let n = poll(&fds, 3, remaining)
            if n < 0 {
                if errno == EINTR { continue }
                throw ClientError(.ioError, "Waiting for the app failed: \(IO.errorText()).")
            }
            if fds[1].revents != 0 { throw .interrupted }
            if let watch, fds[2].revents != 0 { try watch.onReadable() }
            if fds[0].revents != 0 { return }
        }
    }

    /// Sends one request and returns its reply. The deadline is the request's own timeout plus a
    /// second, so the app's `timeout` reply normally arrives first.
    func roundTrip(_ request: Request, timeoutSeconds: Double) throws(ClientError) -> Response {
        let deadline = IO.nowMs() + UInt64(max(timeoutSeconds, 0) * 1000) + 1000
        let timedOut = {
            ClientError(.timeout, "No reply within \(JSON.text(timeoutSeconds)) s; the request was cancelled.",
                        hint: "Give more time with --timeout SECONDS, or check: inlay status")
        }
        var line = Array(request.line.utf8)
        line.append(UInt8(ascii: "\n"))
        var offset = 0
        while offset < line.count {
            try wait(POLLOUT, deadline: deadline, timeoutMessage: timedOut)
            let n = line.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + offset, $0.count - offset) }
            if n < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                throw ClientError(.appUnreachable, "Sending to the app failed: \(IO.errorText()).", hint: "inlay status")
            }
            offset += n
        }
        let text = try readLine(deadline: deadline, timeoutMessage: timedOut)
        let response: Response
        do { response = try Response(line: text) } catch {
            throw ClientError(.internal, "The app's reply isn't valid: \(error.message).")
        }
        if !request.id.isEmpty, !response.id.isEmpty, response.id != request.id {
            throw ClientError(.internal, "The app answered request \(response.id), not \(request.id).")
        }
        return response
    }

    /// Replies can carry an 8 MB image as base64, so they may be longer than a request line.
    static let maxReplyBytes = WireLimits.maxLineBytes + WireLimits.maxBase64Bytes / 3 * 4 + 65536

    private func readLine(deadline: UInt64, timeoutMessage: () -> ClientError) throws(ClientError) -> String {
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        var scanned = 0
        while true {
            if let nl = buffer[scanned...].firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: buffer[..<nl], as: UTF8.self)
                buffer.removeSubrange(...nl)
                return line
            }
            scanned = buffer.count
            guard buffer.count <= Connection.maxReplyBytes else { throw ClientError(.tooLarge, "The app's reply is too large.") }
            try wait(POLLIN, deadline: deadline, timeoutMessage: timeoutMessage)
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                throw ClientError(.appUnreachable, "Reading the app's reply failed: \(IO.errorText()).", hint: "inlay status")
            }
            if n == 0 {
                throw ClientError(.internal, "The app closed the connection without replying.", hint: "inlay status")
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}

/// An errno, as a typed error.
struct Int32Error: Error {
    var code: Int32
    init(_ code: Int32) { self.code = code }
}
