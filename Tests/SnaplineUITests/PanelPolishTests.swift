import AppKit
import Testing
@testable import SnaplineUI

/// The ink-weighted centre (view points, y up) of what's drawn in `rect` of `view`, at 2x, columns
/// within 1.5 pt of its sides left out (the dividers).
@MainActor func inkCentre(of view: NSView, in rect: CGRect) -> CGPoint? {
    let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    big.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: big)
    var sum = CGPoint.zero, weight: CGFloat = 0
    for py in 0..<big.pixelsHigh {
        for px in 0..<big.pixelsWide {
            let p = CGPoint(x: (CGFloat(px) + 0.5) / 2, y: view.bounds.height - (CGFloat(py) + 0.5) / 2)
            guard rect.insetBy(dx: 1.5, dy: 0).contains(p), let c = big.colorAt(x: px, y: py) else { continue }
            let w = c.alphaComponent
            sum.x += p.x * w; sum.y += p.y * w; weight += w
        }
    }
    return weight > 0 ? CGPoint(x: sum.x / weight, y: sum.y / weight) : nil
}

/// Round 13: the options panel's "…" segment draws its dots in the middle of the segment, not on
/// the text's baseline.
@Test @MainActor func ellipsisSegmentIsCentred() throws {
    let bar = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur", title: "Blur"), .init(icon: .more, toolTip: "More", title: "…")],
                             mode: .selectOne)
    bar.appearance = NSAppearance(named: .aqua)
    bar.showsTitles = true
    bar.titleFont = .systemFont(ofSize: 11)
    bar.titlePadding = 6
    bar.barHeight = 22
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    let segment = bar.rect(forItem: 1)
    let ink = try #require(inkCentre(of: bar, in: segment))
    #expect(abs(ink.x - segment.midX) <= 0.75 && abs(ink.y - segment.midY) <= 0.75, "\(ink) vs \(segment)")
}

/// The view drawn into a 2x bitmap: the colour at `p` (view points, y up).
@MainActor func colour(of view: NSView, at p: CGPoint) -> NSColor? {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.colorAt(x: Int(p.x * 2), y: Int((view.bounds.height - p.y) * 2))
}

/// Round 13: Blur's strength slider reads as continuous, as Shottr's does: a smooth track with no
/// step dots on it, and a round knob on the step's place.
@Test @MainActor func smoothStepSliderHasNoDots() throws {
    let slider = SLStepSlider(steps: 8)
    slider.appearance = NSAppearance(named: .aqua)
    slider.preferredWidth = 56
    slider.frame = CGRect(origin: .zero, size: slider.intrinsicContentSize)
    slider.step = 0
    let midY = slider.bounds.midY
    // With dots, a tick differs from the track between ticks.
    let dotted = try #require(colour(of: slider, at: CGPoint(x: slider.tickX(5), y: midY)))
    let between = try #require(colour(of: slider, at: CGPoint(x: (slider.tickX(5) + slider.tickX(6)) / 2, y: midY)))
    #expect(dotted != between)
    slider.showsTicks = false
    let tick = try #require(colour(of: slider, at: CGPoint(x: slider.tickX(5), y: midY)))
    let gap = try #require(colour(of: slider, at: CGPoint(x: (slider.tickX(5) + slider.tickX(6)) / 2, y: midY)))
    #expect(tick == gap && tick.alphaComponent > 0.05)
    // The knob, white, sits on the step.
    slider.step = 3
    let knob = try #require(colour(of: slider, at: CGPoint(x: slider.tickX(3), y: midY))?.usingColorSpace(.deviceRGB))
    #expect(knob.redComponent > 0.95 && knob.alphaComponent > 0.95)
}

/// Round 13: a secondary button (Backdrop's "Remove Backdrop") shows its edge in light mode, where
/// its fill is as white as the panel under it.
@Test @MainActor func secondaryButtonHasAnEdgeInLightMode() throws {
    let button = SLButton(title: "Remove Backdrop")
    button.appearance = NSAppearance(named: .aqua)
    button.frame = CGRect(origin: .zero, size: button.intrinsicContentSize)
    let edge = try #require(colour(of: button, at: CGPoint(x: button.bounds.midX, y: button.bounds.maxY - 0.75))?.usingColorSpace(.deviceRGB))
    let inside = try #require(colour(of: button, at: CGPoint(x: 6, y: button.bounds.midY))?.usingColorSpace(.deviceRGB))
    // Over white, the edge is darker than the inside by a visible step.
    func overWhite(_ c: NSColor) -> CGFloat { c.redComponent + (1 - c.alphaComponent) }
    #expect(overWhite(inside) - overWhite(edge) > 0.12, "\(edge) \(inside)")
}

/// Round 13: a popover under an anchor at the parent window's right side (the options panel's
/// "…") lines its right edge up with the anchor's instead of hanging past the window; elsewhere
/// it starts under the anchor.
@Test func popoverUnderARightHandAnchorStaysOverTheWindow() {
    let parent = CGRect(x: 500, y: 300, width: 860, height: 550), screen = CGRect(x: 0, y: 0, width: 3000, height: 1800)
    let size = NSSize(width: 172, height: 60)
    let more = CGRect(x: 1360, y: 790, width: 22, height: 22)
    let right = SLPopover.origin(size: size, anchor: more, edge: .below, parent: parent, visible: screen)
    #expect(right == CGPoint(x: 1382 - 172, y: 790 - 60 - 4))
    let left = SLPopover.origin(size: size, anchor: CGRect(x: 700, y: 790, width: 60, height: 22), edge: .below, parent: parent, visible: screen)
    #expect(left.x == 700)
    // The screen still wins over both.
    let edge = SLPopover.origin(size: size, anchor: CGRect(x: 2990, y: 790, width: 8, height: 22), edge: .above, parent: CGRect(x: 2000, y: 0, width: 1000, height: 900), visible: screen)
    #expect(edge.x == 3000 - 4 - 172 && edge.y == 816)
}
