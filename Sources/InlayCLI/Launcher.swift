// Launch on demand (spec §1.3): connect; if nothing listens, start the app through LaunchServices
// (`/usr/bin/open -g -j`, hidden and in the background, so the app stays the responsible process
// for Screen Recording) and retry every 50 ms for up to 10 s.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

enum Launcher {
    /// Why connecting failed, for the caller to decide (status reports `running:false`).
    enum Unreachable: Error {
        /// Nothing listens (no socket, or a stale one).
        case notRunning
        /// The socket exists but connecting is refused by the system (often an agent sandbox).
        case blocked(Int32)
        /// Anything else.
        case failed(Int32)
    }

    /// Connects without launching.
    static func connectOnce(_ path: String) -> Result<Connection, Unreachable> {
        switch Connection.open(path) {
        case .success(let c): return .success(c)
        case .failure(let e):
            switch e.code {
            case ENOENT, ECONNREFUSED: return .failure(.notRunning)
            case EPERM, EACCES: return .failure(.blocked(e.code))
            default: return .failure(.failed(e.code))
            }
        }
    }

    /// The error when Inlay runs but has command-line control off (it then opens no socket at all).
    static let controlOff = ClientError(.disabled, "Inlay is running, but command-line control is off.",
                                        hint: "In Inlay: Settings ▸ Advanced ▸ Command line ▸ Allow command-line control")

    /// Nothing listens on the default socket, yet Inlay (this user's) is running: its command-line
    /// control is off. Only for the default socket: a custom one (`--socket`, `INLAY_SOCKET`; tests,
    /// a self-test app) says nothing about the user's Inlay.
    static func appRunningWithControlOff(_ path: String) -> Bool {
        guard path == WirePaths.socketPath(environment: [:]) else { return false }
        let uid = getuid()
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard n > 0 else { return false }
        var name = [CChar](repeating: 0, count: 64)
        var info = proc_bsdshortinfo()
        for pid in pids.prefix(n) where pid > 0 {
            let length = Int(proc_name(pid, &name, UInt32(name.count)))
            guard length == 5, String(decoding: name.prefix(5).map { UInt8(bitPattern: $0) }, as: UTF8.self) == "Inlay" else { continue }
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_uid == uid { return true }
        }
        return false
    }

    /// Connects, launching the app first when `launch` is set and nothing listens.
    /// Returns the connection and whether this call launched the app.
    static func connect(_ path: String, launch: Bool) throws(ClientError) -> (Connection, launched: Bool) {
        switch connectOnce(path) {
        case .success(let c): return (c, false)
        case .failure(.notRunning):
            if appRunningWithControlOff(path) { throw controlOff }
            guard launch else {
                throw ClientError(.appUnreachable, "Inlay isn't running.", hint: "inlay app launch")
            }
        case .failure(let other): throw error(other, path: path)
        }
        try launchApp()
        let deadline = IO.nowMs() + UInt64(WireLimits.launchWaitSeconds * 1000)
        while IO.nowMs() < deadline {
            try Interrupt.sleep(ms: 50)
            switch connectOnce(path) {
            case .success(let c): return (c, true)
            case .failure(.notRunning): continue
            case .failure(let other): throw error(other, path: path)
            }
        }
        throw ClientError(.appUnreachable, "Inlay didn't answer within \(WireLimits.launchWaitSeconds) s of launching.",
                          hint: "Open Inlay once by hand, then: inlay status")
    }

    static func error(_ u: Unreachable, path: String) -> ClientError {
        switch u {
        case .notRunning:
            ClientError(.appUnreachable, "Inlay isn't running.", hint: "inlay app launch")
        case .blocked(let e):
            ClientError(.appUnreachable, "Connecting to Inlay's socket was refused (\(IO.errorText(e))); a sandbox probably blocks local sockets.",
                        hint: "Allow \(path) in the sandbox, or run inlay outside the sandbox")
        case .failed(let e):
            ClientError(.appUnreachable, "Couldn't connect to Inlay at \(path): \(IO.errorText(e)).", hint: "inlay status")
        }
    }

    /// The `.app` this binary sits in (`…/Inlay.app/Contents/Helpers/inlay` → `…/Inlay.app`).
    static func bundlePath(executable: String? = IO.executablePath()) -> String? {
        guard let exe = executable, let r = exe.range(of: ".app/Contents/", options: .backwards) else { return nil }
        return String(exe[..<r.lowerBound]) + ".app"
    }

    /// `open -g -j <bundle>`, falling back to `open -g -j -b <bundle id>`.
    static func launchApp() throws(ClientError) {
        if let bundle = bundlePath(), run(["/usr/bin/open", "-g", "-j", bundle]) == 0 { return }
        let status = run(["/usr/bin/open", "-g", "-j", "-b", appBundleIdentifier])
        if status == 0 { return }
        throw ClientError(.appUnreachable, "Couldn't launch Inlay (open exited \(status)).",
                          hint: "Install Inlay.app, or run the inlay inside it (Inlay.app/Contents/Helpers/inlay)")
    }

    /// Runs a program with its output discarded; its exit status, or -1.
    static func run(_ argv: [String]) -> Int32 {
        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        var cargs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer { for p in cargs { free(p) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, argv[0], &actions, nil, &cargs, environ) == 0 else { return -1 }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { return -1 }
        }
        // WIFEXITED / WEXITSTATUS, which Swift doesn't import.
        return (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
    }
}

extension String {
    /// Foundation-free `range(of:options:.backwards)` for the one use above.
    func range(of needle: String, options: BackwardsSearch) -> Range<String.Index>? {
        guard !needle.isEmpty, needle.count <= count else { return nil }
        var i = index(endIndex, offsetBy: -needle.count)
        while true {
            if self[i...].hasPrefix(needle) { return i..<index(i, offsetBy: needle.count) }
            if i == startIndex { return nil }
            i = index(before: i)
        }
    }
}

enum BackwardsSearch { case backwards }
