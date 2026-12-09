import Foundation
import Testing
@testable import InlayProtocol

@Test func describeDocumentHasTheSpecShape() throws {
    let doc = Describe.document()
    #expect(try JSON.parse(doc.serialized(pretty: true)) == doc)
    for key in ["name", "version", "protocol", "schema_hash", "conventions", "exit_codes", "error_codes", "global_flags", "commands",
                "settings", "types"] {
        #expect(doc[key] != nil, "missing \(key)")
    }
    #expect(doc["schema_hash"]?.string == Commands.schemaHash)
    #expect(doc["exit_codes"]?["124"] == "timeout" && doc["error_codes"]?["not_found"] == 6)
    #expect(doc["conventions"]?["colors"]?["palette"]?.array?.count == 8)
    #expect(doc["conventions"]?["quiet"]?.string?.contains("--show") == true)
    #expect(doc["conventions"]?["workflow"]?.string?.contains("displays list") == true)
    #expect(doc["types"]?["annotation"]?["properties"]?["from"] != nil)
    let commands = try #require(doc["commands"]?.array)
    #expect(commands.count == Commands.all.count)
    for c in commands {
        for key in ["name", "wire", "summary", "positionals", "flags", "result", "mutates", "needs_app", "interactive", "examples"] {
            #expect(c[key] != nil, "\(c["name"]?.string ?? "?") lacks \(key)")
        }
    }
    let displays = try #require(commands.first { $0["name"] == "displays list" })
    #expect(displays["result"]?["coordinates"] != nil && displays["result"]?["count"] != nil)
    #expect(doc["settings"]?.array?.contains { $0["name"] == "notify-on-command-line-capture" && $0["default"] == false } == true)
}

@Test func helpAndMarkdownCoverEveryCommand() {
    #expect(Help.top().contains("displays"))
    for (noun, _) in Commands.nouns { #expect(!Help.noun(noun).isEmpty) }
    for c in Commands.all {
        let help = Help.command(c, scope: nil)
        for f in c.flags { #expect(help.contains("--\(f.name)") || help.contains("--[no-]\(f.name)"), "\(c.name) --help lacks --\(f.name)") }
        #expect(Describe.markdown(only: c).contains(c.examples[0]))
    }
    // Scoped help shows only what the type takes.
    let add = Commands.command(named: "doc add")!
    let arrow = Help.command(add, scope: "arrow")
    #expect(arrow.contains("--kind") && !arrow.contains("--fill"))
    #expect(Describe.markdown().contains("## doc"))
}

/// The checked-in copy (`make cli-docs`) must match the table, so schema changes show up in review.
@Test func checkedInCommandsJSONMatches() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let file = repo.appendingPathComponent("docs/agents/inlay-commands.json")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }   // not generated yet (WP4)
    #expect(try JSON.parse(text) == Describe.document(), "docs/agents/inlay-commands.json is stale: run make cli-docs")
}

/// The schema hash is computed without building the sorted string; it must hash the same bytes.
@Test func canonicalHashMatchesSortedSerialization() {
    let tricky: JSON = ["b": ["q\"uote", "back\\slash", "nl\n", "ls\u{2028}", "▸ é 😀", 1.5, -0.0, 1e21, true, .null],
                        "a": ["z": 1, "y": [:], "x": []], "ab": "", "A": "upper"]
    var h = CanonicalHash()
    h.add(tricky)
    #expect(h.value == SchemaHash.fnv1a64(tricky.serialized(sortedKeys: true)))
}
