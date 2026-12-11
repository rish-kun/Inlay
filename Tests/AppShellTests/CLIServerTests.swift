import AppKit
import Capture
import Darwin
import Foundation
import InlayProtocol
import Overlay
import Testing
@testable import AppShell

// The command line's server on a temp socket, with handlers stood in where the screen would be.

/// A blocking client on a background thread: sends `lines`, then reads one reply per line.
private func exchange(_ path: String, _ lines: [String], closeEarly: Bool = false) async -> [String] {
    await Task.detached { () -> [String] in
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = CLIServer.address(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { return ["connect failed \(errno)"] }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Generous: the handlers run on the main actor, which other suites' rendering tests can
        // hold for several seconds when the whole AppShell run shares one process.
        var tv = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let out = lines.map { $0 + "\n" }.joined()
        _ = out.withCString { write(fd, $0, strlen($0)) }
        if closeEarly { return [] }
        var replies: [String] = [], buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        while replies.count < lines.count {
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { break }
            buffer += chunk[0..<n]
            while let nl = buffer.firstIndex(of: 10) {
                replies.append(String(decoding: buffer[..<nl], as: UTF8.self))
                buffer.removeSubrange(...nl)
            }
        }
        return replies
    }.value
}

private func line(_ cmd: String, _ args: JSON = .object([]), id: String = "r", timeoutMs: Int? = nil) -> String {
    Request(id: id, cmd: cmd, args: args, timeoutMs: timeoutMs).line
}

private func reply(_ text: String) -> Response? { try? Response(line: text) }

@MainActor private var socketCounter = 0
/// Short enough for sun_path wherever the temp dir is.
@MainActor private func tempSocket() -> String {
    socketCounter += 1
    return "/tmp/inlay-t\(getpid())-\(socketCounter).sock"
}

@MainActor
private func makeContext(_ settings: Settings) -> CLIContext {
    _ = NSApplication.shared
    let capture = CaptureService()
    let c = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
    c.screenCaptureGranted = { true }
    return CLIContext(coordinator: c, settings: settings, sessions: CLISessions(coordinator: c))
}

@MainActor
private func freshSettings() -> Settings { Settings(defaults: UserDefaults(suiteName: "cli-\(UUID())")!) }

@MainActor
private func makeServer(handlers: [String: CLIHandler], enabled: Bool = true, path: String = tempSocket()) throws -> CLIServer {
    let settings = freshSettings()
    let ctx = makeContext(settings)
    let server = CLIServer(path: path, handlers: handlers, context: { ctx }, isEnabled: { enabled })
    try server.start()
    return server
}

/// Gates a handler until the test opens it.
@MainActor private final class Gate {
    var open = false
    var started = false
    var sawCancel = false
    var order: [String] = []
    func wait() async {
        started = true
        while !open {
            if Task.isCancelled { sawCancel = true; return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Counters a channel's callbacks bump from its queue.
private final class Counts: @unchecked Sendable {
    private let lock = NSLock()
    private var l = 0, c = 0
    var lines: Int { lock.withLock { l } }
    var closes: Int { lock.withLock { c } }
    func add(lines: Int = 0, closes: Int = 0) { lock.withLock { l += lines; c += closes } }
}

@MainActor
private func until(_ condition: () -> Bool, seconds: Double = 3) async {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
}

@Suite(.serialized) @MainActor
struct CLIServerTests {
    @Test func statusRoundTripsOnATempSocketAndTheFileIsPrivate() async throws {
        let server = try makeServer(handlers: CLIHandlers.merged().handlers)
        defer { server.stop() }
        let replies = await exchange(server.path, [line("status", id: "s1"), line("displays.list", id: "s2")])
        try #require(replies.count == 2, "replies: \(replies)")
        let status = try #require(reply(replies[0]))
        #expect(status.id == "s1" && status.ok)
        #expect(status.result?["protocol"]?.int == protocolVersion)
        #expect(status.result?["schema_hash"]?.string == Commands.schemaHash)
        #expect(reply(replies[1])?.result?["coordinates"]?.string?.contains("top-left") == true)
        var st = stat()
        #expect(stat(server.path, &st) == 0 && st.st_mode & 0o777 == 0o600)
        server.stop()
        #expect(access(server.path, F_OK) != 0, "stop removes the socket")
    }

    @Test func offMeansDisabledForEverythingButStatus() async throws {
        let server = try makeServer(handlers: CLIHandlers.merged().handlers, enabled: false)
        defer { server.stop() }
        let replies = await exchange(server.path, [line("status"), line("displays.list"), line("capture.fullscreen")])
        #expect(reply(replies[0])?.ok == true)
        #expect(reply(replies[1])?.error?.code == .disabled)
        #expect(reply(replies[2])?.error?.code == .disabled)
        #expect(reply(replies[2])?.error?.hint?.contains("Allow command-line control") == true)
    }

    @Test func routingRejectsOtherProtocolsUnknownAndClientCommands() {
        let handlers = CLIHandlers.merged().handlers
        func code(_ r: Request) -> ErrorCode? {
            if case .fail(let info) = CLIServer.route(r, handlers: handlers, enabled: true) { return info.code }
            return nil
        }
        #expect(code(Request(id: "", cmd: "status", v: 2)) == .protocolMismatch)
        #expect(code(Request(id: "", cmd: "nope.nothing")) == .unknownCommand)
        #expect(code(Request(id: "", cmd: "describe")) == .unknownCommand)
        #expect(code(Request(id: "", cmd: "status")) == nil)
        #expect(CLIServer.peerAllowed(peerUID: getuid(), ownUID: getuid()))
        #expect(!CLIServer.peerAllowed(peerUID: getuid() &+ 1, ownUID: getuid()))
        let interactive = Request(id: "", cmd: "capture.area", args: ["interactive": true])
        #expect(CLIServer.deadlineMilliseconds(interactive, command: Commands.byWire["capture.area"]!) == 300_000)
        #expect(CLIServer.deadlineMilliseconds(Request(id: "", cmd: "status", timeoutMs: 1500), command: Commands.byWire["status"]!) == 1500)
    }

    @Test func rawRequestsAreValidatedLikeTheCLIsSoNoValueCanTrap() {
        let handlers = CLIHandlers.merged().handlers
        func routed(_ cmd: String, _ args: JSON) -> CLIServer.Route {
            CLIServer.route(Request(id: "", cmd: cmd, args: args), handlers: handlers, enabled: true)
        }
        func code(_ cmd: String, _ args: JSON) -> ErrorCode? {
            if case .fail(let info) = routed(cmd, args) { return info.code }
            return nil
        }
        // Each of these reached a handler unchecked and trapped converting to Int.
        #expect(code("capture.area", ["rect": [1e100, 0, 10, 10]]) == .usage)
        #expect(code("capture.fullscreen", ["delay": 1e100]) == .usage)
        #expect(code("capture.window", ["window_id": 1e12]) == .usage)
        #expect(code("doc.move", ["doc": "d1", "annotation": ["a1"], "by": [1e300, 0]]) == .usage)
        #expect(code("capture.area", ["rect": [0, 0, 10, 10], "nope": 1]) == .usage)
        // In range, it runs, with the args as the CLI would have sent them.
        guard case .run(_, _, let checked) = routed("capture.area", ["rect": "10,20,30,40", "display": 1]) else {
            Issue.record("a valid request was refused")
            return
        }
        #expect(checked.args["rect"] == [10, 20, 30, 40])
    }

    @Test func theOutputSweepOnlyDeletesOldFilesInlayNamed() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)")
        let outside = fm.temporaryDirectory.appending(path: "outside-\(UUID().uuidString).png")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir); try? fm.removeItem(at: outside) }
        let old = Date().addingTimeInterval(-3 * 24 * 3600)
        func file(_ name: String, at date: Date = old) throws {
            let url = dir.appending(path: name)
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try file("d1-1.png")
        try file("d12-preview-3.png")
        try file(".d1-2.jpg.0a1b2c3d.tmp")
        try file("d2-1.png", at: Date())              // young
        try file("holiday.png")                         // the user's
        try file("d3-x.png")                            // not a name Inlay makes
        try fm.createDirectory(at: dir.appending(path: "d4-1.png"), withIntermediateDirectories: true)   // a folder
        try Data("keep".utf8).write(to: outside)
        try fm.createSymbolicLink(at: dir.appending(path: "d5-1.png"), withDestinationURL: outside)
        let removed = CLIServer.sweepOutputDirectory(dir, olderThan: 24 * 3600, now: Date())
        #expect(Set(removed) == ["d1-1.png", "d12-preview-3.png", ".d1-2.jpg.0a1b2c3d.tmp"])
        let left = Set(try fm.contentsOfDirectory(atPath: dir.path))
        #expect(left == ["d2-1.png", "holiday.png", "d3-x.png", "d4-1.png", "d5-1.png"])
        #expect(fm.fileExists(atPath: outside.path), "a link's target is never touched")
        // A folder handed over by a link isn't swept at all.
        let link = fm.temporaryDirectory.appending(path: "sweep-link-\(UUID().uuidString)")
        try fm.createSymbolicLink(at: link, withDestinationURL: dir)
        defer { try? fm.removeItem(at: link) }
        try file("d6-1.png")
        #expect(CLIServer.sweepOutputDirectory(link, olderThan: 24 * 3600, now: Date()).isEmpty)
    }

    @Test func aChannelStopsReadingWhileItsLinesWaitAndClosesOnce() async throws {
        var fds: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[1]) }
        CLIServer.setNonBlocking(fds[0])
        let queue = DispatchQueue(label: "channel-test")
        let budget = ChannelBudget()
        let channel = Channel(fd: fds[0], queue: queue, maxLine: 1024, budget: budget, maxLines: 2, maxBytes: 1 << 20, maxUnsent: 64)
        let seen = Counts()
        channel.start(onLine: { _, _ in seen.add(lines: 1) }, onOversize: {}, onClose: { seen.add(closes: 1) })
        let ten = String(repeating: "{}\n", count: 10)
        _ = ten.withCString { write(fds[1], $0, strlen($0)) }
        await until { seen.lines == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(seen.lines == 2, "two lines waiting: it stops there")
        #expect(queue.sync { budget.bytes } == 4)
        channel.consumed(2)
        await until { seen.lines == 3 }
        #expect(seen.lines == 3, "one started, one more read")
        // A client that doesn't read its replies: past maxUnsent it's closed, and told once.
        channel.send(String(repeating: "y", count: 100))
        channel.close()
        await until { seen.closes > 0 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen.closes == 1)
        #expect(queue.sync { budget.bytes } == 0, "its waiting lines are returned to the budget")
    }

    @Test func aConnectionClosedByTheServerIsForgotten() async throws {
        let server = try makeServer(handlers: CLIHandlers.merged().handlers)
        defer { server.stop() }
        let big = String(repeating: "a", count: WireLimits.maxLineBytes + 10)
        let replies = await exchange(server.path, [big])
        #expect(reply(replies.first ?? "")?.error?.code == .tooLarge)
        await until { server.connectionCount == 0 }
        #expect(server.connectionCount == 0, "closing after the too_large reply unregisters the connection")
    }

    @Test func everyAppCommandHasExactlyOneHandler() {
        let merged = CLIHandlers.merged()
        #expect(merged.duplicates.isEmpty)
        let appCommands = Commands.all.filter { $0.handler != .client }
        for (group, table) in CLIHandlers.tables {
            for name in table.keys {
                #expect(Commands.byWire[name]?.handler == group, "\(name) answered by the \(group) table")
            }
        }
        for c in appCommands where [.capture, .system, .history].contains(c.handler) {
            #expect(merged.handlers[c.wire] != nil, "no handler for \(c.wire)")
        }
        let missing = appCommands.filter { merged.handlers[$0.wire] == nil }.map(\.wire)
        #expect(missing.isEmpty, "commands without a handler: \(missing)")
    }

    @Test func controlLaneAnswersWhileTheQueueWaitsAndTheQueueIsFIFO() async throws {
        let gate = Gate()
        let handlers: [String: CLIHandler] = [
            "doc.list": { _, _ throws(CLIError) in await gate.wait(); gate.order.append("slow"); return [:] },
            "displays.list": { _, _ throws(CLIError) in gate.order.append("queued"); return [:] },
            "status": { _, _ throws(CLIError) in gate.order.append("status"); return [:] },
        ]
        let server = try makeServer(handlers: handlers)
        defer { server.stop() }
        async let slow = exchange(server.path, [line("doc.list")])
        await until { gate.started }
        async let queued = exchange(server.path, [line("displays.list")])
        let status = await exchange(server.path, [line("status")])
        #expect(reply(status[0])?.ok == true)
        #expect(gate.order == ["status"], "status answered while doc.list holds the queue")
        gate.open = true
        _ = await (slow, queued)
        #expect(gate.order == ["status", "slow", "queued"])
    }

    @Test func aClientHangingUpCancelsItsRequestAndDeadlinesAnswerTimeout() async throws {
        let gate = Gate()
        let handlers: [String: CLIHandler] = ["doc.list": { _, _ throws(CLIError) in await gate.wait(); return [:] }]
        let server = try makeServer(handlers: handlers)
        defer { server.stop() }
        _ = await exchange(server.path, [line("doc.list")], closeEarly: true)
        await until { gate.sawCancel }
        #expect(gate.sawCancel)

        let late = Gate()
        let server2 = try makeServer(handlers: ["doc.list": { _, _ throws(CLIError) in await late.wait(); return [:] }])
        defer { server2.stop() }
        let r = await exchange(server2.path, [line("doc.list", timeoutMs: 80)])
        #expect(reply(r[0])?.error?.code == .timeout)
        await until { late.sawCancel }
        #expect(late.sawCancel, "the work past its deadline is cancelled")
    }

    @Test func aStaleSocketIsReplacedButALiveOneIsLeftAlone() throws {
        let path = tempSocket()
        // A socket file nobody listens on (a crashed run's).
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = CLIServer.address(path)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(fd)
        let first = try makeServer(handlers: [:], path: path)
        defer { first.stop() }
        #expect(first.isListening)
        let second = CLIServer(path: path, handlers: [:], context: { makeContext(freshSettings()) }, isEnabled: { true })
        #expect(throws: CLIServer.StartError.inUse) { try second.start() }
        #expect(access(path, F_OK) == 0, "the live socket is still there")
    }

    @Test func areaCaptureFromAFakeScreenWritesTheFileAndKeepsItQuiet() async throws {
        let shown = CLIScreenCapture.region
        defer { CLIScreenCapture.region = shown }
        var asked: CGRect?
        CLIScreenCapture.region = { rect, d, _, _ throws(CaptureError) in
            asked = rect
            let w = Int(rect.width * d.scale), h = Int(rect.height * d.scale)
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()!
        }
        let settings = freshSettings()
        let ctx = makeContext(settings)
        let dir = FileManager.default.temporaryDirectory.appending(path: "cli-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appending(path: "a.png").path
        let handler = try #require(CLIHandlers.capture["capture.area"])
        let req = Request(id: "", cmd: "capture.area", args: ["rect": [10, 20, 100, 50], "display": 1, "out": .string(out), "history": false])
        let result = try await handler(req, ctx)
        let d = DisplayInfo.all()[0]
        #expect(asked == CGRect(x: d.cgBounds.minX + 10, y: d.cgBounds.minY + 20, width: 100, height: 50))
        #expect(result["path"]?.string == out && FileManager.default.fileExists(atPath: out))
        #expect(result["width"]?.int == Int(100 * d.scale) && result["clipped"]?.bool == false)
        #expect(result["capture"] == JSON.null, "--no-history keeps nothing")
        #expect(!ctx.coordinator.busy)
        // The same path again needs --force.
        await #expect(throws: CLIError.self) { _ = try await handler(req, ctx) }
        // A human capture in progress: busy, at once.
        ctx.coordinator.busy = true
        do {
            _ = try await handler(req, ctx)
            Issue.record("expected busy")
        } catch {
            #expect(error.code == .busy)
        }
        ctx.coordinator.busy = false
    }

    @Test func regionsDisplaysHistoryRefsAndSettingValues() throws {
        let a = DisplayInfo(id: 1, appKitFrame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2, safeTopInset: 0)
        let b = DisplayInfo(id: 77, appKitFrame: CGRect(x: 1000, y: 0, width: 500, height: 400), scale: 1, safeTopInset: 0)
        // cgBounds reads the real display list, so pure region maths is checked through display-relative rects
        // against the displays found, and through the index/id rules.
        #expect(try CaptureCoordinator.cliDisplay(.number(2), displays: [a, b], mouse: { a }).id == 77)
        #expect(try CaptureCoordinator.cliDisplay(.number(77), displays: [a, b], mouse: { a }).id == 77)
        #expect(throws: CLIError.self) { try CaptureCoordinator.cliDisplay(.number(5), displays: [a, b], mouse: { a }) }
        let real = DisplayInfo.all()
        if let first = real.first {
            let (rect, d, clipped) = try CaptureCoordinator.cliRegion(CGRect(x: first.cgBounds.width - 50, y: 0, width: 100, height: 10),
                                                                      display: .number(1), displays: real, mouse: { first })
            #expect(d.id == first.id && clipped && rect.width == 50)
        }
        let ids = ["0003-c", "0002-b", "0001-a"]
        #expect(try CaptureCoordinator.cliResolveHistory("latest", ids: ids) == "0003-c")
        #expect(try CaptureCoordinator.cliResolveHistory("latest~2", ids: ids) == "0001-a")
        #expect(throws: CLIError.self) { try CaptureCoordinator.cliResolveHistory("latest~3", ids: ids) }
        #expect(throws: CLIError.self) { try CaptureCoordinator.cliResolveHistory("0009-z", ids: ids) }
        let padding = try #require(Commands.settings.first { $0.name == "window-padding" })
        #expect(try CLISettings.coerce("24", for: padding) == .number(24))
        #expect(throws: CLIError.self) { try CLISettings.coerce("400", for: padding) }
        let sound = try #require(Commands.settings.first { $0.name == "capture-sound" })
        #expect(try CLISettings.coerce("on", for: sound) == true)
        #expect(CLISettings.kebab("trimShadow") == "trim-shadow" && CLISettings.camel("image-background") == "imageBackground")
        #expect(CLIWindowList.visibleFraction(of: CGRect(x: 0, y: 0, width: 100, height: 100),
                                              under: [CGRect(x: 0, y: 0, width: 50, height: 100)]) == 0.5)
    }
}
