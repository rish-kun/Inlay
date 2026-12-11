import AppKit
import Testing
@testable import Recording

@Test func pausesAreTakenOutOfMediaTime() {
    var t = RecordingTimeline()
    #expect(t.mediaTime(at: 5) == nil)
    t.begin(at: 10)
    #expect(t.mediaTime(at: 9) == nil)
    #expect(t.mediaTime(at: 12) == 2)
    t.pause(at: 13)
    #expect(t.isPaused)
    #expect(t.mediaTime(at: 14) == nil, "captured while paused: dropped")
    #expect(t.elapsed(at: 20) == 3, "the clock stands still")
    t.resume(at: 20)
    #expect(t.mediaTime(at: 21) == 4)
    #expect(t.mediaTime(at: 12.5) == 2.5, "before the pause: unchanged")
    t.pause(at: 22); t.resume(at: 25)
    #expect(t.elapsed(at: 26) == 6)
    #expect(RecordingTimeline.clock(0) == "0:00" && RecordingTimeline.clock(65.9) == "1:05" && RecordingTimeline.clock(3723) == "1:02:03")
}

@Test func geometryIsRetinaAwareEvenAndCapped() {
    let g = RecordingGeometry(region: CGRect(x: 100, y: 200, width: 401, height: 301), scale: 2, maxLongSide: 4096)
    #expect(g.pixelWidth == 802 && g.pixelHeight == 602)
    let odd = RecordingGeometry(region: CGRect(x: 0, y: 0, width: 333, height: 111), scale: 1, maxLongSide: 4096)
    #expect(odd.pixelWidth == 332 && odd.pixelHeight == 110, "even sides")
    let big = RecordingGeometry(region: CGRect(x: 0, y: 0, width: 3008, height: 1692), scale: 2, maxLongSide: 4096)
    #expect(big.pixelWidth == 4096 && big.pixelHeight <= 2304 && big.pixelHeight % 2 == 0)
    // A click at the region's centre lands at the video's centre, in pixels from the top left.
    #expect(g.pixel(forGlobal: CGPoint(x: 300.5, y: 350.5)) == CGPoint(x: 401, y: 301))
    #expect(g.pixel(forGlobal: CGPoint(x: 100, y: 200)) == .zero)
    #expect(g.pixel(forGlobal: CGPoint(x: 50, y: 50)) == nil)
}

@Test func trimHandlesClampAndMapToTheTimeline() {
    var r = TrimRange(duration: 10)
    #expect(r.isWhole && r.length == 10)
    r.setStart(4); r.setEnd(3)
    #expect(r.start == 4 && abs(r.end - 4.1) < 1e-9, "the out point stays after the in point")
    r.setEnd(20)
    #expect(r.end == 10)
    r.setStart(-5)
    #expect(r.start == 0)
    r.setStart(9.99)
    #expect(abs(r.start - 9.9) < 1e-9)
    #expect(TrimRange.time(atX: 150, width: 300, duration: 10) == 5)
    #expect(TrimRange.time(atX: -20, width: 300, duration: 10) == 0)
    #expect(TrimRange.x(forTime: 2.5, width: 400, duration: 10) == 100)
    let snapped = TrimRange(duration: 10, start: 1.016, end: 5.051).snapped(fps: 30)
    #expect(abs(snapped.start - 1.0) < 1e-9 && abs(snapped.end - 5.0667) < 0.001)
    #expect(!snapped.isWhole)
}

@Test func onlyShortcutsAndNonTypingKeysAreShown() {
    #expect(KeystrokeLabel.label(keyCode: 21, characters: "4", modifiers: [.command, .shift]) == "⇧⌘4")
    #expect(KeystrokeLabel.label(keyCode: 8, characters: "c", modifiers: [.command]) == "⌘C")
    #expect(KeystrokeLabel.label(keyCode: 0, characters: "a", modifiers: [.control, .option]) == "⌃⌥A")
    #expect(KeystrokeLabel.label(keyCode: 36, characters: "\r", modifiers: []) == "↩")
    #expect(KeystrokeLabel.label(keyCode: 123, characters: nil, modifiers: [.shift]) == "⇧←")
    #expect(KeystrokeLabel.label(keyCode: 49, characters: " ", modifiers: [.command]) == "⌘Space")
    // Typing never shows: letters, shifted letters, digits, a lone space.
    #expect(KeystrokeLabel.label(keyCode: 0, characters: "a", modifiers: []) == nil)
    #expect(KeystrokeLabel.label(keyCode: 0, characters: "A", modifiers: [.shift]) == nil)
    #expect(KeystrokeLabel.label(keyCode: 18, characters: "1", modifiers: []) == nil)
    #expect(KeystrokeLabel.label(keyCode: 49, characters: " ", modifiers: []) == nil)
    // ⌥ (and ⌥⇧) alone types accents and symbols: never shown.
    #expect(KeystrokeLabel.label(keyCode: 0, characters: "a", modifiers: [.option]) == nil)
    #expect(KeystrokeLabel.label(keyCode: 14, characters: "e", modifiers: [.option, .shift]) == nil)
    #expect(KeystrokeLabel.label(keyCode: 49, characters: " ", modifiers: [.option]) == nil)
    #expect(KeystrokeLabel.label(keyCode: 49, characters: " ", modifiers: [.control]) == "⌃Space")
    // ⌥ or ⇧ alongside ⌘ or ⌃ is a shortcut; keys that type nothing show with any modifier.
    #expect(KeystrokeLabel.label(keyCode: 35, characters: "p", modifiers: [.command, .option]) == "⌥⌘P")
    #expect(KeystrokeLabel.label(keyCode: 124, characters: nil, modifiers: [.option]) == "⌥→")
    #expect(KeystrokeLabel.label(keyCode: 53, characters: "\u{1b}", modifiers: []) == "⎋")
    #expect(KeystrokeLabel.label(keyCode: 48, characters: "\t", modifiers: []) == "⇥")
    #expect(KeystrokeLabel.label(keyCode: 51, characters: nil, modifiers: []) == "⌫")
    #expect(KeystrokeLabel.label(keyCode: 122, characters: nil, modifiers: []) == "F1")
}

@Test func gifRunsAndDelaysFollowTheVideo() {
    // Frames at 0, 0.5 and 0.9 s, sampled at 10 fps over a second: 5, 4 and 1 samples.
    let runs = GIFEncoder.runs(frameTimes: [0, 0.5, 0.9], samples: GIFEncoder.sampleTimes(start: 0, end: 1, fps: 10))
    #expect(runs.map(\.frame) == [0, 1, 2] && runs.map(\.count) == [5, 4, 1])
    #expect(GIFEncoder.delays([5, 4, 1], fps: 10) == [0.5, 0.4, 0.1])
    // At 30 fps the 1/100 s grid alternates, without drifting: 30 samples take one second.
    let d = GIFEncoder.delays(Array(repeating: 1, count: 30), fps: 30)
    #expect(abs(d.reduce(0, +) - 1) < 1e-9 && d.allSatisfy { $0 >= 0.02 })
    #expect(GIFEncoder.sampleTimes(start: 2, end: 2.25, fps: 10).count == 3)
    #expect(GIFEncoder.outputSize(video: CGSize(width: 1600, height: 900), width: 640) == (640, 360))
    #expect(GIFEncoder.outputSize(video: CGSize(width: 300, height: 200), width: 640) == (300, 200), "never larger than the video")
}

/// The ring is drawn where the click was, at Retina scale: centred on the click's pixel, sized in points.
@Test func clickRingsLandOnTheClickAtRetinaScale() throws {
    let g = RecordingGeometry(region: CGRect(x: 1000, y: 300, width: 200, height: 150), scale: 2, maxLongSide: 4096)
    let click = try #require(g.pixel(forGlobal: CGPoint(x: 1050, y: 340)))
    #expect(click == CGPoint(x: 100, y: 80))
    let w = g.pixelWidth, h = g.pixelHeight
    let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var overlay = RecordingOverlay()
    overlay.clicks = [.init(point: click, time: 0)]
    let style = RecordingOverlayRenderer.Style(accent: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    // 30 % through its life the ring has grown most of the way; its radius is in points (× 2 here).
    let p = 0.3
    RecordingOverlayRenderer.draw(overlay, at: RecordingOverlay.ringDuration * p, in: ctx, width: w, height: h, scale: g.pixelsPerPoint, style: style)
    let data = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    let row = ctx.bytesPerRow
    /// The blue channel at a pixel counted from the top left (a bitmap context keeps its top row first).
    func blue(_ x: Int, _ y: Int) -> Int { Int(data[y * row + x * 4]) }
    let grow = 1 - pow(1 - CGFloat(p), 3)
    let r = Int(((RecordingOverlayRenderer.ringStart + (RecordingOverlayRenderer.ringEnd - RecordingOverlayRenderer.ringStart) * grow) * 2).rounded())
    let cx = Int(click.x), cy = Int(click.y)
    // The stroke is equally strong on all four sides of the click: it's centred there.
    let sides = [blue(cx + r, cy), blue(cx - r, cy), blue(cx, cy + r), blue(cx, cy - r)]
    #expect(sides.allSatisfy { $0 > 120 }, "ring on every side: \(sides)")
    #expect(sides.max()! - sides.min()! < 30, "centred: \(sides)")
    #expect(blue(cx, cy) > 10 && blue(cx, cy) < 120, "a soft fill inside")
    #expect(blue(5, 5) == 0, "nothing far away")
}

@Test func theOverlayIsActiveOnlyWhileSomethingShows() {
    var o = RecordingOverlay()
    #expect(!o.isActive(at: 0))
    o.clicks = [.init(point: .zero, time: 1)]
    #expect(o.isActive(at: 1.2) && !o.isActive(at: 2))
    o.key = .init(text: "⌘C", time: 3)
    #expect(o.isActive(at: 4))
    o.prune(at: 10)
    #expect(o.clicks.isEmpty && o.key == nil)
}
