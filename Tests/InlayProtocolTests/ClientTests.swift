// The built `inlay` (InlayCLI) against a fake app: a tiny Unix-socket server in the test. Checks
// the request it sends, how replies and errors print, exit codes, timeouts and Ctrl-C.
import Darwin
import Foundation
import MachO
import Testing
@testable import InlayProtocol

/// Answers each request line with `reply(line)`; nil never answers (until the client hangs up).
private final class FakeApp: @unchecked Sendable {
    let path: String
    private let fd: Int32
    private let lock = NSLock()
    private var lines: [String] = []
    private var hangUpCount = 0
    private let reply: @Sendable (Request) -> Response?

    init(_ reply: @escaping @Sendable (Request) -> Response?) throws {
        path = "/tmp/inlay-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        self.reply = reply
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0, listen(fd, 8) == 0 else { throw POSIXError(.EADDRINUSE) }
        Thread.detachNewThread { [self] in serve() }
    }

    /// Closes the listener (its thread then ends) and removes the socket file. Call with defer:
    /// the serving thread keeps this object alive, so deinit alone never runs.
    func stop() {
        close(fd)
        unlink(path)
    }

    var received: [String] { lock.withLock { lines } }
    /// Connections the client closed.
    var hangUps: Int { lock.withLock { hangUpCount } }

    private func serve() {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { return }
            Thread.detachNewThread { [self] in handle(c) }
        }
    }

    private func handle(_ c: Int32) {
        defer { close(c) }
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(c, &chunk, chunk.count)
            if n <= 0 { lock.withLock { hangUpCount += 1 }; return }
            buffer += chunk[0..<n]
            while let nl = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<nl], as: UTF8.self)
                buffer.removeSubrange(...nl)
                lock.withLock { lines.append(line) }
                guard let request = try? Request(line: line) else { return }
                guard let response = reply(request) else { continue }
                let out = Array((response.line + "\n").utf8)
                _ = out.withUnsafeBytes { write(c, $0.baseAddress, $0.count) }
            }
        }
    }
}

/// `…/debug/InlayCLI`, next to this test bundle.
private func cliPath() throws -> String {
    for i in 0..<_dyld_image_count() {
        let name = String(cString: _dyld_get_image_name(i))
        if let r = name.range(of: ".xctest/") {
            let dir = (String(name[..<r.lowerBound]) as NSString).deletingLastPathComponent
            let path = dir + "/InlayCLI"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
    }
    Issue.record("InlayCLI isn't built next to the test bundle")
    throw POSIXError(.ENOENT)
}

private struct Run {
    var status: Int32
    var stdout: String
    var stderr: String
    var seconds: Double
}

/// Runs the CLI; with `interruptWhen`, sends SIGINT once it returns true (polled for up to 10 s).
private func inlay(_ args: [String], stdin: String? = nil, cwd: String = "/tmp", interruptWhen: (() -> Bool)? = nil) throws -> Run {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: try cliPath())
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: cwd)
    let out = Pipe(), err = Pipe(), input = Pipe()
    p.standardOutput = out
    p.standardError = err
    p.standardInput = input
    let start = Date()
    try p.run()
    if let stdin { input.fileHandleForWriting.write(Data(stdin.utf8)) }
    try input.fileHandleForWriting.close()
    if let interruptWhen {
        let deadline = Date().addingTimeInterval(10)
        while !interruptWhen(), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        kill(p.processIdentifier, SIGINT)
    }
    let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return Run(status: p.terminationStatus, stdout: String(decoding: o, as: UTF8.self), stderr: String(decoding: e, as: UTF8.self),
               seconds: Date().timeIntervalSince(start))
}

@Test func roundTripThroughTheSocket() throws {
    let app = try FakeApp { req in
        .success(req.id, ["doc": "d1", "annotation": ["id": "a1", "type": req.args["type"] ?? .null]])
    }
    defer { app.stop() }
    let r = try inlay(["doc", "add", "d1", "arrow", "--from", "40,60", "--to", "300,180", "--socket", app.path], cwd: "/tmp")
    #expect(r.status == 0, "\(r.stderr)")
    #expect(try JSON.parse(r.stdout) == ["ok": true, "result": ["doc": "d1", "annotation": ["id": "a1", "type": "arrow"]]])
    let sent = try Request(line: try #require(app.received.first))
    #expect(sent.v == 1 && sent.cmd == "doc.add" && sent.timeoutMs == 30_000)
    #expect(sent.args == ["doc": "d1", "type": "arrow", "from": [40, 60], "to": [300, 180]])

    // Paths are absolute against the caller's cwd; --text summarizes.
    let open = try inlay(["open", "shot.png", "--socket", app.path, "--text"], cwd: "/private/tmp")
    #expect(open.status == 0 && open.stdout.contains("doc: d1"))
    #expect(try Request(line: app.received[1]).args["file"] == "/private/tmp/shot.png")
}

@Test func appErrorsKeepTheirExitCodes() throws {
    let app = try FakeApp { req in .failure(req.id, ErrorInfo(code: .notFound, message: "No document d9", hint: "inlay doc list")) }
    defer { app.stop() }
    let r = try inlay(["doc", "info", "d9", "--socket", app.path])
    #expect(r.status == 6)
    #expect(try JSON.parse(r.stdout)["error"]?["code"] == "not_found")
    #expect(r.stderr == "inlay: No document d9 (try: inlay doc list)\n")

    // Usage errors never reach the app.
    let bad = try inlay(["doc", "info", "nope", "--socket", app.path])
    #expect(bad.status == 2 && app.received.count == 1)
}

@Test func timeoutAndCtrlCCancel() throws {
    let app = try FakeApp { _ in nil }   // never answers
    defer { app.stop() }
    let slow = try inlay(["doc", "list", "--timeout", "0.2", "--socket", app.path])
    #expect(slow.status == 124 && slow.seconds < 5)
    #expect(try JSON.parse(slow.stdout)["error"]?["code"] == "timeout")

    let interrupted = try inlay(["doc", "list", "--socket", app.path], interruptWhen: { app.received.count == 2 })
    #expect(interrupted.status == 130)
    #expect(try JSON.parse(interrupted.stdout)["error"]?["code"] == "cancelled")
    Thread.sleep(forTimeInterval: 0.2)
    #expect(app.hangUps == 2)   // the app learns to cancel from the closed socket
}

@Test func noAppRunning() throws {
    let missing = "/tmp/inlay-test-missing-\(getpid()).sock"
    let status = try inlay(["status", "--socket", missing])
    #expect(status.status == 0)
    #expect(try JSON.parse(status.stdout)["result"]?["running"] == false)
    let unreachable = try inlay(["doc", "list", "--no-launch", "--socket", missing])
    #expect(unreachable.status == 3)
    #expect(try JSON.parse(unreachable.stdout)["error"]?["code"] == "app_unreachable")
}

@Test func batchStreamsRepliesAndStopsAtAFailure() throws {
    let app = try FakeApp { req in
        req.cmd == "doc.info" ? .failure(req.id, ErrorInfo(code: .notFound, message: "No document")) : .success(req.id, ["n": 1])
    }
    defer { app.stop() }
    let steps = """
        {"cmd":"doc.list"}
        {"cmd":"open","args":{"file":"a.png"},"id":"mine"}
        {"cmd":"doc info","args":{"doc":"d9"}}
        {"cmd":"doc.list"}
        """
    let r = try inlay(["batch", "--socket", app.path], stdin: steps, cwd: "/private/tmp")
    let lines = r.stdout.split(separator: "\n").map { try? JSON.parse(String($0)) }
    #expect(r.status == 6 && lines.count == 3)
    #expect(lines[1]?["id"] == "mine" && lines[2]?["ok"] == false)
    #expect(try Request(line: app.received[1]).args["file"] == "/private/tmp/a.png")

    let keepGoing = try inlay(["batch", "--keep-going", "--socket", app.path], stdin: steps + "\n{\"cmd\":\"doc.add\",\"args\":{}}")
    #expect(keepGoing.status == 6 && keepGoing.stdout.split(separator: "\n").count == 5)
}

@Test func batchRejectsATimeoutThatIsntAFewMilliseconds() throws {
    let app = try FakeApp { req in .success(req.id, [:]) }
    defer { app.stop() }
    // 1e100 used to trap converting to Int; now it's a usage error and never reaches the app.
    for bad in ["1e100", "-5", "\"soon\""] {
        let r = try inlay(["batch", "--socket", app.path], stdin: "{\"cmd\":\"status\",\"timeout_ms\":\(bad)}")
        #expect(r.status == 2, "timeout_ms \(bad): \(r.stderr)")
        #expect(try JSON.parse(String(r.stdout.split(separator: "\n").first ?? ""))["error"]?["code"] == "usage")
    }
    #expect(app.received.isEmpty)
}

@Test func describeRunsWithoutTheApp() throws {
    let r = try inlay(["describe", "doc", "add"])
    #expect(r.status == 0)
    #expect(try JSON.parse(r.stdout)["wire"] == "doc.add")
    let all = try inlay(["describe"])
    #expect(try JSON.parse(all.stdout) == Describe.document())
}

// Review fix: `describe --skill --install` keeps a SKILL.md that's there but can't be read (it
// used to count as missing and was overwritten), as it keeps one that isn't Inlay's. Runs a copy
// of the CLI in a fake bundle, so it finds the skill files in ../Resources; writes only to a temp folder.
@Test func skillInstallKeepsAFileItCantRead() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-skill-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let helpers = root.appendingPathComponent("Inlay.app/Contents/Helpers", isDirectory: true)
    let resources = root.appendingPathComponent("Inlay.app/Contents/Resources", isDirectory: true)
    try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    let exe = helpers.appendingPathComponent("inlay")
    try FileManager.default.copyItem(atPath: try cliPath(), toPath: exe.path)
    try Data("---\nname: inlay\n---\n\n# Inlay\n".utf8).write(to: resources.appendingPathComponent(AgentSkill.skillResource))
    try Data("---\nname: inlay\n---\n\n# Inlay CLI\n".utf8).write(to: resources.appendingPathComponent(AgentSkill.referenceResource))
    let skills = root.appendingPathComponent("skills", isDirectory: true)
    let folder = skills.appendingPathComponent("inlay", isDirectory: true)
    let skillFile = folder.appendingPathComponent("SKILL.md")

    func install() throws -> Run {
        let p = Process()
        p.executableURL = exe
        p.arguments = ["describe", "--skill", "--install", "claude", "--dir", skills.path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Run(status: p.terminationStatus, stdout: String(decoding: o, as: UTF8.self), stderr: String(decoding: e, as: UTF8.self), seconds: 0)
    }

    // Unreadable: refused, untouched, nothing written beside it.
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("mine".utf8).write(to: skillFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: skillFile.path)
    let refused = try install()
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: skillFile.path)
    #expect(refused.status == ErrorCode.invalidState.exitCode, "\(refused.stdout) \(refused.stderr)")
    #expect(try String(contentsOf: skillFile, encoding: .utf8) == "mine")
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("reference.md").path))
    // UTF-16: refused too.
    let utf16 = try #require(("---\nname: inlay\n---\n" + AgentSkill.marker + "\n").data(using: .utf16))
    try utf16.write(to: skillFile)
    #expect(try install().status == ErrorCode.invalidState.exitCode)
    #expect(try Data(contentsOf: skillFile) == utf16)
    // Missing: installed.
    try FileManager.default.removeItem(at: skillFile)
    let ok = try install()
    #expect(ok.status == 0, "\(ok.stdout) \(ok.stderr)")
    #expect(try String(contentsOf: skillFile, encoding: .utf8).contains(AgentSkill.marker))
}
