import Foundation
import Testing
import TestSupport
@testable import Library

@Test func windowTitleWinsAsTitle() {
    let d = HeuristicDescriber.describe(CaptureSignals(lines: ["Dashboard overview"]),
                                        context: CaptureContext(app: "Safari", windowTitle: "  Billing — Stripe  "))
    #expect(d.title == "Billing — Stripe")
    #expect(d.tags.first == "safari")
}

@Test func headingLineSkipsNoise() {
    let lines = ["9:41", "https://example.com/a", "•••", "Rotate API keys", "Body text here"]
    #expect(HeuristicDescriber.headingLine(in: lines) == "Rotate API keys")
    #expect(HeuristicDescriber.headingLine(in: ["12:00", "$$$ 42"]) == nil)
}

@Test func fallsBackToAppAndKind() {
    #expect(HeuristicDescriber.describe(CaptureSignals(), context: CaptureContext(app: "Xcode")).title == "Xcode screenshot")
    #expect(HeuristicDescriber.describe(CaptureSignals(), context: CaptureContext(kind: .recording)).title == "Recording")
    let web = HeuristicDescriber.describe(CaptureSignals(), context: CaptureContext(kind: .web))
    #expect(web.title == "Web page" && web.tags.contains("web"))
}

@Test func contentCuesBecomeTags() {
    let code = CaptureSignals(lines: ["import Foundation", "func main() {", "  return 0"], labels: ["document"], codes: ["https://x"])
    let d = HeuristicDescriber.describe(code, context: CaptureContext(app: "Visual Studio Code"))
    #expect(d.tags == ["visual-studio-code", "qr-code", "code", "document"])
    #expect(d.text == "import Foundation\nfunc main() {\n  return 0")
    let err = HeuristicDescriber.describe(CaptureSignals(lines: ["Build Failed", "error: no such module"]), context: CaptureContext())
    #expect(err.tags.contains("error"))
}

@Test func summaryAndTitleAreBounded() {
    let long = String(repeating: "word ", count: 80)
    let d = HeuristicDescriber.describe(CaptureSignals(lines: [long, long]), context: CaptureContext(windowTitle: long))
    #expect(d.title.count <= 60 && d.title.hasSuffix("…"))
    #expect(d.summary.count <= 160)
}

@Test func modelOutputIsCleanedAndMerged() {
    let fallback = CaptureDescription(title: "Safari screenshot", summary: "Screenshot of Safari", tags: ["safari", "settings"], text: "x")
    let merged = CaptureDescriber.merge(.init(title: " Stripe API keys. ", summary: "The API keys page of the Stripe dashboard",
                                              tags: ["Stripe", "API", "stripe", "a", "keys!"]), into: fallback)
    #expect(merged.title == "Stripe API keys")
    #expect(merged.summary == "The API keys page of the Stripe dashboard.")
    #expect(merged.tags == ["stripe", "api", "keys", "safari", "settings"])
    #expect(merged.text == "x")
    // Unusable model output keeps the heuristic's.
    let kept = CaptureDescriber.merge(.init(title: " ", summary: "ok", tags: []), into: fallback)
    #expect(kept.title == "Safari screenshot" && kept.summary == "Screenshot of Safari")
}

@Test func promptFencesScreenshotTextAndCapsIt() {
    let lines = Array(repeating: String(repeating: "x", count: 100), count: 50)
    let p = CaptureDescriber.prompt(CaptureSignals(lines: lines, labels: ["screenshot"]), context: CaptureContext(app: "Mail"))
    #expect(p.contains("App: Mail") && p.contains("Scene labels: screenshot"))
    #expect(p.count < 2_300)
    #expect(CaptureDescriber.prompt(CaptureSignals(), context: CaptureContext()).contains("(none)"))
}

@Test func describeWorksWithoutTheModel() async {
    let image = TestImages.topRowRed(width: 64, height: 32)
    let d = await CaptureDescriber.describe(image, context: CaptureContext(app: "Preview"), useLanguageModel: false)
    #expect(d.title == "Preview screenshot")
}

@Test func firstWithinReturnsNilOnTimeout() async {
    let slow: Int? = await CaptureDescriber.firstWithin(.milliseconds(50)) {
        try? await Task.sleep(for: .seconds(2))
        return 1
    }
    #expect(slow == nil)
    let fast: Int? = await CaptureDescriber.firstWithin(.seconds(2)) { 7 }
    #expect(fast == 7)
}

@Test func slugs() {
    #expect(SmartName.slug("Stripe API keys — settings") == "stripe-api-keys-settings")
    #expect(SmartName.slug("Café résumé") == "cafe-resume")
    #expect(SmartName.slug("  ...  ") == nil)
    #expect(SmartName.slug("one two three four", maxLength: 9) == "one-two")
    #expect(SmartName.slug("supercalifragilistic", maxLength: 5) == "super")
    #expect(SmartName.slug("東京 station") == "dong-jing-station")
}
