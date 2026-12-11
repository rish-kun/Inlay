import AppKit
import Annotations
import Imaging
import Testing
import TestSupport
@testable import Editor

// The Effects tool in a real editor: the canvas shows what an export draws, renders happen off the
// main thread and land on the canvas, and the bar edits the document as one undo step.

@MainActor private func makeEditor() -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    // A stripe, so a blur has an edge to smear.
    let ctx = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
    ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 60, y: 0, width: 30, height: 100))
    return EditorWindowController(image: ctx.makeImage()!, scale: 1, escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

private func bytes(_ image: CGImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &out, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return out
}

@MainActor private func settle(_ e: EditorWindowController) async {
    for _ in 0..<400 where e.builtEffectsPipeline?.isBusy == true { try? await Task.sleep(for: .milliseconds(5)) }
}

@Test @MainActor func theCanvasShowsExactlyWhatTheExportDrawsAtFullSize() async throws {
    let e = makeEditor()
    var blur = ImageEffect(.motionBlur)
    blur.set(.amount, 12)
    e.scriptSetEffects([blur, ImageEffect(.grain)])
    await settle(e)
    let shown = try #require(e.canvas.shownPicture)
    #expect(shown.width == 160 && shown.height == 100)
    let exported = Exporter.picture(base: e.baseImage, document: e.editorDocument, scale: 1)
    #expect(bytes(shown) == bytes(exported))
    // The export reuses the canvas's render rather than making it again.
    #expect(e.effectsPicture === shown)
    // Undo takes the canvas back to the plain image at once.
    e.editorUndo(nil)
    await settle(e)
    #expect(e.canvas.shownPicture == nil && e.editorDocument.effects.isEmpty)
}

@Test @MainActor func theBarAddsEditsAndClearsEffectsAsUndoSteps() async {
    let e = makeEditor()
    e.currentTool = .effects
    let bar = e.effectsBar
    #expect(bar.fit(maxWidth: 600).height == BackdropBar.height(rows: 1))   // empty: Add Effect and a hint
    bar.add(.dither)
    #expect(e.editorDocument.effects.map(\.kind) == [.dither] && bar.chips.count == 1)
    #expect(bar.fit(maxWidth: 600).height == BackdropBar.height(rows: 2))   // the stack, then the dither's controls
    // A drag previews without an undo step; its release makes one.
    let steps = e.editorDocument.canUndo
    bar.sliders[0].setValueFromUser(4, final: false)
    #expect(e.editorDocument.effects[0].size == 1 && steps == e.editorDocument.canUndo)
    bar.sliders[0].setValueFromUser(4, final: true)
    #expect(e.editorDocument.effects[0].size == 4)
    bar.clear.performPress()
    #expect(e.editorDocument.effects.isEmpty)
    e.editorUndo(nil)
    #expect(e.editorDocument.effects.first?.size == 4)
    await settle(e)
}

// Round 16: focus and fade are effects like the rest: the canvas shows what the export draws.
@Test @MainActor func focusAndFadeOnTheCanvasMatchTheExport() async throws {
    let e = makeEditor()
    var focus = ImageEffect(.focus)
    focus.rect = CGRect(x: 50, y: 20, width: 50, height: 40)
    var fade = ImageEffect(.fade)
    fade.color = RGBAColor(r: 0.1, g: 0.1, b: 0.2, a: 1)
    e.scriptSetEffects([focus, fade])
    await settle(e)
    let shown = try #require(e.canvas.shownPicture)
    #expect(bytes(shown) == bytes(Exporter.picture(base: e.baseImage, document: e.editorDocument, scale: 1)))
    // One undo step takes both away.
    e.editorUndo(nil)
    await settle(e)
    #expect(e.editorDocument.effects.isEmpty)
}

// A finished background: the canvas's picture is the one the export draws, prepared off the main thread.
@Test @MainActor func aFinishedBackgroundOnTheCanvasIsTheExportsPicture() async throws {
    let e = makeEditor()
    e.scriptSetBackdrop(Backdrop(fill: .builtin("paper"), padding: 10, shadow: 0, backgroundFinish: BackgroundFinish(.halftone)))
    for _ in 0..<1000 where e.pictureLoad != nil { try? await Task.sleep(for: .milliseconds(10)) }
    let shown = try #require(e.canvas.wallpaper)
    guard case .ready(let exported) = e.exportPicture() else { Issue.record("still loading"); return }
    #expect(exported === shown)
    // Undo: back to no backdrop; redo finds the picture already prepared.
    e.editorUndo(nil)
    e.editorRedo(nil)
    #expect(e.pictureLoad == nil && e.canvas.wallpaper === shown)
}

// Review fix: Fade has three sliders; the bar used to keep controls for two and trapped on Fade.
// Every kind, added and then picked again (as opening Effects with it selected does), lays out
// with every control inside the bar, in light and dark, wide and narrow.
@Test @MainActor func theBarShowsEveryKindWithAllItsSlidersInside() async {
    #expect(EffectsBar.maxParameters == ImageEffect.Kind.allCases.map(\.parameters.count).max())
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        let e = makeEditor()
        e.currentTool = .effects
        let bar = e.effectsBar
        bar.appearance = NSAppearance(named: appearance)
        for kind in ImageEffect.Kind.allCases { bar.add(kind) }
        #expect(e.editorDocument.effects.map(\.kind) == ImageEffect.Kind.allCases)
        for kind in ImageEffect.Kind.allCases {
            // Picked again from scratch: a bar configured with this kind selected.
            let id = e.editorDocument.effects.first { $0.kind == kind }!.id
            bar.configure(e.editorDocument.effects, select: id)
            for width in [900.0, 600, 420] {
                let size = bar.fit(maxWidth: width)
                #expect(size.width <= width, "\(kind) at \(width)")
                bar.frame = CGRect(origin: .zero, size: size)
                bar.layoutSubtreeIfNeeded()
                bar.layout()
                let shown = bar.subviews.filter { !$0.isHidden }
                #expect(shown.allSatisfy { bar.bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) }, "\(kind) at \(width) clips")
                // One labelled slider per parameter, each showing its value.
                let sliders = bar.sliders.filter { !$0.isHidden }
                #expect(sliders.count == kind.parameters.count, "\(kind)")
                for (i, spec) in kind.parameters.enumerated() {
                    #expect(bar.valueLabels[i].text == spec.text(e.editorDocument.effects.first { $0.kind == kind }![spec.parameter]))
                }
            }
        }
        // Fade's third slider (Edge) edits the angle.
        let fade = e.editorDocument.effects.first { $0.kind == .fade }!
        bar.configure(e.editorDocument.effects, select: fade.id)
        bar.sliders[2].setValueFromUser(90, final: true)
        #expect(e.editorDocument.effects.first { $0.kind == .fade }?.angle == 90)
        await settle(e)
    }
}

// Review fix: a slider preview of a large image renders it smaller, and Focus's area (image
// pixels) has to shrink with it, or the sharp area jumps while dragging.
@Test @MainActor func aPreviewOfALargeImageKeepsFocusWhereTheFullRenderHasIt() async throws {
    var focus = ImageEffect(.focus)
    focus.set(.amount, 0)
    focus.set(.size, 80)   // only dims outside the area: easy to read
    focus.rect = CGRect(x: 2800, y: 2000, width: 800, height: 600)
    #expect(Render.effects([focus], scaledBy: 0.5)[0].rect == CGRect(x: 1400, y: 1000, width: 400, height: 300))
    #expect(Render.effects([focus], scaledBy: 1)[0].rect == focus.rect)

    // 12 MP, so the preview renders at about 4 MP (0.58×).
    let base = TestImages.solid(width: 4000, height: 3000, rgba: (255, 255, 255, 255))
    let pipeline = EffectsPipeline()
    var shown: CGImage?
    pipeline.onPicture = { shown = $0 }
    let frame = CGRect(x: 0, y: 0, width: 4000, height: 3000)
    pipeline.update(base: base, effects: [focus], scale: 1, frame: frame, interactive: true)
    for _ in 0..<1000 where pipeline.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
    let preview = try #require(shown)
    #expect(preview.width < 4000)
    let f = CGFloat(preview.width) / 4000
    // The area's middle stays white in the preview; a corner outside it is dimmed.
    let inside = try #require(PixelReader.color(preview, at: CGPoint(x: 3200 * f, y: 2300 * f)))
    let outside = try #require(PixelReader.color(preview, at: CGPoint(x: 100 * f, y: 100 * f)))
    #expect(inside.r > 240, "the focus area moved in the preview")
    #expect(outside.r < 200, "\(outside)")   // 80% dim, in linear light
}
