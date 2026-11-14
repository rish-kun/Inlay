import AppKit
import ApplicationServices

public enum Permissions {
    public static var screenCaptureGranted: Bool { CGPreflightScreenCaptureAccess() }

    public static func requestScreenCapture() {
        CGRequestScreenCaptureAccess()
    }

    @MainActor public static func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public static var accessibilityGranted: Bool { AXIsProcessTrusted() }
}
