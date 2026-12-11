// `inlay`: parse → check against the command table → send one request to the running app → print
// the reply (spec §1, §3). Foundation-free, for a ~2 ms start. `describe`, `batch`, `install`,
// `uninstall` and `mcp` run here; every other command is answered by the app.
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

let home = IO.env("HOME")
let context = ValidationContext(cwd: IO.cwd(), home: home)
let (options, outcome) = ArgParser.parse(Array(CommandLine.arguments.dropFirst()), context: context)
var output = Output(options: options)

@MainActor func main() -> Int32 {
    let invocation: Invocation
    switch outcome {
    case .failure(let e): return output.failure(e.info)
    case .success(.version):
        IO.write(1, "inlay \(Commands.version) (protocol \(protocolVersion))\n")
        return 0
    case .success(.help(let topic)):
        IO.write(1, Help.text(topic))
        return 0
    case .success(.run(let inv)): invocation = inv
    }
    do throws(ClientError) {
        switch invocation.command.wire {
        case "describe": return try describe(invocation)
        case "mcp": return MCPStdio.run(socket: socketPath(), home: home)
        case "install", "uninstall":
            let dir = invocation.args["dir"]?.string ?? Paths.absolute("~/.local/bin", cwd: "/", home: home)
            let result = invocation.command.wire == "install" ? try Install.install(dir: dir) : try Install.uninstall(dir: dir)
            return output.success(result, command: invocation.command)
        case "batch":
            guard let input = IO.readAll(0) else { throw ClientError(.ioError, "Couldn't read stdin.") }
            Interrupt.install()
            var batchContext = context
            batchContext.allowStdin = false
            return Batch.run(invocation, input: input, context: batchContext, socket: socketPath())
        default:
            return try remote(invocation)
        }
    } catch {
        return output.failure(error)
    }
}

@MainActor func socketPath() -> String { options.socket ?? WirePaths.socketPath() }

// MARK: - App commands

@MainActor func remote(_ original: Invocation) throws(ClientError) -> Int32 {
    var inv = original
    let command = inv.command
    if let key = inv.stdinArg { inv.args = inv.args.setting(key, try readStdin(for: key, command: command)) }
    Interrupt.install()

    let path = socketPath()
    let connection: Connection
    var launched = false
    if command.launchesApp {
        (connection, launched) = try Launcher.connect(path, launch: options.launch)
    } else {
        switch Launcher.connectOnce(path) {
        case .success(let c): connection = c
        case .failure(.notRunning):
            // status, cancel and app quit never launch; with no app they still answer. With the app
            // running but its control off, status says so and the others fail as `disabled`.
            if Launcher.appRunningWithControlOff(path) {
                guard command.wire == "status" else { throw Launcher.controlOff }
                return output.success(notRunning(command).setting("running", true).setting("cli_enabled", false), command: command)
            }
            return output.success(notRunning(command), command: command)
        case .failure(let other): throw Launcher.error(other, path: path)
        }
    }

    let response = try connection.roundTrip(inv.request(id: "r1"), timeoutSeconds: inv.timeoutSeconds)
    guard var result = response.result else { return output.failure(response.error!) }

    if command.wire == "status", let hash = result["schema_hash"]?.string, hash != Commands.schemaHash {
        Output.warn("this inlay's command table (\(Commands.schemaHash)) differs from the app's (\(hash)); run the inlay inside the running Inlay.app, or reinstall it with: inlay install")
    }
    if command.wire == "app.launch" { result = result.setting("launched", .bool(launched)) }

    if inv.clientFlag("stdout") {
        output.jsonToStderr = true
        guard let file = result["path"]?.string, let bytes = IO.readFile(file) else {
            throw ClientError(.ioError, "There's no image file to stream to stdout.", hint: "Drop --no-file, or give --out PATH")
        }
        IO.write(1, bytes: bytes)
    }
    return output.success(result, command: command)
}

/// What `status`, `cancel` and `app quit` report when the app isn't running.
func notRunning(_ command: Command) -> JSON {
    switch command.wire {
    case "status":
        ["running": false, "cli_version": .string(Commands.version), "protocol": JSON(protocolVersion),
         "schema_hash": .string(Commands.schemaHash)]
    case "cancel": ["cancelled": false, "running": false]
    case "app.quit": ["quitting": false, "running": false]
    default: ["running": false]
    }
}

/// `-`: a path arg gets a temp file holding stdin (in the output directory, swept after 24 h, so
/// the app can keep referring to it, e.g. a backdrop picture); a text arg gets stdin itself.
func readStdin(for key: String, command: Command) throws(ClientError) -> JSON {
    guard let bytes = IO.readAll(0), !bytes.isEmpty else {
        throw ClientError(.usage, "\(key) is - but stdin is empty.", hint: "inlay \(command.name) --help")
    }
    let arg = command.args.first { $0.wireName == key }
    if arg?.type == .string {
        var text = String(decoding: bytes, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return .string(text)
    }
    let dir = WirePaths.outDirectory()
    if let e = IO.makeDirectories(dir, mode: 0o700) { throw ClientError(.ioError, "Couldn't create \(dir): \(IO.errorText(e)).") }
    let file = dir + "stdin-\(getpid())-\(IO.nowMs())"
    if let e = IO.writeFile(file, bytes, mode: 0o600) { throw ClientError(.ioError, "Couldn't write \(file): \(IO.errorText(e)).") }
    return .string(file)
}

// MARK: - describe

@MainActor func describe(_ inv: Invocation) throws(ClientError) -> Int32 {
    let words = inv.args["command"]?.array?.compactMap(\.string) ?? []
    if inv.args["skill"]?.bool == true {
        if let agent = inv.args["install"]?.string {
            let result = try Install.installSkill(agent: agent, dir: inv.args["dir"]?.string, home: home)
            return output.success(result, command: inv.command)
        }
        IO.write(1, bytes: try Install.readSkill())
        return 0
    }
    var only: Command?
    var group: [Command] = []
    if !words.isEmpty {
        let name = words.joined(separator: " ")
        if let c = Commands.command(named: name), c.name == name {
            only = c
        } else {
            group = Commands.all.filter { $0.noun == name }
            if group.isEmpty {
                var message = "Unknown command: \(name)."
                if let near = Commands.all.map(\.name).first(where: { $0.hasPrefix(words[0]) }) { message += " Try \(near)." }
                throw ClientError(.unknownCommand, message, hint: "inlay describe")
            }
        }
    }
    if inv.args["markdown"]?.bool == true || options.output == .text {
        if group.isEmpty {
            IO.write(1, Describe.markdown(only: only))
        } else {
            IO.write(1, group.map { Describe.markdown(only: $0) }.joined(separator: "\n"))
        }
        return 0
    }
    if let only { output.raw(Describe.command(only)) }
    else if !group.isEmpty { output.raw(["commands": .array(group.map(Describe.command))]) }
    else { output.raw(Describe.document()) }
    return 0
}

exit(main())
