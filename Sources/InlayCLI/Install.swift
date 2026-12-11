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

    /// `../Resources/<name>` next to this binary's real path (spec §5): the long guide by default.
    static func skillPath(_ name: String = AgentSkill.referenceResource) -> String? {
        guard let exe = IO.executablePath() else { return nil }
        return Paths.absolute(IO.dirname(exe) + "/../Resources/" + name, cwd: "/", home: nil)
    }

    static func readSkill(_ name: String = AgentSkill.referenceResource) throws(ClientError) -> [UInt8] {
        guard let path = skillPath(name), let bytes = IO.readFile(path) else {
            throw ClientError(.notFound, "The skill file isn't next to this inlay (\(skillPath(name) ?? "?")).",
                              hint: "Run the inlay inside Inlay.app, or read skills/inlay/SKILL.md in the repository")
        }
        return bytes
    }

    /// Writes the short skill into `<dir>/inlay/SKILL.md` and the long guide beside it as
    /// reference.md, where dir defaults to the agent's skills folder. A file there that Inlay didn't
    /// write is left alone, as `install` leaves a link that isn't Inlay's.
    static func installSkill(agent: String, dir: String?, home: String?) throws(ClientError) -> JSON {
        let skill = AgentSkill.installedSkill(String(decoding: try readSkill(AgentSkill.skillResource), as: UTF8.self))
        let reference = AgentSkill.installedReference(String(decoding: try readSkill(), as: UTF8.self))
        guard let base = dir ?? home.map({ $0 + (agent == "codex" ? "/.codex/skills" : "/.claude/skills") }) else {
            throw ClientError(.usage, "HOME isn't set; give --dir.")
        }
        let folder = base + "/" + AgentSkill.folderName
        let files = [(folder + "/" + AgentSkill.skillFile, skill), (folder + "/" + AgentSkill.referenceFile, reference)]
        // Checked before anything is written, so a refusal leaves the folder as it was.
        // A file that's there but can't be read can't be shown to be Inlay's, so it's kept too.
        for (path, _) in files {
            if !AgentSkill.mayWrite(over: existingSkillFile(path)) {
                throw ClientError(.invalidState, "\(path) isn't Inlay's; left it alone.",
                                  hint: "Remove it, or: inlay describe --skill --install \(agent) --dir DIR")
            }
        }
        if let e = IO.makeDirectories(folder) { throw ClientError(.ioError, "Couldn't create \(folder): \(IO.errorText(e)).") }
        for (path, text) in files {
            if let e = IO.writeFile(path, Array(text.utf8)) { throw ClientError(.ioError, "Couldn't write \(path): \(IO.errorText(e)).") }
        }
        return ["path": .string(files[0].0), "reference": .string(files[1].0), "agent": .string(agent), "installed": true]
    }

    /// What's at `path`: nothing (it, or a folder above it, doesn't exist), something unreadable, or its bytes.
    static func existingSkillFile(_ path: String) -> AgentSkill.Existing {
        var st = stat()
        if lstat(path, &st) != 0 { return errno == ENOENT || errno == ENOTDIR ? .absent : .unreadable }
        guard st.st_mode & S_IFMT != S_IFDIR, let bytes = IO.readFile(path) else { return .unreadable }
        return .bytes(bytes)
    }
}
