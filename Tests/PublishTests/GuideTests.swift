import CoreGraphics
import Foundation
import Imaging
import Testing
import TestSupport
@testable import Publish

// Guides: steps in order with their captions, kept on disk, and the three exports.

@MainActor
private func makeCenter() -> (GuideCenter, URL) {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-guides-\(UUID().uuidString)")
    return (GuideCenter(store: GuideStore(directory: dir)), dir)
}

private func shot(_ w: Int, _ h: Int, _ v: UInt8) -> CGImage { TestImages.solid(width: w, height: h, rgba: (v, 40, 200, 255)) }

@Test @MainActor func stepsKeepTheirOrderAndCaptionsOnDisk() async throws {
    let (center, dir) = makeCenter()
    defer { try? FileManager.default.removeItem(at: dir) }
    let g = center.start(title: "Turn on dark mode")
    #expect(center.activeID == g.id)
    let a = try #require(center.add(shot(400, 300, 10), scale: 2, caption: "Open Settings"))
    let b = try #require(center.add(shot(400, 300, 20), scale: 2))
    let c = try #require(center.add(shot(400, 300, 30), scale: 2, caption: "Pick Dark"))
    center.setCaption(g.id, step: b.id, "Choose Appearance")
    // The last step first, then one removed.
    center.move(g.id, step: c.id, to: 0)
    #expect(center.guide(g.id)?.steps.map(\.id) == [c.id, a.id, b.id])
    center.removeStep(g.id, step: a.id)
    await center.flush()
    let ended = center.end()
    #expect(ended?.id == g.id && center.activeID == nil)

    // A fresh center (the app relaunched) reads the same guide back.
    let reread = GuideCenter(store: GuideStore(directory: dir))
    let kept = try #require(reread.guide(g.id))
    #expect(kept.title == "Turn on dark mode")
    #expect(kept.steps.map(\.caption) == ["Pick Dark", "Choose Appearance"])
    #expect(kept.steps.map(\.id) == [c.id, b.id])
    #expect(kept.step(number: 1)?.pointSize == CGSize(width: 200, height: 150))
    #expect(reread.image(g.id, step: c.id)?.width == 400)

    reread.delete(g.id)
    #expect(reread.guide(g.id) == nil && reread.all.isEmpty)
}

@Test @MainActor func addingWithoutAGuideOnDoesNothing() {
    let (center, dir) = makeCenter()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(center.add(shot(10, 10, 1), scale: 1) == nil)
    #expect(center.start(title: "  ").title.hasPrefix("Guide, "))
}

@Test func tallImageStacksStepsInOneColumn() throws {
    let wide = GuideExporter.Step(image: shot(1600, 1000, 10), scale: 2, caption: "Open the Share menu and choose Copy Link, which puts the address on the clipboard")
    let small = GuideExporter.Step(image: shot(240, 120, 90), scale: 2, caption: "Click Done")
    let two = try #require(GuideExporter.tallImage(title: "Share a file", steps: [wide, small]))
    let four = try #require(GuideExporter.tallImage(title: "Share a file", steps: [wide, small, wide, small]))
    // At the screenshots' 2x; one width whatever the count, taller with each step.
    #expect(two.width == four.width)
    #expect(two.width == Int((800 + 2 * GuideExporter.margin) * 2))
    #expect(four.height > two.height * 3 / 2)

    // Every card is the column's width; a small screenshot sits at its own size on its card.
    let l = GuideExporter.tallLayout(title: "Share a file", steps: [wide, small], backdrop: false)
    #expect(l.steps.map(\.card.width) == [800, 800])
    #expect(l.steps[1].image.size == CGSize(width: 120, height: 60))
    // Nothing overlaps: each caption ends before its card, each card before the next step.
    #expect(l.steps[0].caption.maxY <= l.steps[0].card.minY && l.steps[0].card.maxY < l.steps[1].badge.minY)
    #expect(abs(l.size.height * 2 - CGFloat(two.height)) <= 1)

    // With a backdrop: the sheet sits inside it.
    let framed = try #require(GuideExporter.tallImage(title: "Share", steps: [small], options: .init(backdrop: { ctx, size in
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
    })))
    #expect(PixelReader.color(framed, at: CGPoint(x: 4, y: 4)).map { $0.r > 240 && $0.g < 20 } == true)
}

@Test func pdfHasAPagePerStepOrFlows() throws {
    let steps = (0..<3).map { GuideExporter.Step(image: shot(800, 200, UInt8(40 * $0)), scale: 2, caption: "Step \($0)") }
    let pages = try #require(GuideExporter.pdf(title: "Three steps", steps: steps, layout: .pages, pageSize: CGSize(width: 612, height: 792)))
    let flow = try #require(GuideExporter.pdf(title: "Three steps", steps: steps, layout: .flow, pageSize: CGSize(width: 612, height: 792)))
    func count(_ d: Data) -> Int { CGPDFDocument(CGDataProvider(data: d as CFData)!)?.numberOfPages ?? 0 }
    #expect(count(pages) == 3)
    #expect(count(flow) == 1)
    // A tall step moves to a fresh page rather than splitting.
    let tall = steps + [GuideExporter.Step(image: shot(800, 2400, 9), scale: 2, caption: "Scroll")]
    #expect(count(try #require(GuideExporter.pdf(title: "T", steps: tall, layout: .flow, pageSize: CGSize(width: 612, height: 792)))) == 2)
}

@Test func markdownNamesPicturesInStepOrder() {
    let md = GuideExporter.markdown(title: "Share a file", captions: ["Open the menu", "", "Click [Done]"])
    #expect(md.hasPrefix("# Share a file\n"))
    #expect(md.contains("## Step 1\n\nOpen the menu\n\n![Open the menu](images/step-01.png)"))
    #expect(md.contains("## Step 2\n\n![Step 2](images/step-02.png)"))
    #expect(md.contains("![Click [Done)](images/step-03.png)"))
}

@Test func markdownExportRefusesToReplaceAnyFileUnlessAsked() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-guide-md-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let images = dir.appending(path: "images")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    // No guide.md yet, but a picture from something else where step 2's would go.
    let other = images.appending(path: "step-02.png")
    try Data("someone else's".utf8).write(to: other)
    #expect(GuideExporter.imageName(2) == "images/step-02.png")
    let steps = [shot(40, 30, 10), shot(40, 30, 20)].map { GuideExporter.Step(image: $0, scale: 1, caption: "") }
    #expect(throws: GuideFiles.Failure.exists(other)) {
        try GuideFiles.write(title: "T", steps: steps, format: .markdown, to: dir, replace: false, pdfLayout: .pages, backdrop: nil)
    }
    #expect(try String(contentsOf: other, encoding: .utf8) == "someone else's")
    #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "guide.md").path), "nothing was written")
    #expect(!FileManager.default.fileExists(atPath: images.appending(path: "step-01.png").path))
    let written = try GuideFiles.write(title: "T", steps: steps, format: .markdown, to: dir, replace: true, pdfLayout: .pages, backdrop: nil)
    #expect(written.files.count == 3)
    #expect(try Data(contentsOf: other).starts(with: [0x89, 0x50, 0x4E, 0x47]), "replaced when asked")
}
