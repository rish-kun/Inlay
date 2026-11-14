import AppKit
import AppShell

if CommandLine.arguments.contains("--print-permissions") {
    print("screen-capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "denied")")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
