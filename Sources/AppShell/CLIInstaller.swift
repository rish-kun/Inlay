import Foundation

/// Installs the `inlay` command line (spec §6): a symlink, `~/.local/bin/inlay` by default, to the
/// helper inside the running bundle (`Inlay.app/Contents/Helpers/inlay`). No sudo, no copies: a link
/// keeps the CLI in step with the app across `make install` and updates.
///
/// The same rules as the CLI's own `inlay install` / `inlay uninstall`: an existing link is replaced
/// only if it points into an Inlay bundle (an older copy, a moved app); anything else at that path is
/// left alone and reported. Uninstall removes the link only if it points into an Inlay bundle.
/// Shell files are never edited; when the folder isn't on `PATH` the pane shows the line to add.
struct CLIInstaller {
    static let toolName = "inlay"
    /// Where the helper sits inside a bundle.
    static let helperSubpath = "Contents/Helpers/inlay"

    /// The helper to link to: `<bundle>/Contents/Helpers/inlay`.
    let helper: URL
    /// The user's home folder; `~/.local/bin` is the default link folder.
    let home: URL

    init(bundle: URL = Bundle.main.bundleURL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        helper = bundle.appendingPathComponent(Self.helperSubpath)
        self.home = home
    }

    init(helper: URL, home: URL) {
        self.helper = helper
        self.home = home
    }

    var defaultDirectory: URL { home.appendingPathComponent(".local/bin", isDirectory: true) }

    /// The helper exists (false when running from `swift run`/tests, outside a built bundle).
    var helperExists: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }

    // MARK: - State

    enum State: Equatable {
        /// Nothing at the path.
        case notInstalled
        /// A link to this bundle's helper.
        case installed
        /// A link into another Inlay bundle (another copy, or one that was moved or deleted).
        case otherCopy(target: String)
        /// A file or link that isn't Inlay's; install won't replace it.
        case foreign
    }

    func linkURL(in directory: URL) -> URL { directory.appendingPathComponent(Self.toolName) }

    func state(in directory: URL) -> State {
        let link = linkURL(in: directory)
        guard let target = Self.symlinkTarget(link) else {
            return Self.exists(link) ? .foreign : .notInstalled
        }
        if Self.standardized(target, relativeTo: directory) == Self.standardized(helper.path, relativeTo: directory) {
            return .installed
        }
        return Self.pointsIntoInlayBundle(Self.standardized(target, relativeTo: directory)) ? .otherCopy(target: target) : .foreign
    }

    /// The first folder, of the default and then `searchPath`'s, with an Inlay link in it, and its state.
    func findInstalled(searchPath: [URL] = []) -> (directory: URL, state: State)? {
        var seen = Set<String>()
        for dir in [defaultDirectory] + searchPath {
            guard seen.insert(dir.standardizedFileURL.path).inserted else { continue }
            let s = state(in: dir)
            switch s {
            case .installed, .otherCopy: return (dir, s)
            case .notInstalled, .foreign: continue
            }
        }
        return nil
    }

    // MARK: - Install and uninstall

    enum Failure: Error, Equatable, CustomStringConvertible {
        case helperMissing(String)
        case occupied(String)
        case io(String)

        var description: String {
            switch self {
            case .helperMissing(let p): "The command-line tool isn't in this copy of Inlay (\(p))."
            case .occupied(let p): "\(p) already exists and isn't Inlay's; remove it or choose another folder."
            case .io(let m): m
            }
        }
    }

    /// Links `<directory>/inlay` to the helper, creating the folder if needed. Returns the link.
    @discardableResult
    func install(into directory: URL? = nil) throws(Failure) -> URL {
        let dir = directory ?? defaultDirectory
        guard helperExists else { throw .helperMissing(helper.path) }
        let link = linkURL(in: dir)
        let fm = FileManager.default
        switch state(in: dir) {
        case .installed: return link
        case .foreign: throw .occupied(Self.abbreviate(link.path, home: home))
        case .otherCopy:
            do { try fm.removeItem(at: link) } catch { throw .io("Couldn't replace \(link.path): \(error.localizedDescription)") }
        case .notInstalled: break
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: helper.path)
        } catch {
            throw .io("Couldn't create \(Self.abbreviate(link.path, home: home)): \(error.localizedDescription)")
        }
        return link
    }

    /// Removes `<directory>/inlay` if it's a link into an Inlay bundle. Returns whether it removed one.
    @discardableResult
    func uninstall(from directory: URL? = nil) throws(Failure) -> Bool {
        let dir = directory ?? defaultDirectory
        switch state(in: dir) {
        case .notInstalled, .foreign: return false
        case .installed, .otherCopy:
            do { try FileManager.default.removeItem(at: linkURL(in: dir)) } catch {
                throw .io("Couldn't remove \(linkURL(in: dir).path): \(error.localizedDescription)")
            }
            return true
        }
    }

    // MARK: - PATH

    /// Whether `directory` is one of `pathValue`'s entries (`~`, `$HOME`, trailing slashes and `.`
    /// segments allowed).
    static func isOnPath(_ directory: URL, pathValue: String, home: URL) -> Bool {
        let want = directory.standardizedFileURL.resolvingSymlinksInPath().path
        for entry in pathValue.split(separator: ":") where !entry.isEmpty {
            var e = String(entry)
            if e == "~" || e.hasPrefix("~/") { e = home.path + e.dropFirst() }
            for token in ["$HOME", "${HOME}"] where e.hasPrefix(token) { e = home.path + e.dropFirst(token.count) }
            guard e.hasPrefix("/") else { continue }
            if URL(fileURLWithPath: e, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path == want { return true }
        }
        return false
    }

    /// The line for `~/.zprofile` that puts `directory` on `PATH`.
    static func pathLine(for directory: URL, home: URL) -> String {
        let dir = directory.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        let shown = dir == homePath ? "$HOME" : dir.hasPrefix(homePath + "/") ? "$HOME" + dir.dropFirst(homePath.count) : dir
        return "export PATH=\"\(shown):$PATH\""
    }

    /// `~/…` for paths in the home folder.
    static func abbreviate(_ path: String, home: URL) -> String {
        let h = home.standardizedFileURL.path
        if path == h { return "~" }
        return path.hasPrefix(h + "/") ? "~" + path.dropFirst(h.count) : path
    }

    /// The `PATH` a new Terminal window gets: the user's login shell, run interactively (zsh reads
    /// both ~/.zprofile and ~/.zshrc) with no terminal, and killed after `timeout` seconds. Nil if it
    /// can't be read. The app's own `PATH` is launchd's, which knows nothing about shell files.
    nonisolated static func loginShellPath(timeout: TimeInterval = 3) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: readLoginShellPath(timeout: timeout)) }
        }
    }

    nonisolated private static func readLoginShellPath(timeout: TimeInterval) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        // Written to a file, not a pipe: whatever the startup files leave running in the background
        // (prompt daemons) can keep a pipe open long after the shell has exited.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("inlay-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-l", "-i", "-c", "printf '%s' \"$PATH\" > \"$1\"", "inlay", file.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return nil }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            kill(p.processIdentifier, SIGKILL)
            return nil
        }
        guard let value = try? String(contentsOf: file, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    // MARK: - Helpers

    /// A path ending in `<Something>.app/Contents/Helpers/inlay`: what install links to.
    static func pointsIntoInlayBundle(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count >= 4 else { return false }
        let tail = parts.suffix(4)
        let i = tail.startIndex
        return tail[i].hasSuffix(".app") && tail[i + 1] == "Contents" && tail[i + 2] == "Helpers"
            && tail[i + 3].lowercased() == toolName
    }

    private static func symlinkTarget(_ url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    /// Exists, without following a final symlink.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func standardized(_ target: String, relativeTo directory: URL) -> String {
        let abs = target.hasPrefix("/") ? URL(fileURLWithPath: target) : directory.appendingPathComponent(target)
        return abs.standardizedFileURL.path
    }
}
