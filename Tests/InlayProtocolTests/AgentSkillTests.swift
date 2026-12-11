import Foundation
import Testing
@testable import InlayProtocol

/// The repository's skills/inlay/SKILL.md, which the app bundle ships.
private let skillSource: String = {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return (try? String(contentsOf: repo.appendingPathComponent("skills/inlay/SKILL.md"), encoding: .utf8)) ?? ""
}()

@Test func installedFilesKeepFrontMatterFirstAndCarryTheMarker() {
    let skill = AgentSkill.installedSkill("---\nname: inlay\ndescription: x\n---\n\n# Inlay\n")
    #expect(skill == "---\nname: inlay\ndescription: x\n---\n\(AgentSkill.marker)\n\n# Inlay\n")
    #expect(AgentSkill.installedSkill("# No front matter\n") == AgentSkill.marker + "\n# No front matter\n")
    // The guide beside it loses its front matter, so it isn't taken for a second skill.
    let reference = AgentSkill.installedReference("---\nname: inlay\n---\n\n# Inlay CLI\n")
    #expect(reference == AgentSkill.marker + "\n\n# Inlay CLI\n")
}

@Test func onlyInlaysOwnFilesAreReplaceable() {
    #expect(AgentSkill.isReplaceable(AgentSkill.installedSkill(skillSource)))
    // The long guide that `describe --skill --install` used to write as SKILL.md, unmarked.
    #expect(AgentSkill.isReplaceable("---\nname: inlay\ndescription: old\n---\n\n# Inlay CLI\n\nText\n"))
    #expect(!AgentSkill.isReplaceable("---\nname: inlay\n---\n\n# My own notes about inlay\n"))
    #expect(!AgentSkill.isReplaceable(""))
}

/// Every command the short skill shows must parse, so it never teaches an agent a flag that isn't there.
@Test func theShortSkillOnlyUsesRealCommands() throws {
    #expect(skillSource.hasPrefix("---\nname: inlay\ndescription: "))
    #expect(!skillSource.contains("\u{2014}"), "no em dashes")
    var lines: [String] = []
    var inCode = false
    for line in skillSource.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.hasPrefix("```") { inCode.toggle(); continue }
        if inCode { lines.append(String(line.split(separator: "#", maxSplits: 1)[0])); continue }
        // `inlay …` spans in the prose.
        for (i, part) in line.split(separator: "`", omittingEmptySubsequences: false).enumerated() where i % 2 == 1 {
            lines.append(String(part))
        }
    }
    let commands = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("inlay ") && !$0.contains("<") }
    #expect(commands.count >= 10)
    for command in commands {
        let argv = command.split(separator: " ").dropFirst().map(String.init)
        if case .failure(let e) = ArgParser.parse(argv, context: ValidationContext(cwd: "/work", home: "/Users/u")).outcome {
            Issue.record("\(command): \(e.info.message)")
        }
    }
}

// Shared by the app and `describe --skill --install`: only a missing file or a readable one of
// Inlay's is written over; an unreadable one, or one in another encoding, is kept.
@Test func onlyMissingOrInlaysOwnFilesMayBeWrittenOver() {
    #expect(AgentSkill.mayWrite(over: .absent))
    #expect(!AgentSkill.mayWrite(over: .unreadable))
    #expect(AgentSkill.mayWrite(over: .bytes(Array(AgentSkill.installedSkill("---\nname: inlay\n---\n\n# Inlay\n").utf8))))
    #expect(!AgentSkill.mayWrite(over: .bytes(Array("My own notes\n".utf8))))
    // UTF-16 text that says the marker still isn't Inlay's UTF-8 file.
    let utf16 = Array(("---\nname: inlay\n---\n" + AgentSkill.marker + "\n").data(using: .utf16)!)
    #expect(!AgentSkill.mayWrite(over: .bytes(utf16)))
    #expect(!AgentSkill.mayWrite(over: .bytes([])))
}
