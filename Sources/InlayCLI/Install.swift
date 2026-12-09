// `inlay install` / `inlay uninstall` (spec §6): a symlink `~/.local/bin/inlay` → this binary in
// the bundle, no sudo. The in-app "Install Command-Line Tool…" button runs `inlay install` too, then
// turns on Allow command-line control itself (the CLI never can). Also `describe --skill [--install]`.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

enum Install {
    static let linkName = "inlay"

    /// Whether a link target is an `inlay` we'd have installed: the one in an app bundle, or a
    /// development build of the `InlayCLI` product.
    static func isInlayTarget(_ target: String) -> Bool {
        (target.hasSuffix("/Contents/Helpers/inlay") && target.contains(".app/")) || target.hasSuffix("/InlayCLI")
    }

    static func install(dir: String) throws(ClientError) -> JSON {
        guard let target = IO.executablePath() else { throw ClientError(.ioError, "Couldn't find this program's own path.") }
        if let e = IO.makeDirectories(dir) {
            throw ClientError(.ioError, "Couldn't create \(dir): \(IO.errorText(e)).", hint: "inlay install --dir DIR")
        }
        let link = dir + "/" + linkName
        if let mode = IO.lstatMode(link) {
            guard mode == S_IFLNK, let current = IO.readLink(link), isInlayTarget(current) || current == target else {
                throw ClientError(.invalidState, "\(link) already exists and isn't a link to Inlay; left it alone.",
                                  hint: "Remove it, or: inlay install --dir DIR")
            }
            if current != target, unlink(link) != 0 {
                throw ClientError(.ioError, "Couldn't replace \(link): \(IO.errorText()).")
            }
        }
        if IO.readLink(link) != target, symlink(target, link) != 0 {
            throw ClientError(.ioError, "Couldn't create \(link): \(IO.errorText()).")
        }
        let home = IO.env("HOME") ?? ""
        let onPath = (IO.env("PATH") ?? "").split(separator: ":").contains {
            Paths.absolute(String($0), cwd: "/", home: home) == Paths.absolute(dir, cwd: "/", home: home)
        }
        var shown = dir
        if !home.isEmpty, dir.hasPrefix(home + "/") { shown = "$HOME" + dir.dropFirst(home.count) }
        return ["path": .string(link), "target": .string(target), "on_path": .bool(onPath),
                "path_line": .string("export PATH=\"\(shown):$PATH\"")]
    }

    static func uninstall(dir: String) throws(ClientError) -> JSON {
        let link = dir + "/" + linkName
        guard let mode = IO.lstatMode(link) else { return ["removed": false, "path": .string(link)] }
        guard mode == S_IFLNK, let current = IO.readLink(link), isInlayTarget(current) || current == IO.executablePath() else {
            throw ClientError(.invalidState, "\(link) isn't a link into an Inlay bundle; left it alone.")
        }
        guard unlink(link) == 0 else { throw ClientError(.ioError, "Couldn't remove \(link): \(IO.errorText()).") }
        return ["removed": true, "path": .string(link)]
    }

    // MARK: - Skill file

    /// `../Resources/inlay-skill.md` next to this binary's real path (spec §5).
    static func skillPath() -> String? {
        guard let exe = IO.executablePath() else { return nil }
        return Paths.absolute(IO.dirname(exe) + "/../Resources/inlay-skill.md", cwd: "/", home: nil)
    }

    static func readSkill() throws(ClientError) -> [UInt8] {
        guard let path = skillPath(), let bytes = IO.readFile(path) else {
            throw ClientError(.notFound, "The skill file isn't next to this inlay (\(skillPath() ?? "?")).",
                              hint: "Run the inlay inside Inlay.app, or read docs/agents/inlay-skill.md in the repository")
        }
        return bytes
    }

    /// Writes the skill into `<dir>/inlay/SKILL.md`, where dir defaults to the agent's skills folder.
    static func installSkill(agent: String, dir: String?, home: String?) throws(ClientError) -> JSON {
        let bytes = try readSkill()
        guard let base = dir ?? home.map({ $0 + (agent == "codex" ? "/.codex/skills" : "/.claude/skills") }) else {
            throw ClientError(.usage, "HOME isn't set; give --dir.")
        }
        let folder = base + "/inlay"
        if let e = IO.makeDirectories(folder) { throw ClientError(.ioError, "Couldn't create \(folder): \(IO.errorText(e)).") }
        let path = folder + "/SKILL.md"
        if let e = IO.writeFile(path, bytes) { throw ClientError(.ioError, "Couldn't write \(path): \(IO.errorText(e)).") }
        return ["path": .string(path), "agent": .string(agent), "installed": true]
    }
}
