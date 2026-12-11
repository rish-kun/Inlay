import Foundation
import InlayProtocol
import Testing
@testable import AppShell

/// The agent skill installer, on a temporary home folder: never the real ~/.claude or ~/.codex.
private struct SkillSandbox {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skill-installer-\(UUID().uuidString)", isDirectory: true)
    var home: URL { root.appendingPathComponent("home", isDirectory: true) }

    init() throws { try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }

    func installer(skill: String = "---\nname: inlay\ndescription: d\n---\n\n# Inlay\n",
                   reference: String = "---\nname: inlay\n---\n\n# Inlay CLI\n") -> SkillInstaller {
        SkillInstaller(skill: skill, reference: reference, home: home)
    }

    func setUp(_ folder: String) throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
    }

    func read(_ path: String) -> String? { try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }
    func modified(_ path: String) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(path).path)[.modificationDate] as? Date
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Test func installWritesTheSkillAndTheGuideBesideIt() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    let folder = s.home.appendingPathComponent("skills/inlay", isDirectory: true)
    #expect(try s.installer().install(into: folder) == .installed)
    let skill = try #require(s.read("skills/inlay/SKILL.md"))
    #expect(skill.hasPrefix("---\nname: inlay\n") && skill.contains(AgentSkill.marker) && skill.hasSuffix("# Inlay\n"))
    #expect(s.read("skills/inlay/reference.md") == AgentSkill.marker + "\n\n# Inlay CLI\n")
}

@Test func refreshOnlyReachesAgentsThatAreSetUp() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    // Neither agent: nothing is created, not even their folders.
    #expect(s.installer().refresh().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: s.home.appendingPathComponent(".claude").path))
    #expect(!FileManager.default.fileExists(atPath: s.home.appendingPathComponent(".codex").path))
    // Codex only.
    try s.setUp(".codex")
    let done = s.installer().refresh()
    #expect(done.map(\.agent.name) == ["Codex"] && done.map(\.outcome) == [.installed])
    #expect(s.read(".codex/skills/inlay/SKILL.md") != nil && s.read(".codex/skills/inlay/reference.md") != nil)
    #expect(!FileManager.default.fileExists(atPath: s.home.appendingPathComponent(".claude").path))
    #expect(SkillInstaller.names(s.installer().setUpAgents) == "Codex")
    try s.setUp(".claude")
    #expect(SkillInstaller.names(s.installer().setUpAgents) == "Claude Code and Codex")
    // Outside a built bundle there's nothing to install.
    #expect(SkillInstaller(resources: s.root, home: s.home).refresh().isEmpty)
}

@Test func refreshLeavesUnchangedFilesAloneAndUpdatesOldCopies() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    try s.setUp(".claude")
    s.installer().refresh()
    let path = ".claude/skills/inlay/SKILL.md"
    let before = try s.modified(path)
    Thread.sleep(forTimeInterval: 0.05)
    #expect(s.installer().refresh().map(\.outcome) == [.unchanged])
    #expect(try s.modified(path) == before)
    // A newer app with a different skill replaces Inlay's copy.
    #expect(s.installer(skill: "---\nname: inlay\n---\n\n# Inlay 2\n").refresh().map(\.outcome) == [.installed])
    #expect(s.read(path)?.hasSuffix("# Inlay 2\n") == true)
}

@Test func aSkillTheUserReplacedIsKept() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    try s.setUp(".claude")
    let folder = s.home.appendingPathComponent(".claude/skills/inlay", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let mine = "---\nname: inlay\ndescription: my own\n---\n\nMy notes.\n"
    try Data(mine.utf8).write(to: folder.appendingPathComponent("SKILL.md"))
    #expect(s.installer().refresh().map(\.outcome) == [.keptUsersOwn])
    #expect(s.read(".claude/skills/inlay/SKILL.md") == mine)
    #expect(s.read(".claude/skills/inlay/reference.md") == nil)
}

// MARK: - Settings ▸ Advanced

@Test @MainActor func advancedPaneKeepsTheSkillWithTheCommandLineTool() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    try s.setUp(".claude")
    // A bundle with the helper and both skill files, as scripts/build-app.sh makes it.
    let bundle = s.root.appendingPathComponent("Inlay.app", isDirectory: true)
    let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
    let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
    try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: helpers.appendingPathComponent("inlay"))
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helpers.appendingPathComponent("inlay").path)
    try Data("---\nname: inlay\n---\n\n# Inlay\n".utf8).write(to: resources.appendingPathComponent(AgentSkill.skillResource))
    try Data("---\nname: inlay\n---\n\n# Inlay CLI\n".utf8).write(to: resources.appendingPathComponent(AgentSkill.referenceResource))

    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    #expect(settings.keepAgentSkill)
    let pane = AdvancedSettingsPane(settings: settings, cliInstaller: CLIInstaller(bundle: bundle, home: s.home), readLoginPath: nil)
    #expect(pane.keepAgentSkill.isOn)
    #expect(pane.agentSkillNote.text == "Installed for Claude Code.")
    // Turned off, Install leaves the skill folders alone.
    pane.keepAgentSkill.performPress()
    #expect(!settings.keepAgentSkill && pane.agentSkillNote.text.hasPrefix("Off"))
    pane.installCLI.performPress()
    #expect(s.read(".claude/skills/inlay/SKILL.md") == nil)
    // On again, Install brings the skill too.
    pane.keepAgentSkill.performPress()
    pane.installCommandLineTool()
    #expect(s.read(".claude/skills/inlay/SKILL.md")?.contains(AgentSkill.marker) == true)
    #expect(s.read(".claude/skills/inlay/reference.md") != nil)
}

// MARK: - Review fixes (round 16)

// A file that's there but can't be read or decoded as UTF-8 can't be shown to be Inlay's: it used
// to count as missing and was replaced.
@Test func aSkillInAnotherEncodingOrUnreadableIsKept() throws {
    let s = try SkillSandbox()
    defer { s.cleanup() }
    let folder = s.home.appendingPathComponent("skills/inlay", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let skillURL = folder.appendingPathComponent("SKILL.md")

    // UTF-16 (with a BOM), even one that mentions the marker.
    let utf16 = try #require(("---\nname: inlay\n---\n" + AgentSkill.marker + "\nMy notes.\n").data(using: .utf16))
    try utf16.write(to: skillURL)
    #expect(SkillInstaller.existing(skillURL) == .bytes(Array(utf16)))
    #expect(try s.installer().install(into: folder) == .keptUsersOwn)
    #expect(try Data(contentsOf: skillURL) == utf16)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("reference.md").path))

    // Unreadable (no permissions).
    try Data("mine".utf8).write(to: skillURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: skillURL.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: skillURL.path) }
    #expect(SkillInstaller.existing(skillURL) == .unreadable)
    #expect(try s.installer().install(into: folder) == .keptUsersOwn)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: skillURL.path)
    #expect(try String(contentsOf: skillURL, encoding: .utf8) == "mine")

    // A folder where the file goes.
    try FileManager.default.removeItem(at: skillURL)
    try FileManager.default.createDirectory(at: skillURL, withIntermediateDirectories: true)
    #expect(SkillInstaller.existing(skillURL) == .unreadable)
    #expect(try s.installer().install(into: folder) == .keptUsersOwn)

    // Missing, or under a missing folder: absent, so it's written.
    try FileManager.default.removeItem(at: skillURL)
    #expect(SkillInstaller.existing(skillURL) == .absent)
    #expect(SkillInstaller.existing(s.home.appendingPathComponent("nope/SKILL.md")) == .absent)
    #expect(try s.installer().install(into: folder) == .installed)
    #expect(s.read("skills/inlay/SKILL.md")?.contains(AgentSkill.marker) == true)
}

// Only an installed copy (in /Applications or ~/Applications) refreshes the skill by itself at
// launch; a release build launched from the build folder (scripts/perf-check.sh) never does.
@Test func onlyAnInstalledAppRefreshesTheSkillAtLaunch() {
    let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    func installed(_ path: String) -> Bool { SkillInstaller.isInstalledApp(URL(fileURLWithPath: path, isDirectory: true), home: home) }
    #expect(installed("/Applications/Inlay.app"))
    #expect(installed("/Applications/Utilities/Inlay.app"))
    #expect(installed("/Users/someone/Applications/Inlay.app"))
    #expect(installed("/Users/someone/Applications/../Applications/Inlay.app"))
    #expect(!installed("/Users/someone/Library/Caches/Snapline-build/Inlay.app"))
    #expect(!installed("/Users/other/Applications/Inlay.app"))
    #expect(!installed("/ApplicationsOld/Inlay.app"))
    #expect(!installed("/Applications"))
    #expect(!installed("/Volumes/disk/Applications/Inlay.app"))
    #expect(!installed("/private/var/folders/x/AppTranslocation/ABC/d/Inlay.app"))
    // The tests' own bundle isn't an installed app either.
    #expect(!SkillInstaller.isInstalledApp(Bundle.main.bundleURL))
}
