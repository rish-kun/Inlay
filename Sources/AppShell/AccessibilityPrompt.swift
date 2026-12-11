import AppKit
import ApplicationServices
import ScrollCapture

/// Auto-scrolling posts scroll events, which needs Accessibility. Without it, every scrolling
/// capture falls back to manual scrolling, and its HUD says "Autoscroll needs Accessibility" with
/// an Open Settings button (`scrollHelp`). Trust is read afresh for each capture (the system
/// answers live), so once it's allowed the next capture scrolls by itself, without a relaunch.
@MainActor
enum AccessibilityPrompt {
    private static let askedKey = "didPromptAccessibility"

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// The URL of System Settings ▸ Privacy & Security ▸ Accessibility.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// Opens System Settings at Accessibility. The first time it asks through the system's own
    /// prompt instead, which also puts Inlay in that list (until it has asked once, the pane
    /// doesn't show it) and offers to open the pane.
    static func openSettings() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: askedKey) {
            defaults.set(true, forKey: askedKey)
            // The literal key: Swift 6 rejects the global `kAXTrustedCheckOptionPrompt` var.
            if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { return }
        }
        NSWorkspace.shared.open(settingsURL)
    }

    /// How a scrolling capture asked for as `requested` runs now: manual, with the HUD's help,
    /// when an auto mode lacks Accessibility (`trusted` is injectable for tests).
    static func scrollPlan(_ requested: ScrollMode, trusted: () -> Bool = { AXIsProcessTrusted() }) -> (plan: ScrollPlan, help: ScrollAccessibilityHelp?) {
        let plan = ScrollPlan.make(requested, trusted: trusted)
        return (plan, plan.needsAccessibility ? ScrollAccessibilityHelp(openSettings: openSettings, isTrusted: { AXIsProcessTrusted() }) : nil)
    }
}
