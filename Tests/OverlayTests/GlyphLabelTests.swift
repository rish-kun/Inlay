import AppKit
import Testing
@testable import Overlay

// Mixed-scale displays (a 1x and a 2x screen): each screen's overlay layers carry that screen's
// scale, and `setFrozen` hands each capture's scale to the labels. A capture at another scale
// must re-render the glyphs for it and leave every label on whole device pixels.

@MainActor private func onDevicePixels(_ x: CGFloat, _ scale: CGFloat) -> Bool {
    abs((x * scale).rounded() - x * scale) < 0.001
}

@MainActor private func visibleCells(_ label: GlyphLabel) -> [CALayer] { label.cells.filter { !$0.isHidden } }

@MainActor private func image() -> CGImage {
    CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!
}

@MainActor @Test func aScaleChangeRerendersTheGlyphStrip() throws {
    let label = GlyphLabel(characters: "0123456789×", font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular), color: .white)
    label.setScale(2)
    label.set("1280×720")
    let at2 = try #require(label.strip?.image)
    label.setScale(2)   // the same scale: nothing is rendered again
    #expect(label.strip?.image === at2)

    label.setScale(1)
    let at1 = try #require(label.strip?.image)
    #expect(at1 !== at2)
    #expect(at1.width < at2.width && at1.height < at2.height)
    #expect(label.text == "1280×720")
    let cells = visibleCells(label)
    #expect(cells.count == 8)
    for c in cells {
        #expect(c.contents as! CGImage === at1)   // no cell still shows the 2x strip
        #expect(c.contentsScale == 1)
        #expect(onDevicePixels(c.frame.minX, 1))
    }
}

@MainActor @Test func cellsStayOnDevicePixelsAcrossScales() {
    // A proportional font has fractional advances, so positions differ between 1x and 2x.
    let label = GlyphLabel(characters: "#0123456789ABCDEF", font: .systemFont(ofSize: 11), color: .white)
    for scale: CGFloat in [2, 1, 2] {
        label.setScale(scale)
        label.set(scale == 1 ? "#1A2B3C" : "#FF00AA")
        for c in visibleCells(label) {
            #expect(onDevicePixels(c.frame.minX, scale), "x \(c.frame.minX) at \(scale)x")
            #expect(onDevicePixels(c.frame.width, scale))
        }
    }
}

@MainActor @Test func overlayLabelsFollowEachCapturesScale() {
    // One display's layers, built at 2x, then given a 1x capture and a 2x one again.
    let layers = OverlayLayers(root: CALayer(), scale: 2)
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    for scale: CGFloat in [2, 1, 2] {
        layers.setFrozen(image(), bounds: bounds, scale: scale)
        layers.update(bounds: bounds, selection: CGRect(x: 100, y: 100, width: 333, height: 222),
                      pixelSize: CGSize(width: 333 * scale, height: 222 * scale), highlight: false)
        layers.loupe.show(pixel: .zero, hex: "#1A2B3C")
        for label in [layers.sizeText, layers.loupe.label] {
            #expect(label.scale == scale)
            #expect(label.strip?.image?.height == Int((label.lineHeight * scale).rounded(.up)))
            #expect(onDevicePixels(label.layer.frame.minX, scale), "x \(label.layer.frame.minX) at \(scale)x")
        }
    }
    // A released capture keeps the last scale's glyphs for next time.
    layers.setFrozen(nil, bounds: .zero, scale: 1)
    #expect(layers.sizeText.scale == 2)
}
