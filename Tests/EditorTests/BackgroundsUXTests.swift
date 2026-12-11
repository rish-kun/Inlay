import AppKit
import Annotations
import ImageIO
import Testing
import TestSupport
import UniformTypeIdentifiers
@testable import Editor

// Opt-in pictures of the backgrounds UI for design review: with INLAY_UX_DIR set, the backgrounds
// grid and the Unsplash sheet (fed by a stand-in network) are drawn offscreen, light and dark, as
// PNGs. Nothing is written otherwise, and nothing connects.

@MainActor private func snapshot(_ view: NSView, _ appearance: NSAppearance.Name, to url: URL) {
    view.appearance = NSAppearance(named: appearance)
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        view.cacheDisplay(in: view.bounds, to: rep)
    }
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

/// Thumbnails drawn from the built-in scenes, so the sheet looks like a real page of photos.
final class SceneUnsplash: @unchecked Sendable {
    var transport: UnsplashClient.Transport {
        { request in
            let url = request.url!
            let scenes = BuiltinBackground.allCases
            if url.host == "images.unsplash.com" {
                let i = Int(url.path.split(separator: "-").last ?? "0") ?? 0
                let image = BuiltinBackgrounds.render(scenes[i % scenes.count], width: 360, height: 240)!
                let data = NSMutableData()
                let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
                return (data as Data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let names = ["Mira Okafor", "Lucas Brandt", "Aiko Tanabe", "Sofia Marín", "Theo Lindqvist", "Priya Raman", "Jonah Weiss", "Elena Rossi", "Kai Nakamura"]
            let photos: [[String: Any]] = (0..<9).map { i in
                ["id": "p\(i)", "width": 4000, "height": 2667, "color": "#B8B0A8", "alt_description": "a quiet landscape",
                 "urls": ["raw": "https://images.unsplash.com/photo-\(i)", "small": "https://images.unsplash.com/photo-\(i)"],
                 "links": ["html": "https://unsplash.com/photos/p\(i)", "download_location": "https://api.unsplash.com/photos/p\(i)/download"],
                 "user": ["name": names[i], "links": ["html": "https://unsplash.com/@u\(i)"]]]
            }
            let body = try JSONSerialization.data(withJSONObject: photos)
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
}

@Test @MainActor func renderBackgroundsUX() async throws {
    guard let dir = ProcessInfo.processInfo.environment["INLAY_UX_DIR"] else { return }
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: dir)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let b = Backdrop(fill: .builtin("dunes"), backgroundFinish: BackgroundFinish(.risograph))
    for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let grid = BackdropPresetGrid(selected: b)
        let host = NSView(frame: grid.bounds.insetBy(dx: -8, dy: -8))
        host.wantsLayer = true
        host.layer?.backgroundColor = (look == .aqua ? NSColor(white: 0.99, alpha: 1) : NSColor(white: 0.18, alpha: 1)).cgColor
        grid.frame.origin = CGPoint(x: 8, y: 8)
        host.addSubview(grid)
        snapshot(host, look, to: out.appending(path: "backgrounds-grid-\(name).png"))

        // An Unsplash photo in use (its tile ringed, its credit shown), newsprint at 80%, and the
        // keyboard on the Amount slider (⇧Tab from the first chip goes round to it).
        let credit = PhotoCredit(source: "unsplash", photoID: "p1", photographer: "Mira Okafor", photographerURL: "https://unsplash.com/@u1",
                                 photoURL: "https://unsplash.com/photos/p1")
        let photo = Backdrop(fill: .photo(BackgroundPhoto(id: "none", width: 30, height: 20, name: "dunes", credit: credit)),
                             backgroundFinish: BackgroundFinish(.newsprint, amount: 80))
        let keyed = BackdropPresetGrid(selected: photo)
        keyed.focusSelected()
        _ = keyed.popoverKeyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 48)!)
        let host2 = NSView(frame: keyed.bounds.insetBy(dx: -8, dy: -8))
        host2.wantsLayer = true
        host2.layer?.backgroundColor = host.layer?.backgroundColor
        keyed.frame.origin = CGPoint(x: 8, y: 8)
        host2.addSubview(keyed)
        snapshot(host2, look, to: out.appending(path: "backgrounds-grid-photo-\(name).png"))

        let browser = UnsplashBrowser(client: UnsplashClient(accessKey: "k", transport: SceneUnsplash().transport))
        browser.load(reset: true)
        for _ in 0..<300 where browser.tiles.isEmpty || browser.tiles.contains(where: { $0.image == nil }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        browser.tiles[1].isSelected = true
        browser.credit.show(browser.tiles[1].photo.credit)
        snapshot(browser.window!.contentView!, look, to: out.appending(path: "unsplash-\(name).png"))
        browser.close()
        let empty = UnsplashBrowser(client: nil)
        empty.showUnconfigured()
        snapshot(empty.window!.contentView!, look, to: out.appending(path: "unsplash-no-key-\(name).png"))
    }
}
