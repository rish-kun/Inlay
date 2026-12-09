import Testing
@testable import InlayProtocol

private func isKebab(_ s: String) -> Bool {
    !s.isEmpty && s.first != "-" && s.last != "-" && s.allSatisfy { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-" }
}

/// Splits an example into words, keeping "quoted strings" together.
private func words(_ example: String) -> [String] {
    var out: [String] = [], cur = "", quoted = false
    for ch in example {
        if ch == "\"" { quoted.toggle(); continue }
        if ch == " " && !quoted { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
        cur.append(ch)
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

@Test func commandNamesAreUniqueAndWellFormed() {
    var seen = Set<String>()
    for c in Commands.all {
        #expect(seen.insert(c.wire).inserted, "duplicate command \(c.name)")
        #expect(c.words.allSatisfy(isKebab), "\(c.name)")
        #expect(!c.summary.isEmpty && !c.examples.isEmpty, "\(c.name) needs a summary and an example")
        #expect(Commands.command(named: c.name)?.wire == c.wire)
        #expect(Commands.command(named: c.wire)?.name == c.name)
        #expect(Commands.nouns.contains { $0.name == c.noun }, "\(c.noun) missing from nouns")
    }
    #expect(Set(Commands.nouns.map(\.name)) == Set(Commands.all.map(\.noun)))
    // A noun is either a command or a group of commands, never both.
    for c in Commands.all where c.words.count == 1 {
        #expect(!Commands.all.contains { $0.words.count > 1 && $0.noun == c.name }, "\(c.name)")
    }
}

/// Every arg has a valid type, its default and bounds fit, and groups, requires and scopes name real things.
private func checkArg(_ a: Arg, in where_: String, scopeValues: [String]?) {
    let label = "\(where_) \(a.name)"
    #expect(isKebab(a.name), "\(label)")
    #expect(!a.summary.isEmpty, "\(label)")
    #expect((a.type == .enum) == !a.values.isEmpty, "\(label): enum values")
    #expect(Set(a.values).count == a.values.count, "\(label): duplicate enum values")
    if let lo = a.min, let hi = a.max { #expect(lo <= hi, "\(label)") }
    if a.min != nil || a.max != nil {
        #expect([.int, .number, .duration, .percent].contains(a.type), "\(label): bounds on a non-numeric type")
    }
    if let lo = a.minCount, let hi = a.maxCount { #expect(lo <= hi, "\(label)") }
    if a.minCount != nil || a.maxCount != nil { #expect(a.list || a.type == .points, "\(label): counts on a single value") }
    if a.valueOptional { #expect(a.kind == .flag && a.type != .bool, "\(label)") }
    if a.acceptsStdin { #expect(a.type == .path || a.type == .string, "\(label)") }
    #expect(!(a.defaultValue != nil && a.defaultFrom != nil), "\(label): default and default_from")
    #expect(!(a.required && a.defaultValue != nil && a.type != .bool), "\(label): required with a default")
    if let d = a.defaultValue {
        switch a.type {
        case .bool: #expect(d.bool != nil, "\(label)")
        case .enum: #expect(d.string.map(a.values.contains) == true, "\(label): default not in values")
        case .int, .number, .duration, .percent:
            if let s = d.string {
                #expect(a.keywords.contains(s), "\(label): default keyword")
            } else if let n = d.double {
                if a.type == .int { #expect(d.int != nil, "\(label)") }
                if let lo = a.min { #expect(n >= lo, "\(label): default below min") }
                if let hi = a.max { #expect(n <= hi, "\(label): default above max") }
            } else {
                Issue.record("\(label): default type")
            }
        default: #expect(d.string != nil, "\(label)")
        }
    }
    if let scope = a.scope {
        #expect(!scope.isEmpty, "\(label)")
        if let scopeValues { #expect(Set(scope).isSubset(of: scopeValues), "\(label): scope \(scope)") }
    }
}

@Test func argsAreConsistent() {
    for c in Commands.all {
        let names = c.args.map(\.name)
        #expect(Set(names).count == names.count, "\(c.name): duplicate args")
        // Positionals: required ones first, a list only last.
        let pos = c.positionals
        var sawOptional = false
        for (i, p) in pos.enumerated() {
            if p.required { #expect(!sawOptional, "\(c.name): required \(p.name) after an optional positional") } else { sawOptional = true }
            if p.list { #expect(i == pos.count - 1 || pos[(i + 1)...].allSatisfy { !$0.required }, "\(c.name): list \(p.name)") }
            #expect(!p.valueOptional && !p.clientOnly, "\(c.name) \(p.name)")
        }
        // Scopes name values of the scoping positional (or annotation types where the app checks them).
        var scopeValues: [String]? = Commands.annotationTypes
        if let s = c.scopedBy {
            let scoping = c.arg(s)
            #expect(scoping?.kind == .positional && scoping?.type == .enum, "\(c.name): scopedBy")
            scopeValues = scoping?.values
        }
        for a in c.args { checkArg(a, in: c.name, scopeValues: scopeValues) }
        for a in c.args { for r in a.requires { #expect(names.contains(r), "\(c.name) \(a.name) requires \(r)") } }
        for g in c.groups {
            #expect(g.names.count >= 1 && Set(g.names).isSubset(of: names), "\(c.name): group \(g.names)")
            if let scope = g.scope, let scopeValues { #expect(Set(scope).isSubset(of: scopeValues), "\(c.name): group scope") }
        }
        // Commands that edit a document take --export; others don't.
        #expect((c.arg("export") != nil) == c.edits, "\(c.name): export")
        // Global flags: a command's own flag shadows one only for `--text` (doc add/update's text).
        for g in Commands.globalFlags where names.contains(g.name) {
            #expect(g.name == "text" && c.name.hasPrefix("doc "), "\(c.name) shadows --\(g.name)")
        }
        #expect(c.timeoutSeconds > 0 && c.timeoutSeconds <= WireLimits.longTimeoutSeconds)
    }
    for a in Commands.globalFlags { checkArg(a, in: "global", scopeValues: nil); #expect(a.clientOnly) }
    let keys = Commands.settingKeys
    #expect(Set(keys).count == keys.count)
    for a in Commands.settings {
        checkArg(a, in: "settings", scopeValues: nil)
        #expect(a.defaultValue != nil, "setting \(a.name) needs a default")
        #expect(!a.list && a.scope == nil)
    }
    #expect(!keys.contains("allow-command-line"))
}

@Test func controlLaneAndGateMatchTheSpec() {
    let control = Set(Commands.all.filter { $0.lane == .control }.map(\.wire))
    #expect(control == ["status", "cancel", "describe", "app.launch", "app.settings"])
    let ungated = Set(Commands.all.filter { !$0.gated && $0.needsApp }.map(\.wire))
    #expect(ungated == ["status", "app.launch"])
    #expect(Commands.command(named: "status")?.launchesApp == false)
    for c in Commands.all where c.handler == .client { #expect(!c.gated) }
}

@Test func examplesReferenceRealArgs() {
    let global = Dictionary(uniqueKeysWithValues: Commands.globalFlags.map { ($0.name, $0) })
    for c in Commands.all {
        for example in c.examples {
            var w = words(example)
            #expect(w.first == "inlay", "\(example)")
            w.removeFirst()
            #expect(Array(w.prefix(c.words.count)) == c.words, "\(example) doesn't start with \(c.name)")
            w.removeFirst(min(c.words.count, w.count))
            var positionals: [String] = []
            var i = 0
            while i < w.count {
                let word = w[i]
                if word == "<" { break }   // shell redirection
                if word.hasPrefix("--") {
                    var name = String(word.dropFirst(2))
                    var arg = c.arg(name).flatMap { $0.kind == .flag ? $0 : nil } ?? global[name]
                    if arg == nil, name.hasPrefix("no-") {
                        name = String(name.dropFirst(3))
                        arg = (c.arg(name) ?? global[name]).flatMap { $0.type == .bool ? $0 : nil }
                    }
                    guard let arg else { Issue.record("\(example): unknown flag \(word)"); break }
                    if let scope = arg.scope, let s = c.scopedBy, let pi = c.positionals.firstIndex(where: { $0.name == s }),
                       pi < positionals.count {
                        #expect(scope.contains(positionals[pi]), "\(example): --\(name) doesn't apply to \(positionals[pi])")
                    }
                    if arg.type != .bool { i += 1 }   // takes a value (all valueOptional flags in examples have one)
                } else {
                    positionals.append(word)
                }
                i += 1
            }
            let pos = c.positionals
            let maxPositionals = pos.last?.list == true ? Int.max : pos.count
            #expect(positionals.count >= pos.filter(\.required).count && positionals.count <= maxPositionals,
                    "\(example): \(positionals.count) positionals")
            for (p, v) in zip(pos, positionals) where p.type == .enum && !p.list {
                #expect(p.values.contains(v), "\(example): \(v) isn't a \(p.name)")
            }
        }
    }
}

@Test func schemaHashIsStableAndDescribeJSONParses() throws {
    #expect(Commands.schemaHash.count == 16)
    #expect(Commands.schemaHash == SchemaHash.hex(SchemaHash.fnv1a64(Commands.schemaJSON.serialized(sortedKeys: true))))
    #expect(SchemaHash.hex(SchemaHash.fnv1a64("")) == "cbf29ce484222325")
    let text = Commands.schemaJSON.serialized(pretty: true)
    #expect(try JSON.parse(text) == Commands.schemaJSON)
    let add = try #require(Commands.command(named: "doc add"))
    #expect(add.json["wire"] == "doc.add")
    #expect(add.json["mutates"] == true)
    #expect(add.arg("kind")?.json["for"] == ["arrow"])
    #expect(add.arg("source-scale")?.wireName == "source_scale")
}
