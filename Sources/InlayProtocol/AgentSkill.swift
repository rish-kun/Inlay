// The agent skill as it's installed into an agent's skills folder (`<skills>/inlay/`): a short
// SKILL.md that points at the CLI's own reference, and the long guide beside it as reference.md.
// Shared by `inlay describe --skill --install` and the app, which keeps the skill installed for the
// agents it finds, so both write the same bytes and follow the same rule about the user's own files.
// Foundation-free, for the CLI.

public enum AgentSkill {
    /// The two files in Inlay.app/Contents/Resources (scripts/build-app.sh copies them there).
    public static let skillResource = "inlay-skill-small.md"
    /// The long guide; `inlay describe --skill` prints it as it is.
    public static let referenceResource = "inlay-skill.md"

    public static let folderName = "inlay"
    public static let skillFile = "SKILL.md"
    public static let referenceFile = "reference.md"

    /// Marks a file Inlay wrote. Only marked files (and ones that don't exist yet) are replaced, so a
    /// SKILL.md the user rewrote, or deliberately edited after deleting this line, is never lost.
    public static let marker = "<!-- Installed by Inlay, which keeps this file up to date. Delete this line to keep your own edits. -->"

    /// SKILL.md as installed. The marker goes after the front matter: agents only read a skill whose
    /// first line opens it.
    public static func installedSkill(_ source: String) -> String {
        let (front, body) = split(source)
        return front.isEmpty ? marker + "\n" + body : front + marker + "\n" + body
    }

    /// reference.md as installed: the guide without its front matter, so agents that scan a skill
    /// folder don't take it for a second skill named inlay.
    public static func installedReference(_ source: String) -> String {
        marker + "\n\n" + String(split(source).body.drop { $0 == "\n" })
    }

    /// Whether Inlay may replace an existing file with its own copy: it carries the marker, or it's
    /// the long guide that earlier versions of `describe --skill --install` wrote as SKILL.md
    /// before there was a marker.
    public static func isReplaceable(_ existing: String) -> Bool {
        existing.contains(marker) || (existing.hasPrefix("---\nname: inlay\n") && existing.contains("\n# Inlay CLI\n"))
    }

    /// What's at an installed file's path before Inlay writes it.
    public enum Existing: Equatable, Sendable {
        /// Nothing there: Inlay may write it.
        case absent
        /// Something is there but couldn't be read (permissions, a folder, an I/O error), so it
        /// can't be told apart from the user's own file.
        case unreadable
        /// The file's bytes, in whatever encoding it has.
        case bytes([UInt8])
    }

    /// Whether Inlay may write over what's at the path: nothing there, or a readable file that
    /// `isReplaceable` says is Inlay's. A file in another encoding (UTF-16, say) decodes without
    /// the marker, so it's kept, as is one that can't be read at all.
    public static func mayWrite(over existing: Existing) -> Bool {
        switch existing {
        case .absent: true
        case .unreadable: false
        case .bytes(let b): isReplaceable(String(decoding: b, as: UTF8.self))
        }
    }

    /// The YAML front matter (both `---` lines and the newline after the second) and the rest. No
    /// front matter: an empty first part.
    static func split(_ text: String) -> (front: String, body: String) {
        guard text.hasPrefix("---\n") else { return ("", text) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let close = lines.dropFirst().firstIndex(of: "---") else { return ("", text) }
        let front = lines[...close].joined(separator: "\n") + "\n"
        return (front, lines[(close + 1)...].joined(separator: "\n"))
    }
}
