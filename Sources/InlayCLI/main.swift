// Step 0 placeholder; WP1 replaces it with the real client (parse → validate → send → print).
#if canImport(Darwin)
import Darwin
#endif
import InlayProtocol

let args = Array(CommandLine.arguments.dropFirst())
if args == ["describe"] {
    print(Commands.schemaJSON.serialized())
    exit(0)
}
let message = "inlay \(Commands.version): not implemented yet (\(Commands.all.count) commands, schema \(Commands.schemaHash))\n"
fputs(message, stderr)
exit(1)
