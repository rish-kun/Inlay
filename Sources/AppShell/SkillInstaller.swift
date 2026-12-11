import Foundation
import InlayProtocol
import os

/// Keeps the agent skill installed for the coding agents on this Mac: `<skills>/inlay/SKILL.md` (the
/// short skill) and `reference.md` (the long guide), the same files `inlay describe --skill --install`
/// writes. An installed app (in /Applications or ~/Applications) refreshes them at every launch, so a
/// new or updated Inlay.app brings its own copy; any copy does when the user installs the command-line tool.
///
/// Only agents that are set up get it: Claude Code when `~/.claude` exists, Codex when `~/.codex`
/// does. Their folders are never created. A file is written only when its text differs, and only if
/// Inlay wrote it before (it carries `AgentSkill.marker`) or it isn't there; a skill the user
/// replaced with their own stays as it is.
struct SkillInstaller: Sendable {
    struct Agent: Sendable, Equatable {
        /// For Settings: "Claude Code".
        let name: String
        /// The agent's own folder in the home folder; the agent counts as set up when it exists.
        let configFolder: String
    }

    static let agents = [Agent(name: "Claude Code", configFolder: ".claude"), Agent(name: "Codex", configFolder: ".codex")]

    /// The short skill and the long guide, as shipped; nil outside a built bundle (tests, `swift run`),
    /// where there's nothing to install.
    let skill: String?
    let reference: String?
    let home: URL

    init(resources: URL? = Bundle.main.resourceURL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        func read(_ name: String) -> String? {
            resources.flatMap { try? String(contentsOf: $0.appendingPathComponent(name), encoding: .utf8) }
        }
        self.init(skill: read(AgentSkill.skillResource), reference: read(AgentSkill.referenceResource), home: home)
    }

    init(skill: String?, reference: String?, home: URL) {
        self.skill = skill
        self.reference = reference
        self.home = home
    }

    var hasSkill: Bool { skill != nil && reference != nil }

    func isSetUp(_ agent: Agent) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: home.appendingPathComponent(agent.configFolder).path, isDirectory: &isDir)
            && isDir.boolValue
    }

    /// The agents on this Mac that get the skill.
    var setUpAgents: [Agent] { Self.agents.filter(isSetUp) }

    /// `~/.claude/skills/inlay`.
    func folder(for agent: Agent) -> URL {
        home.appendingPathComponent(agent.configFolder).appendingPathComponent("skills")
            .appendingPathComponent(AgentSkill.folderName, isDirectory: true)
    }

    enum Outcome: Equatable {
        /// At least one file was written.
        case installed
        /// Both files already said the same.
        case unchanged
        /// A file there isn't Inlay's; nothing was written.
        case keptUsersOwn
    }

    /// Writes both files into `folder` (creating it), each only if its text differs.
    @discardableResult
    func install(into folder: URL) throws -> Outcome {
        guard let skill, let reference else { return .unchanged }
        let files = [(folder.appendingPathComponent(AgentSkill.skillFile), AgentSkill.installedSkill(skill)),
                     (folder.appendingPathComponent(AgentSkill.referenceFile), AgentSkill.installedReference(reference))]
        let existing = files.map { Self.existing($0.0) }
        // All or nothing: the short skill points at reference.md, so one without the other is no use.
        // A file that's there but can't be read or decoded can't be shown to be Inlay's: it's kept.
        if existing.contains(where: { !AgentSkill.mayWrite(over: $0) }) { return .keptUsersOwn }
        var wrote = false
        for ((url, text), old) in zip(files, existing) where old != .bytes(Array(text.utf8)) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
            wrote = true
        }
        return wrote ? .installed : .unchanged
    }

    /// What's at `url`: nothing (it, or a folder above it, doesn't exist), something that can't be
    /// read, or its bytes. A missing file and an unreadable one are never confused.
    static func existing(_ url: URL) -> AgentSkill.Existing {
        var st = stat()
        if lstat(url.path, &st) != 0 { return errno == ENOENT || errno == ENOTDIR ? .absent : .unreadable }
        guard st.st_mode & S_IFMT != S_IFDIR, let data = try? Data(contentsOf: url) else { return .unreadable }
        return .bytes(Array(data))
    }

    /// Whether the app at `bundle` is an installed copy: in /Applications or ~/Applications (or a
    /// folder inside either). Only an installed app refreshes the skill by itself at launch, so a
    /// build run from a build folder (perf checks, development) never writes into agents' folders.
    /// Installing the command-line tool and `inlay describe --skill --install` stay explicit.
    static func isInstalledApp(_ bundle: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = bundle.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasSuffix(".app") else { return false }
        let roots = ["/Applications", home.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent("Applications").path]
        return roots.contains { path.hasPrefix($0 + "/") }
    }

    /// Installs or refreshes the skill for every agent that's set up. Failures are logged, never shown:
    /// this runs unasked, at launch.
    @discardableResult
    func refresh() -> [(agent: Agent, outcome: Outcome)] {
        guard hasSkill else { return [] }
        var done: [(agent: Agent, outcome: Outcome)] = []
        for agent in setUpAgents {
            do {
                done.append((agent, try install(into: folder(for: agent))))
            } catch {
                Self.log.error("agent skill for \(agent.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return done
    }

    /// `refresh()` off the main thread, so it never holds up launch or a click.
    func refreshInBackground() {
        guard hasSkill else { return }
        DispatchQueue.global(qos: .utility).async { [self] in refresh() }
    }

    /// For Settings: "Claude Code and Codex".
    static func names(_ agents: [Agent]) -> String {
        let names = agents.map(\.name)
        return names.count <= 2 ? names.joined(separator: " and ")
            : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    private static let log = Logger(subsystem: "dev.snapline.Snapline", category: "cli")
}
