import AppKit
import AppShell
import Capture
import Recognition

// Writing to a helper that died must be an error, not the end of Snapline.
signal(SIGPIPE, SIG_IGN)

// OCR runs in a short-lived copy of this binary so Vision's memory never stays in the app.
if CommandLine.arguments.contains("--ocr-helper") { OCRProcess.serveAndExit() }

if CommandLine.arguments.contains("--print-permissions") {
    print("screen-capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "denied")")
    exit(0)
}

#if SNAPLINE_SELFTEST
// Self-test hooks exist only in the separate self-test build (`make bench` etc.), never in
// the shipped app: they would let any local process use Snapline's screen-recording grant.
if CommandLine.arguments.contains("--bench-capture") {
    Task { @MainActor in
        print(await CaptureBench.run())
        exit(0)
    }
    RunLoop.main.run()
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
