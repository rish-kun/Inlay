import Testing
@testable import InlayProtocol

private let ctx = ValidationContext(cwd: "/work", home: "/Users/u")

private func run(_ line: [String]) throws -> Invocation {
    let (_, outcome) = ArgParser.parse(line, context: ctx)
    switch outcome {
    case .success(.run(let inv)): return inv
    case .success(let other): Issue.record("\(line): \(other)"); throw ArgError("not a run")
    case .failure(let e): Issue.record("\(line): \(e.info.message)"); throw e
    }
}

private func failure(_ line: [String]) -> ErrorInfo? {
    if case .failure(let e) = ArgParser.parse(line, context: ctx).outcome { return e.info }
    return nil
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

@Test func argvBecomesRequests() throws {
    let window = try run(["capture", "window", "--app", "Safari"])
    let r = window.request(id: "r1")
    #expect(r.cmd == "capture.window" && r.args == ["app": "Safari"] && r.timeoutMs == 30_000)

    let arrow = try run(["doc", "add", "d1", "arrow", "--from", "40,60", "--to=300,180", "--kind", "curved", "--color", "Red"])
    #expect(arrow.request(id: "x").args == ["doc": "d1", "type": "arrow", "from": [40, 60], "to": [300, 180], "kind": "curved", "color": "red"])

    let backdrop = try run(["doc", "backdrop", "last", "--gradient", "#a1c4fd,#C2E9FB", "--gradient-kind", "vertical", "--padding", "64",
                            "--aspect", "16:9", "--no-balance"])
    #expect(backdrop.args == ["doc": "last", "gradient": ["#A1C4FD", "#C2E9FB"], "gradient_kind": "vertical", "padding": 64,
                              "aspect": "16:9", "balance": false])

    // Screens first, then a region between two points on one of them.
    let area = try run(["capture", "area", "--display", "main", "--from", "640,400", "--to", "0,0", "--no-history"])
    #expect(area.args == ["display": "main", "from": [640, 400], "to": [0, 0], "history": false])
    #expect(try run(["capture", "area", "--display", "2", "--rect", "0,0,10,10"]).args["display"] == 2)

    // Lists, percent, settings typed by key, list positionals.
    #expect(try run(["capture", "fullscreen", "--then", "copy", "--then", "save,pin"]).args["then"] == ["copy", "save", "pin"])
    #expect(try run(["doc", "resize", "d2", "--scale", "50%"]).args["scale"] == 50)
    #expect(try run(["settings", "set", "capture-sound", "true"]).args["value"] == true)
    #expect(try run(["settings", "set", "window-padding", "24"]).args["value"] == 24)
    #expect(try run(["settings", "set", "notify-on-command-line-capture", "yes"]).args["value"] == true)
    #expect(try run(["doc", "delete", "d1", "a3", "a4"]).args["annotation"] == ["a3", "a4"])
    #expect(try run(["doc", "move", "d1", "a2", "--by", "-10,4"]).args["by"] == [-10, 4])
    #expect(try run(["doc", "undo", "d1", "--export"]).args["export"] == true)
    #expect(try run(["doc", "undo", "d1", "--export", "out.png"]).args["export"] == "/work/out.png")
}

@Test func theTextFlagClash() throws {
    // doc add/update's own --text is the annotation's text; elsewhere --text is the output mode.
    let add = try run(["doc", "add", "d1", "text", "--at", "5,6", "--text", "Click\\nhere"])
    #expect(add.args["text"] == "Click\nhere")
    #expect(add.options.output == .json)
    #expect(try run(["status", "--text"]).options.output == .text)
    #expect(try run(["--text", "doc", "list"]).options.output == .text)
    let update = try run(["doc", "update", "d1", "a2", "--text", "new"])
    #expect(update.args["text"] == "new" && update.options.output == .json)
}

@Test func pathsAreAbsoluteAndStdinIsMarked() throws {
    #expect(try run(["open", "./shots/../a.png"]).args["file"] == "/work/a.png")
    #expect(try run(["doc", "export", "d1", "--out", "~/x.png"]).args["out"] == "/Users/u/x.png")
    let stdin = try run(["open", "-"])
    #expect(stdin.stdinArg == "file" && stdin.args["file"] == "-")
    #expect(try run(["doc", "add", "d1", "text", "--at", "1,1", "--text", "-"]).stdinArg == "text")
    #expect(failure(["doc", "export", "d1", "--out", "-"])?.code == .usage)
}

@Test func timeoutsFollowTheCommand() throws {
    #expect(try run(["capture", "area", "--interactive"]).timeoutSeconds == 300)
    #expect(try run(["capture", "area", "--rect", "0,0,10,10", "--delay", "2"]).timeoutSeconds == 300)
    #expect(try run(["capture", "area", "--rect", "0,0,10,10", "--delay", "0"]).timeoutSeconds == 30)
    #expect(try run(["capture", "scroll", "--rect", "0,0,10,10"]).timeoutSeconds == 300)
    let fixed = try run(["doc", "list", "--timeout", "5"])
    #expect(fixed.timeoutSeconds == 5 && fixed.request(id: "a").timeoutMs == 5000)
}

@Test func usageErrorsExitTwo() {
    let cases: [([String], String)] = [
        (["doc", "add", "d1", "arrow", "--from", "1,2", "--to", "3,4", "--frm", "1,2"], "Did you mean --from"),
        (["doc", "add", "d1", "rect", "--rect", "1,2,3,4", "--kind", "curved"], "doesn't apply to rect"),
        (["doc", "add", "d1", "arrow", "--from", "1,2", "--to", "3,4", "--kind", "bent"], "must be one of"),
        (["doc", "add", "d1", "arrow", "--from", "1,2"], "needs --from and --to"),
        (["doc", "add", "d1", "rect", "--rect", "1,2,0,4"], "positive width"),
        (["doc", "add", "d1", "counter", "--at", "1,2", "--size", "9"], "at most 7"),
        (["doc", "add", "d1", "counter", "--at", "1,x"], "must be x,y"),
        (["doc", "add", "x1", "counter", "--at", "1,2"], "document id"),
        (["doc", "add", "d1", "rect", "--rect", "1,2,3,4", "--color", "chartreuse"], "palette name"),
        (["capture", "area"], "needs one of --rect, --from or --interactive"),
        (["capture", "area", "--from", "0,0"], "--from needs --to"),
        (["capture", "area", "--rect", "0,0,5,5", "--from", "0,0", "--to", "1,1"], "Give only one of"),
        (["capture", "area", "--interactive", "--display", "1"], "can't be combined"),
        (["capture", "window", "--window-id", "3", "--app", "Safari"], "can't be combined"),
        (["capture", "window"], "needs at least one of"),
        (["capture", "fullscreen", "--display", "left"], "or main or mouse"),
        (["history", "clear"], "needs --yes"),
        (["doc", "reorder", "d1", "a1", "front", "--index", "2"], "Give only one of"),
        (["doc", "list", "extra"], "Unexpected argument"),
        (["doc", "list", "-x"], "flags are long"),
        (["doc"], "needs one of"),
        (["--app", "x", "capture", "window"], "isn't a global flag"),
        (["status", "--json", "--text"], "can't be combined"),
        (["settings", "set", "window-padding", "wide"], "whole number"),
        (["describe", "--dir", "/tmp"], "--dir needs --install"),
    ]
    for (line, fragment) in cases {
        guard let e = failure(line) else { Issue.record("\(line) parsed"); continue }
        #expect(e.code.exitCode == 2, "\(line)")
        #expect(e.message.contains(fragment), "\(line): \(e.message)")
        #expect(e.hint?.hasPrefix("inlay ") == true, "\(line): hint")
    }
    #expect(failure(["capturee", "area"])?.code == .unknownCommand)
    #expect(failure(["doc", "ad", "d1"])?.message.contains("Did you mean doc add") == true)
}

@Test func helpAndVersion() {
    func outcome(_ l: [String]) -> ParseOutcome? { try? ArgParser.parse(l, context: ctx).outcome.get() }
    guard case .help(.top)? = outcome([]) else { Issue.record("no args"); return }
    guard case .version? = outcome(["--version"]) else { Issue.record("--version"); return }
    guard case .help(.noun("doc"))? = outcome(["doc", "--help"]) else { Issue.record("doc --help"); return }
    guard case .help(.command("doc add", scope: "arrow"))? = outcome(["doc", "add", "arrow", "-h"]) else { Issue.record("scoped"); return }
    guard case .help(.command("capture area", scope: nil))? = outcome(["help", "capture", "area"]) else { Issue.record("help words"); return }
    // --help wins over otherwise-bad args.
    guard case .help(.command("doc add", scope: nil))? = outcome(["doc", "add", "--bogus", "--help"]) else { Issue.record("bad + help"); return }
}

@Test func everyExampleParses() {
    for c in Commands.all {
        for example in c.examples {
            var w = words(example)
            w.removeFirst()   // inlay
            if let lt = w.firstIndex(of: "<") { w = Array(w[..<lt]) }
            let (_, outcome) = ArgParser.parse(w, context: ctx)
            if case .failure(let e) = outcome { Issue.record("\(example): \(e.info.message)") }
        }
    }
}

@Test func wireArgsAreCheckedLikeArgv() throws {
    let add = try #require(Commands.command(named: "doc.add"))
    // Batch and the app send JSON; command-line forms are accepted too.
    let ok = try Validate.args(["doc": "d1", "type": "arrow", "from": "10,20", "to": [30, 40]], for: add, context: ctx)
    #expect(ok == ["doc": "d1", "type": "arrow", "from": [10, 20], "to": [30, 40]])
    #expect(throws: ArgError.self) { try Validate.args(["doc": "d1", "type": "arrow", "from": [1, 2], "to": [3, 4], "bogus": 1], for: add) }
    #expect(throws: ArgError.self) { try Validate.args(["doc": "d1", "type": "rect", "rect": [0, 0, 1, 1], "kind": "curved"], for: add) }
    let open = try #require(Commands.command(named: "open"))
    #expect(throws: ArgError.self) { try Validate.args(["file": "-"], for: open, context: ctx) }   // no stdin over the wire
    #expect(try Validate.args(["file": "a.png"], for: open, context: ctx)["file"] == "/work/a.png")
    // Defaults the handlers can rely on.
    let filled = Validate.filled(["doc": "d1", "type": "arrow"], for: add)
    #expect(filled["kind"] == "straight" && filled["size"] == 2 && filled["fill"] == nil)
}

@Test func animateAcceptsAFileOrDocumentAndNoZoom() throws {
    let inv = try run(["animate", "--file", "shot.png", "--out", "./clip.gif", "--format", "gif", "--no-zoom"])
    #expect(inv.args == ["file": "/work/shot.png", "out": "/work/clip.gif", "format": "gif", "zoom": false])
    #expect(inv.request(id: "r").timeoutMs == 300_000)
    #expect(try run(["animate", "--doc", "last"]).args == ["doc": "last"])
    #expect(failure(["animate", "--file", "a.png", "--doc", "last"]) != nil)
    #expect(failure(["animate", "--format", "mov"]) != nil)
}
