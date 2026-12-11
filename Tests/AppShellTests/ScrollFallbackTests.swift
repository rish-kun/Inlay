import Testing
import ScrollCapture
@testable import AppShell

// A scrolling capture asked to scroll by itself, without Accessibility, runs manual with the HUD's
// Accessibility help; with it (checked afresh each capture), it scrolls, with no help shown.

@Test @MainActor func scrollingCapturesOfferAccessibilityHelpWhenUntrusted() {
    let untrusted = AccessibilityPrompt.scrollPlan(.auto(.down), trusted: { false })
    #expect(untrusted.plan.mode == .manual && untrusted.plan.needsAccessibility && untrusted.help != nil)
    let trusted = AccessibilityPrompt.scrollPlan(.auto(.down), trusted: { true })
    #expect(trusted.plan.mode == .auto(.down) && trusted.help == nil)
    #expect(AccessibilityPrompt.scrollPlan(.manual, trusted: { false }).help == nil)
    #expect(AccessibilityPrompt.settingsURL.absoluteString.hasSuffix("Privacy_Accessibility"))
}
