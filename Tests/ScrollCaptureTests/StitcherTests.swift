import CoreGraphics
import Testing
import TestSupport
import Imaging
@testable import ScrollCapture

/// Row checksums of an image, top to bottom.
private func rows(_ img: CGImage) -> [Int] {
    let px = PixelReader.sample(img, pixelRect: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return (0..<img.height).map { y in (0..<img.width).reduce(0) { $0 &* 31 &+ Int(px[y * img.width + $1].r) &* 7 &+ Int(px[y * img.width + $1].g) } }
}

@Test func stitchesPageWithStickyHeaderAndFooter() {
    let page = TestImages.page(width: 300, height: 2000)
    let offsets = Array(stride(from: 0, through: 1470, by: 245))
    let frames = TestImages.frames(page: page, viewport: 600, offsets: offsets, stickyHeader: 40, stickyFooter: 30)
    let stitcher = Stitcher(first: frames[0], direction: .down)
    var prev = LumaProfile(image: frames[0])
    for f in frames.dropFirst() {
        let cur = LumaProfile(image: f)
        guard let m = ScrollMatcher.match(previous: prev, current: cur, direction: .down) else { Issue.record("no match"); return }
        #expect(stitcher.append(f, match: m))
        prev = cur
    }
    guard let out = stitcher.composite(maxHeight: 100_000) else { Issue.record(); return }
    // Header once, then page rows 0 ..< lastOffset + body, then the footer once.
    let body = 600 - 40 - 30
    #expect(out.height == 40 + offsets.last! + body + 30)
    let r = rows(out), header = rows(frames[0]).prefix(40), footer = rows(frames[0]).suffix(30)
    #expect(Array(r.prefix(40)) == Array(header))
    #expect(Array(r.suffix(30)) == Array(footer))
    let pageRows = rows(page)
    #expect(Array(r[40..<(40 + offsets.last! + body)]) == Array(pageRows[0..<(offsets.last! + body)]))
}

@Test func stitchesUpwards() {
    let page = TestImages.page(width: 300, height: 2000)
    let offsets = [1200, 980, 760, 540]
    let frames = TestImages.frames(page: page, viewport: 500, offsets: offsets)
    let stitcher = Stitcher(first: frames[0], direction: .up)
    var prev = LumaProfile(image: frames[0])
    for f in frames.dropFirst() {
        let cur = LumaProfile(image: f)
        guard let m = ScrollMatcher.match(previous: prev, current: cur, direction: .up) else { Issue.record("no match"); return }
        _ = stitcher.append(f, match: m)
        prev = cur
    }
    let out = stitcher.composite(maxHeight: 100_000)!
    #expect(out.height == 1200 + 500 - 540)
    #expect(rows(out) == Array(rows(page)[540..<1700]))
}

@Test func compositeRespectsMaxHeight() {
    let page = TestImages.page(width: 300, height: 2000)
    let frames = TestImages.frames(page: page, viewport: 600, offsets: [0, 300, 600])
    let s = Stitcher(first: frames[0], direction: .down)
    _ = s.append(frames[1], match: ScrollMatch(shift: 300, stickyTop: 0, stickyBottom: 0, error: 0))
    _ = s.append(frames[2], match: ScrollMatch(shift: 300, stickyTop: 0, stickyBottom: 0, error: 0))
    #expect(s.height == 1200)
    #expect(s.composite(maxHeight: 1000)?.height == 1000)
}

@Test func zeroShiftAddsNothing() {
    let frames = TestImages.frames(page: TestImages.page(width: 200, height: 1000), viewport: 300, offsets: [0, 0])
    let s = Stitcher(first: frames[0], direction: .down)
    #expect(!s.append(frames[1], match: ScrollMatch(shift: 0, stickyTop: 0, stickyBottom: 0, error: 0)))
    #expect(s.height == 300)
}

@Test func endOfPageStopsAfterThreeStillAttempts() {
    var p = ScrollProgress(mode: .auto, maxHeight: 10_000)
    let move = ScrollMatch(shift: 100, stickyTop: 0, stickyBottom: 0, error: 0), still = ScrollMatch(shift: 0, stickyTop: 0, stickyBottom: 0, error: 0)
    #expect(p.record(move, height: 500) == .continue)
    #expect(p.record(still, height: 500) == .continue)
    #expect(p.record(still, height: 500) == .continue)
    #expect(p.record(still, height: 500) == .stop(.reachedEnd))
    var lost = ScrollProgress(mode: .auto, maxHeight: 10_000)
    for _ in 0..<4 { #expect(lost.record(nil, height: 500) == .continue) }
    #expect(lost.record(nil, height: 500) == .stop(.lostTrack))
    var tall = ScrollProgress(mode: .auto, maxHeight: 1000)
    #expect(tall.record(move, height: 1000) == .stop(.maxHeight))
    // Manual mode never stops for stillness or a lost frame: the user ends it.
    var manual = ScrollProgress(mode: .manual, maxHeight: 10_000)
    for _ in 0..<10 { #expect(manual.record(still, height: 500) == .continue && manual.record(nil, height: 500) == .continue) }
    #expect(manual.record(move, height: 10_000) == .stop(.maxHeight))
}
