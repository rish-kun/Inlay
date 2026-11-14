import AppKit
import AppShell
import Capture

if CommandLine.arguments.contains("--print-permissions") {
    print("screen-capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "denied")")
    exit(0)
}

if CommandLine.arguments.contains("--bench-capture") {
    Task { @MainActor in
        print(await CaptureBench.run())
        exit(0)
    }
    RunLoop.main.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
