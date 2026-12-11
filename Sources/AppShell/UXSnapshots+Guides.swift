#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging
import Publish

/// Guides' and Store Images' part of `make uxshots` (`ONLY=guides`): the Guide window with four
/// steps (light and dark, then its Export popover and the empty state), the Store Images window
/// (an App Store 6.9" phone with words, a Mac laptop on the brand's colours, and the brand kit
/// popover), and sample exports: the guide as one tall image and as a PDF, an App Store 6.9" image,
/// an X 1600×900 image with a laptop. Everything is drawn mock content in a temporary guide store.
extension AppDelegate {
    func snapGuides(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-ux-guides-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let center = GuideCenter(store: GuideStore(directory: dir))
        let g = center.start(title: "Show the pointer in screenshots")
        let shots: [(CGImage, String)] = [
            (Self.mockUI(width: 1800, height: 1100), "Open Inlay from the menu bar and choose Settings."),
            (Self.mockUI(width: 1400, height: 900, sidebar: false), "In the sidebar, click Capture. The screenshot options appear on the right."),
            (Self.mockPhone(width: 420, height: 300), "Turn on Show cursor."),
            (Self.mockUI(width: 1800, height: 1000), "Take a capture with Shift-Command-2 to see the pointer in it."),
        ]
        for (image, caption) in shots { center.add(image, scale: 2, caption: caption) }
        await center.flush()

        func shoot(_ win: NSWindow, _ name: String, popover: Bool = false) async {
            try? await Task.sleep(for: .milliseconds(500))
            note("\(name) frame=\(win.frame)")
            if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, "\(name).png")
            }
            if popover, let pop = win.childWindows?.first, let view = pop.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let img = rep.cgImage { write(img, "\(name)-popover.png") }
                note("  popover frame=\(pop.frame)")
            }
        }

        // The Guide window.
        let actions = GuideWindowActions(edit: { _, _ in })
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let c = GuideWindowController.show(center: center, guide: g.id, actions: actions)
            c.windowForSelfTest.appearance = NSAppearance(named: appearance)
            c.windowForSelfTest.setContentSize(NSSize(width: 720, height: 640))
            await shoot(c.windowForSelfTest, "guide-\(mode)")
            c.showExportForSelfTest()
            await shoot(c.windowForSelfTest, "guide-\(mode)-export", popover: true)
            c.windowForSelfTest.close()
        }
        let empty = center.start(title: "Set up a shared folder")
        let e = GuideWindowController.show(center: center, guide: empty.id, actions: actions)
        e.windowForSelfTest.appearance = NSAppearance(named: .aqua)
        await shoot(e.windowForSelfTest, "guide-light-empty")
        e.windowForSelfTest.close()

        // Sample guide exports.
        if let full = center.guide(g.id) {
            let steps = await GuideFiles.steps(center, full)
            if let tall = GuideExporter.tallImage(title: full.title, steps: steps) {
                note("sample-guide \(tall.width)x\(tall.height)")
                write(tall, "sample-guide.png")
            }
            let bd = Backdrop(fill: Backdrop.gradientPresets[2])
            if let framed = GuideExporter.tallImage(title: full.title, steps: steps, options: .init(backdrop: { ctx, size in
                PublishBackground.draw(bd, in: ctx, size: size)
            })) { write(framed, "sample-guide-backdrop.png") }
        }

        // Store Images.
        let phone = Self.mockPhone(width: 1206, height: 2622), mac = Self.mockUI(width: 2880, height: 1800)
        let sources = StoreImageSources(settings: { BrandKit() }, saveBrand: { _ in }, keepLogo: { _ in nil }, template: { nil },
                                        saveTemplate: { _ in }, recents: { [] })
        let kit = BrandKit(colors: [RGBAColor(r: 0.043, g: 0.106, b: 0.247, a: 1), RGBAColor(r: 0.227, g: 0.357, b: 0.851, a: 1)],
                           align: .left, watermark: "example.com", watermarkOpacity: 0.5)
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let c = StoreImageWindowController.show(images: [phone, phone, mac], sources: sources)
            c.windowForSelfTest.appearance = NSAppearance(named: appearance)
            c.setForSelfTest(template: StoreTemplate(width: 1320, height: 2868), captions: [("Plan your week in minutes", "Every task, event and note in one calm timeline."), ("Share in a tap", "")])
            await c.settleForSelfTest()
            await shoot(c.windowForSelfTest, "store-\(mode)-appstore")
            c.setForSelfTest(template: StoreTemplate(width: 2880, height: 1800, align: .left, device: .laptop, darkDevice: true,
                                                     background: kit.background, brand: false),
                             captions: [("", ""), ("", ""), ("Your Mac, beautifully documented", "Guides from your captures in one click.")], select: 2)
            await c.settleForSelfTest()
            await shoot(c.windowForSelfTest, "store-\(mode)-mac")
            if mode == "light" {
                c.showBrandForSelfTest()
                await shoot(c.windowForSelfTest, "store-light-brand", popover: true)
            }
            c.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        // Sample store images at their exact sizes.
        let samples: [(String, StoreRenderer.Inputs)] = [
            ("sample-store-appstore-6.9", .init(shot: StoreShot(image: phone, caption: "Plan your week in minutes",
                                                                subcaption: "Every task, event and note in one calm timeline."),
                                                template: StoreTemplate(width: 1320, height: 2868))),
            ("sample-store-x", .init(shot: StoreShot(image: mac, caption: "Screenshots, finished", subcaption: "Capture, mark up and share without leaving the keyboard."),
                                     template: StoreTemplate(width: 1600, height: 900, device: .laptop, background: Backdrop(fill: Backdrop.gradientPresets[1])))),
            ("sample-store-mac-brand", .init(shot: StoreShot(image: mac, caption: "Your Mac, beautifully documented", subcaption: "Guides from your captures in one click."),
                                             template: kit.applied(to: StoreTemplate(width: 2880, height: 1800, device: .laptop, darkDevice: true)), brand: kit)),
        ]
        for (name, job) in samples {
            if let r = StoreFiles.render(job) {
                note("\(name) \(r.image.width)x\(r.image.height) headline=\(r.layout.headline.map { "\($0.integral)" } ?? "-") device=\(r.layout.device)")
                write(r.image, "\(name).png")
            }
        }
    }
}
#endif
