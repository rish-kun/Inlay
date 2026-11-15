# Snapline Phase 2 (Parity) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring Snapline to Shottr parity. Phase 2 adds:
- the remaining editor tools: ruler, backdrop, magnifier, add capture, blur/erase, highlighter, spotlight, counter and paste image
- arrow, fill and text variants
- shape handles, snapping and shape correction
- the colour picker and contrast
- OCR/QR
- pin windows
- scrolling capture
- window backgrounds
- the Advanced settings tab

All of it stays within the phase 1 budgets.

**Architecture:** This builds on phase 1's split, where a pure model drives the layers.
- New annotation kinds are value-type `Shape` cases. Their geometry and export drawing live in `Annotations`.
- Effects that read the base image (conceal, magnifier, pasted images) get it through a `RenderContext`. On screen they use one `CALayer` each whose contents come from the same functions.
- Three new targets:
  - `Recognition`: Vision OCR/QR.
  - `Pin`: pin windows.
  - `ScrollCapture`: a pure matcher and stitcher plus an SCStream session.

**Tech Stack:** Swift 6, AppKit, Core Animation, ScreenCaptureKit (`SCScreenshotManager`, plus `SCStream` for scrolling only), Vision's Swift API (`RecognizeTextRequest`, `DetectBarcodesRequest`), Accelerate (vImage blur), VideoToolbox (`VTCreateCGImageFromCVPixelBuffer`), Swift Testing. No third-party packages.

**Spec:** `docs/superpowers/specs/2026-11-14-shottr-clone-design.md`. Read sections 5, 6.3–6.7 and 7 (phase 2 row). The phase 1 plan's Global Constraints still apply in full: `docs/superpowers/plans/2026-11-14-snapline-phase1-core.md`.

## Global Constraints

- Everything in the phase 1 plan's Global Constraints still holds, in particular:
  - macOS 26 minimum, Swift 6 mode, zero dependencies
  - build output only under `~/Library/Caches/Snapline-build`; `make tidy` before every commit
  - SwiftPM only through `make`
  - perf lines logged at `.notice`
- **All UI is SnaplineUI.** No NSSegmentedControl, NSSlider, NSButton, NSPopUpButton, NSPopover or NSTextField chrome; no SF Symbols. New icons are `SLIcon` cases on the 20×20 grid with a 1.5 stroke. Controls use `SLTheme.controlAccent`; selection outlines use `SLTheme.accent` (#FF0C01).
- Budgets (spec §5) are unchanged:
  - idle ≤ 25 MB, idle CPU 0%
  - overlay ≤ 100 ms
  - editor open ≤ 200 ms
  - memory after closing the editor within 5 MB of idle
  - bundle ≤ 5 MB
- No repeating timers or event monitors while idle. One-shot timers are fine while a pin, the ruler or a scrolling session is visibly active.
- No full-image extra bitmaps in the editor. Effects are rendered only for their own rect. The magnifier shows the base image through `contentsRect` with no copy. The backdrop preview uses layers plus small (≤ 1600 px) prepared images.
- Shottr palette (annotations): `#FF0C01 #00A490 #00AFEE #1C2B41 #F7F4E7 #7758EF #FFDC2C #FA3C63`.
- Highlighter palette: `#FFF68D #F2FE01 #D8FF55 #DDF5C6 #ADF6FF #C2EAFE #E6E6FF #FFDAEF` (default `#FFF68D`).
- Toolbar order and keys (Shottr 1.9.3, from the user's screenshot), left to right:

  | Tool | Key |
  |---|---|
  | Select & Crop | V |
  | Arrow | A |
  | Text | T |
  | Ruler | 1 or 2 |
  | Rectangle | R |
  | Backdrop | K |
  | Freehand | D |
  | Magnifier | M |
  | Add Capture | — |
  | Blur/Erase | B |
  | Highlighter | H |
  | Spotlight | S |
  | Counter | C |
  | Oval | O |
  | Line | L |
  | Paste Image | — |

  Tooltips follow Shottr: "Arrow (A)", "Ruler (1 or 2)", "Blur/Erase (B)", and so on.
- Conceal modes, as Shottr names them: Blur, Pixelate, Erase, Pixelate Text, Erase Text.
- Default hotkeys: Recognize Text/QR is ⌃⌥⌘O. Scrolling, Scrolling (Up) and Manual Scrolling are unbound.
- Scrolling defaults: max height 20,000 px (range 1,000–200,000) and speed step 2 of 0–3, both shown in General as in Shottr.
- Accessibility permission is requested only when auto-scrolling is first used.
- Nothing new is written to disk. OCR, pins and scrolling keep everything in memory, and temporary strips are freed when a session ends.

## Review Focus

1. **Scrolling a page with a sticky header and footer that reaches its end.** The result has the header once at the top and the footer once at the bottom, with no repeated bands, and capture stops by itself after 3 frames with no movement. Tests: Task 15 `stitchesPageWithStickyHeaderAndFooter` and `endOfPageStopsAfterThreeStillFrames`.
2. **Blur or erase drawn partly outside the image, or across the crop edge.** The effect is clamped to the image, never crashes, and export matches the screen. Test: Task 7 `concealPatchClampsToImageBounds`.
3. **OCR when Vision's accurate model hangs, or the image has no text.** Recognition falls back to `.fast` after the timeout and reports "No text found". It never hangs the flow. Test: Task 6 `accurateTimeoutFallsBackToFast`.
4. **Backdrop on a Retina capture after cropping.** Padding is in points, so it doubles in pixels. Export size matches the layout, and clicks still land on the right image pixel with the backdrop offset. Tests: Task 12 `backdropLayoutScalesPaddingByCaptureScale` and `canvasMapsPointsThroughBackdropOffset`.
5. **A 1× image pasted into a 2× capture, or an added capture from another display.** It appears at the same on-screen size it had at the source and is never doubled. Test: Task 5 `insertedImageRectRespectsSourceScale`.

---

## File structure (new and changed)

```
Package.swift                                  + Recognition, Pin, ScrollCapture targets/tests
Sources/Annotations/  Annotation.swift (Shape cases, EditOp cases)  AnnotationStyle.swift (ArrowKind, FillMode.handDrawn, TextStyle, ConcealMode)
                      AnnotationGeometry.swift  AnnotationRenderer.swift  EditorDocument.swift  Exporter.swift
                      RenderContext.swift  AnnotationEditing.swift (handles/reshape)  HandDrawn.swift
                      Conceal.swift  ShapeRecognizer.swift  Backdrop.swift  BackdropRenderer.swift
Sources/Imaging/      ColorTools.swift (darkest/average/dominant pair)  Contrast.swift (WCAG/APCA)
                      RulerScanner.swift  EdgeSnapper.swift  WindowBackground.swift
Sources/Recognition/  Recognizer.swift
Sources/Pin/          PinWindowController.swift  PinManager.swift
Sources/ScrollCapture/ LumaProfile.swift  ScrollMatcher.swift  Stitcher.swift  ScrollSession.swift  ScrollHUD.swift
Sources/SnaplineUI/   SLIcon.swift (+icons)  SLSegmentedBar.swift (momentary items)  SLSlider.swift (new)
Sources/Editor/       Tool.swift  EditorToolbar.swift  OptionsBar.swift  BackdropBar.swift (new)  ToolController.swift
                      CanvasView.swift  AnnotationLayer.swift  HandlesLayer.swift (new)  RulerOverlay.swift (new)
                      EditorWindowController.swift (+ EditorWindowController+Keys.swift split)  MainMenu.swift  ThumbnailPanel.swift
Sources/AppShell/     Settings.swift  Hotkey.swift  AfterCapturePlan.swift  CaptureCoordinator.swift  StatusMenu.swift
                      AppDelegate.swift  GeneralSettingsPane.swift  HotkeysSettingsPane.swift  AdvancedSettingsPane.swift (new)
                      SettingsWindowController.swift  AccessibilityPrompt.swift (new)
```

Target dependencies added:
- `Recognition` → `Imaging` (Vision only)
- `Pin` → `Editor`, `SnaplineUI` (for `DragOutSession`, `Output`, `Toast`)
- `ScrollCapture` → `Capture`, `Imaging`, `SnaplineUI`
- `Editor` → also `Recognition` (for text-only conceal and the Copy Text command)
- `AppShell` → also `Recognition`, `Pin`, `ScrollCapture`

`EditorWindowController.swift` is already 450 lines. Keyboard handling moves to `EditorWindowController+Keys.swift` in Task 1, and later tasks add to the split files rather than growing one file.

---

### Task 1: Full toolbar, momentary items, tool model

**Files:**
- Modify: `Sources/Editor/Tool.swift`, `Sources/Editor/EditorToolbar.swift`, `Sources/SnaplineUI/SLSegmentedBar.swift`, `Sources/SnaplineUI/SLIcon.swift`, `Sources/Editor/EditorWindowController.swift`
- Create: `Sources/Editor/EditorWindowController+Keys.swift`, which takes over `handleKey`.
- Test: `Tests/EditorTests/ToolTests.swift`, `Tests/SnaplineUITests/SnaplineUITests.swift`

**Interfaces:**
- Produces:
  - `enum Tool: CaseIterable { case crop, arrow, text, ruler, rectangle, backdrop, freehand, magnifier, blur, highlighter, spotlight, counter, oval, line }`
  - `Tool.key: Character?` (nil for ruler); `Tool.title`; `Tool.toolTip`, e.g. `"Arrow (A)"`, `"Ruler (1 or 2)"`, `"Select & Crop (V)"`
  - `Tool.forKey(_:) -> Tool?`; `Tool.showsOptions` (false for `.crop`)
  - `enum ToolbarEntry: Equatable { case tool(Tool), addCapture, pasteImage }`
  - `EditorToolbar.entries: [ToolbarEntry]` in the Global Constraints order
  - `EditorToolbar.onAddCapture`, `EditorToolbar.onPasteImage: (() -> Void)?`
  - `SLSegmentedBar.Item(icon:toolTip:momentary: Bool = false)`. Clicking a momentary item in a `.selectOne` bar fires `onChange` without changing `selectedIndex`.
  - New `SLIcon` cases: `ruler, backdrop, magnifier, addCapture, blur, highlighter, spotlight, counter, pasteImage, ocr, arrowCurved, arrowDouble, arrowHand, fillHandDrawn, textPlain, textBackground, textOutline, pixelate, erase, pixelateText, eraseText, shapeRect, shapeOval, randomize, reverse, unitsPx, unitsPt`

- [ ] **Step 1: Write failing tests**
  - `ToolTests.toolbarOrderMatchesShottr`: map `EditorToolbar.entries` to strings and expect `["V","A","T","ruler","R","K","D","M","add","B","H","S","C","O","L","paste"]`.
  - `ToolTests.keysRoundTrip`: for every tool with a key, `Tool.forKey(key) == tool`. `Tool.forKey("1") == nil`, since 1 and 2 are handled as ruler keys.
  - `SnaplineUITests.momentaryItemDoesNotChangeSelection`: a `.selectOne` bar with items `[a, b(momentary)]` and `selectedIndex = 0`. `select(1, fromUser: true)` fires `onChange(1)`, and `selectedIndex` stays 0.
- [ ] **Step 2: Run `make test FILTER=ToolTests` and `FILTER=SnaplineUITests`.** Expected: FAIL.
- [ ] **Step 3: Implement.**
  - `SLSegmentedBar`: store per-item `momentary`. The click path checks it before setting `selectedIndex`. If no `select(_:fromUser:)` exists yet, add it as the test seam.
  - Draw the icons on the 20×20 grid, as in phase 1:
    - ruler: a ruler with ticks and "12" (Shottr shows a bracket ruler)
    - backdrop: a rounded square inside a square
    - magnifier: a lens with a handle
    - addCapture: a dashed square with "+"
    - blur: a drop
    - highlighter: a marker
    - spotlight: a dashed square with a circle
    - counter: a circled "1", drawn as a path
    - pasteImage: a photo frame with a mountain
    - ocr: a frame with corners around "a"
  - Remove the 520 pt minimum width. Set the editor window's `minSize.width` to the toolbar's leading fitting width + 40 (about 780).
  - The info stack hides zoom first, then size, then colour as the window narrows. Use `setVisibilityPriority` on the `NSStackView`.
  - Tools not implemented yet are disabled with `tools.setEnabled(false, at:)`. Each later task enables its own.
- [ ] **Step 4: Run tests.** Expected: PASS. Then run `make snapshot` and view `editor-snapshot.png`: the toolbar shows all 16 entries in order.
- [ ] **Step 5: Commit** `editor: full Shottr toolbar with momentary entries`.

### Task 2: Style variants and per-tool options bar

**Files:**
- Modify: `Sources/Annotations/AnnotationStyle.swift`, `Annotation.swift`, `AnnotationGeometry.swift`, `AnnotationRenderer.swift`, `Sources/Editor/OptionsBar.swift`, `Sources/Editor/AnnotationLayer.swift`, `Sources/Editor/ToolController.swift`
- Create: `Sources/Annotations/HandDrawn.swift`
- Test: `Tests/AnnotationsTests/StyleVariantTests.swift`, `Tests/EditorTests/OptionsBarTests.swift`

**Interfaces:**
- Produces:
  - `enum ArrowKind: String, Codable { case straight, curved, double, handDrawn }`
  - `FillMode` is now `{ none, handDrawn, translucent, opaque }`. `handDrawn` means an unfilled sketchy outline.
  - `enum TextStyle: String, Codable { case plain, background, outline }`
  - `AnnotationStyle` gains `arrow: ArrowKind = .straight` and `text: TextStyle = .plain`. The memberwise `init` keeps the old four parameters and adds these two with defaults.
  - `Shape.arrow(from: CGPoint, to: CGPoint, control: CGPoint?)`. A nil control means a straight arrow. All phase 1 pattern matches are updated.
  - `RGBAColor.highlighterPalette: [RGBAColor]` (8 colours, from Global Constraints).
  - `RGBAColor.prefersDarkText: Bool`: true when relative luminance > 0.6. Text on a background and counter digits use black when true and white otherwise.
  - `HandDrawn.path(_ path: CGPath, seed: UInt64, amplitude: CGFloat) -> CGPath`: deterministic jitter. The seed is the first 8 bytes of the annotation's UUID.
  - `OptionsBar.configure(tool:style:)` shows per tool:
    - arrow: colour, size, arrow kind (4), line style
    - line and freehand: colour, size, line style
    - rectangle and oval: colour, size, line style, fill (4: `fillNone`, `fillHandDrawn`, `fillTranslucent`, `fillOpaque`)
    - text: colour, size, text style (3)
    - The other tools are filled in by their own tasks.

- [ ] **Step 1: Write failing tests**
  - `curvedArrowHeadFollowsTangent`: an arrow from (0,0) to (100,0) with control (50,−50). The head's tip is at (100,0), and its base midpoint has y < 0, so the head points down-right along the curve.
  - `doubleArrowHasTwoHeads`: with `style.arrow = .double`, `fillPath`'s bounding box spans both ends: its minX ≤ from.x + 1 and its maxX ≥ to.x − 1.
  - `handDrawnIsDeterministic`: the same seed gives equal paths, and a different seed gives different ones.
  - `backgroundTextPicksContrastingInk`: `RGBAColor.palette[4].prefersDarkText == true` (#F7F4E7) and `palette[0].prefersDarkText == false`.
  - `textBackgroundBoundsIncludePadding`: with `text = .background`, the bounds are larger than with `.plain` by `0.3 × fontSize × scale` on each side.
  - `OptionsBarTests.arrowShowsArrowKinds`: after `configure(tool: .arrow, …)`, `arrowKind.isHidden == false` and `fill.isHidden == true`.
- [ ] **Step 2: Run** `make test FILTER=StyleVariantTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - Curved geometry is a quadratic Bézier from → control → to. The head direction is the tangent (to − control).
  - Text background is a rounded rect, radius 0.25 × fontSize, in the style colour, with the text in the contrasting ink.
  - Text outline is a white stroke 0.18 × fontSize wide, drawn under the coloured fill, using `CTFontCreatePathForGlyph` paths through `CTLineGetGlyphRuns`. Draw it in the renderer only; the text layer already draws through the renderer.
  - Hand-drawn:
    - Flatten the path to points every 6 px and jitter each perpendicular by `amplitude = max(1, strokeWidth × 0.6)` using a SplitMix64 seeded generator.
    - For closed shapes, draw two passes with seeds s and s+1, as a sketchy double line.
  - New tools default to `arrow = .straight` and `text = .plain`.
  - A curved arrow is created with its control at the chord midpoint offset by 0, so it looks straight; the user bends it with the handle from Task 3.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `annotations: arrow kinds, hand-drawn, text styles`.

### Task 3: Selection handles and reshaping

**Files:**
- Create: `Sources/Annotations/AnnotationEditing.swift`, `Sources/Editor/HandlesLayer.swift`
- Modify: `Sources/Editor/ToolController.swift`, `CanvasView.swift`, `EditorWindowController.swift`
- Test: `Tests/AnnotationsTests/AnnotationEditingTests.swift`, `Tests/EditorTests/ToolControllerTests.swift`

**Interfaces:**
- Produces:
  - `enum Handle: Hashable { case corner(Int), edge(Int), start, end, control }`. Corners and edges are numbered clockwise from the top-left or top.
  - `AnnotationEditing.handles(for: Annotation, scale: CGFloat) -> [(Handle, CGPoint)]`. Rect-like shapes (rect, oval, highlight, spotlight, conceal, image, magnifier as its bounding square) get 4 corners and 4 edges. Arrow and line get start and end. An arrow with `control != nil` or `arrow == .curved` also gets a control handle. Ruler gets start and end. Freehand, text and counter get none.
  - `AnnotationEditing.reshaped(_ a: Annotation, handle: Handle, to p: CGPoint, constrain: Bool) -> Annotation`. With `constrain`, rects stay square, lines snap to 45°, and an image corner frees its aspect ratio. Images keep their aspect ratio by default.
  - `AnnotationEditing.moved(_ a: Annotation, dx: CGFloat, dy: CGFloat) -> Annotation` moves here from `ToolController` and covers every shape.
  - `ToolController.mouseDown(_:shift:hit:handle: (Annotation, Handle)?)`. A gesture of kind `.reshaping` produces `.update(old:new:)` on mouse-up.
  - `CanvasView.setHandles(_ points: [CGPoint])`: 7 pt white squares with a 1 pt `SLTheme.accent` border, one `CAShapeLayer` for all of them, sized in points regardless of zoom.

- [ ] **Step 1: Write failing tests**
  - `dragRectCornerResizes`: rect (10,10,100,50) with `corner(2)` (bottom-right) dragged to (150,80) gives (10,10,140,70).
  - `dragPastOppositeEdgeNormalizes`: corner 0 dragged past corner 2 gives a standardized rect.
  - `arrowControlHandleBends`: the `.control` handle dragged to (50,−40) gives an arrow with `control == (50,−40)`.
  - `imageCornerKeepsAspect`: a 200×100 image rect with its corner dragged to change the width to 300 has height 150. With `constrain: true`, the height follows the pointer.
  - `ToolControllerTests.reshapeProducesUpdate`: mouseDown on a handle, drag, then mouseUp gives `.update` with the reshaped annotation.
- [ ] **Step 2: Run** `make test FILTER=AnnotationEditingTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - The window controller hit-tests handles of the selected annotation first, with a 6 pt tolerance (`6 × scale` px ÷ magnification), then annotations.
  - Handles show for the selection in every tool and update live during move and reshape.
  - The cursor over a handle is `.crosshair`; over a selected body it is `.openHand`.
- [ ] **Step 4: Run tests.** Expected: PASS. Run `make editortest`: open stays ≤ 200 ms.
- [ ] **Step 5: Commit** `editor: selection handles and reshaping`.

### Task 4: Highlighter, counter, spotlight

**Files:**
- Create: `Sources/Annotations/RenderContext.swift`
- Modify: `Annotation.swift`, `AnnotationGeometry.swift`, `AnnotationRenderer.swift`, `EditorDocument.swift`, `Exporter.swift`, `Sources/Editor/AnnotationLayer.swift`, `CanvasView.swift`, `ToolController.swift`, `OptionsBar.swift`, `EditorWindowController(+Keys).swift`
- Test: `Tests/AnnotationsTests/NewShapeTests.swift`, `Tests/AnnotationsTests/RendererTests.swift`

**Interfaces:**
- Produces:
  - New shapes: `Shape.highlight(CGRect)`, `Shape.counter(center: CGPoint, number: Int)` and `Shape.spotlight(CGRect, oval: Bool)`.
  - `EditOp.spotlightDarkness(old: Int, new: Int)`.
  - `EditorDocument`:
    - `spotlightDarkness: Int`, 1…9, default 5. The dim alpha is `darkness × 0.1`.
    - `nextCounterNumber: Int`: the highest counter number plus 1, starting at 1.
  - `RenderContext`:
    - `public struct RenderContext: Sendable { public var base: CGImage; public var assets: ImageAssets; public init(base:assets:) }`
    - `public final class ImageAssets: @unchecked Sendable { public init(); public func add(_ image: CGImage) -> UUID; public subscript(id: UUID) -> CGImage? }`, guarded by an `NSLock`.
  - `AnnotationRenderer.draw(_:in:scale:context: RenderContext?)`. Spotlights are not drawn per annotation.
  - `AnnotationRenderer.drawSpotlights(_ annotations: [Annotation], darkness: Int, imageRect: CGRect, in ctx: CGContext)`: one even-odd fill of the whole image with every spotlight hole.
  - `Exporter.render(base:document:scale:assets:)`: draws the base, then non-spotlight annotations in order, then the spotlight dim. The old signature forwards with empty assets.
  - Counter radius per size step, in points: `[9, 10, 12, 14, 17, 20, 26, 32]`. The digit is bold at 1.1 × radius, in the contrasting ink.
  - Highlighter: a rect filled with a highlighter colour using `.multiply` blend. On screen the layer uses `compositingFilter = "multiplyBlendMode"`.
  - `CanvasView` keeps one `spotlightLayer` (`CAShapeLayer`, even-odd), placed above the annotations and below the overlays. It is updated in `sync`.
  - `EditorWindowController.highlighterColor: RGBAColor` (default `#FFF68D`). The options bar shows the highlighter palette when the tool is `.highlighter`.

- [ ] **Step 1: Write failing tests**
  - `counterNumbersIncrement`: a document with counters 1 and 3 has `nextCounterNumber == 4`. An empty document gives 1.
  - `spotlightDimsOutsideOnly`: export a 100×100 white image with a spotlight at (25,25,50,50) and darkness 5. The pixel at (10,10) is about 128 (±3) and the pixel at (50,50) is 255.
  - `highlightMultiplies`: a highlight of #FFF68D over white gives #FFF68D. Over pure blue (0,0,255) it gives (0,0,141±2).
  - `counterBoundsCentered`: the counter's bounds are centred on its centre with radius `r × scale`.
  - `spotlightDarknessIsUndoable`: applying `.spotlightDarkness(old:5,new:8)` then undoing restores 5.
- [ ] **Step 2: Run** `make test FILTER=NewShapeTests`. Expected: FAIL.
- [ ] **Step 3: Implement the tools.**
  - Highlighter: H, drag a rect. Counter: C, a click places the next number. Spotlight: S, drag a rect, or an oval when the options bar's shape segment is oval.
  - With the spotlight tool active, keys 1–9 apply `.spotlightDarkness`.
  - Options bar:
    - highlighter: highlighter palette only
    - counter: colour and size
    - spotlight: rect/oval segment plus an `SLLabel` "1–9: darkness"
- [ ] **Step 4: Run tests.** Expected: PASS. Enable H, C and S in the toolbar.
- [ ] **Step 5: Commit** `editor: highlighter, counter, spotlight`.

### Task 5: Magnifier, paste image, add capture

**Files:**
- Modify: `Annotation.swift`, `AnnotationGeometry.swift`, `AnnotationRenderer.swift`, `Sources/Editor/AnnotationLayer.swift`, `EditorWindowController.swift`, `MainMenu.swift`, `Sources/AppShell/CaptureCoordinator.swift`
- Test: `Tests/AnnotationsTests/NewShapeTests.swift`, `Tests/EditorTests/InsertImageTests.swift`

**Interfaces:**
- Produces:
  - `Shape.magnifier(center: CGPoint, radius: CGFloat, zoom: CGFloat)`. The magnified source is the circle of `radius / zoom` around the same centre. Zoom per size step: `[1.5, 2, 2.5, 3, 4, 5, 6, 8]`, default step 1 (2×). The border is 2 pt in the style colour.
  - `Shape.image(asset: UUID, rect: CGRect)`.
  - `EditorActions.addCapture: @MainActor (@escaping @MainActor (CGImage, CGFloat) -> Void) -> Void`. The default is a no-op. The coordinator runs the area overlay without delivering the capture and calls back with (image, scale).
  - `EditorWindowController.insert(image: CGImage, sourceScale: CGFloat)`:
    - Adds `.image` centred in the visible canvas rect.
    - The pixel size is the image size × `scale / sourceScale`, scaled down to fit 80% of the crop rect if it is larger.
    - The image is added to `assets` and is undoable as `.add`.
  - `static EditorWindowController.insertedRect(imageSize: CGSize, sourceScale: CGFloat, docScale: CGFloat, center: CGPoint, limit: CGSize) -> CGRect` is pure and tested.
  - On screen:
    - magnifier: a `CALayer` with `contents = base` (no copy), `contentsRect` set to the source square in unit coordinates, and a circular mask
    - image: a `CALayer` with `contents = asset`
  - Paste: the toolbar entry and ⌘V (when no text is being edited) insert the clipboard image. With no image on the clipboard, an open panel lets the user pick a file.

- [ ] **Step 1: Write failing tests**
  - `insertedImageRectRespectsSourceScale`: a 200×100 image at sourceScale 1 into docScale 2 gives a 400×200 rect. At sourceScale 2 into docScale 2 it gives 200×100. A 4000×2000 image at scale 2 with limit 1000×1000 gives 1000×500.
  - `magnifierExportZooms`: a 100×100 image whose left half is black and right half white, with a magnifier at centre (50,50), radius 20, zoom 2. The exported pixel at (60,50) is white and the one at (40,50) is black, and the boundary falls at x≈50, so the source is mapped about the centre.
  - `imageAnnotationExports`: an asset whose red image is placed at (10,10,20,20) gives red at (20,20) in the export.
- [ ] **Step 2: Run** `make test FILTER=InsertImageTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** For add capture:
  - Order the editor window out, run `coordinator.captureAreaOnly()`, then order the window back in and make it key.
  - On cancel, the window simply returns.
- [ ] **Step 4: Run tests.** Expected: PASS. Enable M, Add Capture and Paste Image.
- [ ] **Step 5: Commit** `editor: magnifier, paste image, add capture`.

### Task 6: Recognition module (OCR and QR)

**Files:**
- Create: `Sources/Recognition/Recognizer.swift`, plus the `Package.swift` target and test target.
- Test: `Tests/RecognitionTests/RecognizerTests.swift`

**Interfaces:**
- Produces:
  - `public struct TextLine: Sendable, Equatable { public var text: String; public var box: CGRect; public init(text:box:) }`. The box is in image pixels, top-left origin.
  - `public struct RecognitionResult: Sendable { public var lines: [TextLine]; public var codes: [String]; public var isEmpty: Bool }`
  - `public enum Recognizer`:
    - `static func recognize(_ image: CGImage, language: String?, timeout: Duration = .seconds(5)) async -> RecognitionResult`. It runs `RecognizeTextRequest` (accurate, language correction on) and `DetectBarcodesRequest` together. If accurate exceeds the timeout, it cancels and reruns with `.fast`.
    - `static func wordBoxes(_ image: CGImage, in rect: CGRect) async -> [CGRect]`: fast level, one box per word via `candidate.boundingBox(for:)`, in image pixels, clipped to `rect`.
    - `static func joined(_ lines: [TextLine], removeLineBreaks: Bool) -> String`: lines in reading order (top to bottom, then left to right within 0.5 × line height). Removing breaks joins with a space and drops a trailing hyphen at a break.
    - `static var supportedLanguages: [String]`: BCP-47 codes from `RecognizeTextRequest().supportedRecognitionLanguages`, evaluated lazily.
  - Internal test seam: `static func withTimeout(_ timeout: Duration, primary: @Sendable () async -> RecognitionResult?, fallback: @Sendable () async -> RecognitionResult) async -> RecognitionResult`.

- [ ] **Step 1: Write failing tests**
  - `accurateTimeoutFallsBackToFast`: the primary sleeps 2 s and the timeout is 100 ms, so the fallback's result is returned in under 1 s.
  - `joinedOrdersLinesAndRemovesBreaks`: lines "world" at y = 0, x = 100 and "Hello" at y = 0, x = 0, then "next-" at y = 30 and "line" at y = 60. With breaks: "Hello world\nnext-\nline". Without: "Hello world nextline".
  - `recognizesRenderedText`: render "Snapline 2026" at 48 pt black on white into a 600×120 image with CoreText. The joined result contains "Snapline". Vision is local, so this runs in CI.
  - `findsNoTextInSolidImage`: a solid grey image gives `isEmpty == true`.
- [ ] **Step 2: Run** `make test FILTER=RecognizerTests`. Expected: FAIL.
- [ ] **Step 3: Implement** using the Vision Swift API (macOS 15+): `try await request.perform(on: cgImage, orientation: .up)`, and `observation.boundingBox.toImageCoordinates(size, origin: .upperLeft)`.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `recognition: Vision OCR and QR with fast fallback`.

### Task 7: Blur / pixelate / erase (incl. text-only)

**Files:**
- Create: `Sources/Annotations/Conceal.swift`
- Modify: `Annotation.swift`, `AnnotationGeometry.swift`, `AnnotationRenderer.swift`, `Sources/Editor/AnnotationLayer.swift`, `ToolController.swift`, `OptionsBar.swift`, `EditorWindowController.swift`
- Test: `Tests/AnnotationsTests/ConcealTests.swift`

**Interfaces:**
- Consumes: `Recognizer.wordBoxes` (Task 6) and `RenderContext` (Task 4).
- Produces:
  - `enum ConcealMode: String, Codable, CaseIterable { case blur, pixelate, erase, pixelateText, eraseText }`
  - `Shape.conceal(CGRect, mode: ConcealMode, regions: [CGRect])`. Regions are empty for the whole-rect modes and hold the word boxes, padded by 2 px, for the text modes.
  - `Conceal.patch(base: CGImage, rect: CGRect, mode: ConcealMode, regions: [CGRect], strength: Int) -> CGImage?`
    - Returns an image of `rect ∩ image bounds` pixels. For the text modes, pixels outside the regions are transparent.
    - Blur: `vImageTentConvolve_ARGB8888` over the rect plus a margin of the kernel radius (clamped to the image). Kernel = `(8 + strength × 6) | 1`, applied twice.
    - Pixelate: block size `6 + strength × 3` px. Draw at 1/block size, then scale up with `.none` interpolation.
    - Erase:
      - Read the 1-px border ring just outside the rect; inside the image, otherwise the inside edge.
      - Build a ≤64×64 grid where each cell is the average of a horizontal interpolation between the left and right border samples at that row and a vertical one between top and bottom at that column.
      - Scale the grid up with `.high` interpolation.
    - Erase Text: erase each word box independently using its own border.
  - The renderer draws the patch at `rect`. On screen the layer's `contents` is the same patch, computed at mouse-up and after a move or reshape (off the main thread through `Task.detached`, then set on the main actor).
  - The drag preview is a dashed outline with a 20% black fill.
  - Text modes with no words found show the toast "No text found in the selection" and add nothing.

- [ ] **Step 1: Write failing tests**
  - `concealPatchClampsToImageBounds`: a 100×100 base and rect (80,80,50,50) give a 20×20 patch. Rect (200,200,10,10) gives nil.
  - `pixelateMakesUniformBlocks`: noise base, pixelate strength 0 (block 6). Every pixel in a 6×6 block of the patch is equal.
  - `eraseFillsFromBorder`: a flat #3366CC image with a black square drawn at (40,40,20,20). Erase (40,40,20,20) gives patch pixels within ±2 of #3366CC.
  - `blurChangesNoiseButKeepsMean`: noise in, blur out. The variance drops by more than 50% and the mean stays within ±3.
  - `textModeLeavesGapsTransparent`: eraseText with one region (10,10,20,10) in rect (0,0,100,100). The patch pixel at (50,50) has alpha 0.
  - `exportMatchesPatch`: an exported conceal pixel equals the patch pixel.
- [ ] **Step 2: Run** `make test FILTER=ConcealTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - The options bar for B shows a 5-item conceal mode segment (blur, pixelate, erase, pixelateText, eraseText) and the size slider as strength.
  - The last mode used is remembered in `AnnotationStyle.conceal: ConcealMode = .blur`.
- [ ] **Step 4: Run tests.** Expected: PASS. Run `make editortest`; memory stays within budget after 10 blurs on a 5K image (add this loop to the self-test).
- [ ] **Step 5: Commit** `editor: blur, pixelate, erase and text-only conceal`.

### Task 8: Freehand shape correction and edge snapping

**Files:**
- Create: `Sources/Annotations/ShapeRecognizer.swift`, `Sources/Imaging/EdgeSnapper.swift`
- Modify: `Sources/Editor/CanvasView.swift` (timestamps), `ToolController.swift`, `EditorWindowController.swift`
- Test: `Tests/AnnotationsTests/ShapeRecognizerTests.swift`, `Tests/ImagingTests/EdgeSnapperTests.swift`

**Interfaces:**
- Produces:
  - `ShapeRecognizer.recognize(_ points: [CGPoint]) -> Shape?`
    - A line when the maximum deviation from the chord is < 4% of the chord length.
    - For a closed stroke (end gap < 20% of the path length), compare the mean residual against the bounding-box ellipse with the mean distance to the bounding rect, and pick the smaller one if it is < 6% of the box diagonal.
    - Otherwise nil.
  - Correction applies at mouse-up when the pointer has held still for 0.5 s or more before release (Notes-style).
    - `CanvasMouse.dragged(_, shift:, time: TimeInterval)` and `.up(_, time:)` carry `event.timestamp`.
    - The corrected shape keeps the freehand's style and becomes `.line`, `.rect` or `.oval`.
  - `EdgeSnapper.snap(_ rect: CGRect, in image: CGImage, radius: Int = 6) -> CGRect`
    - Each edge moves independently to the row or column within ±radius px with the strongest step: the mean |ΔRGB| between neighbouring lines, sampled along the edge's length.
    - It moves only if that step is ≥ 24 and at least 2× the step at the current position.
    - It reads only the bands around the edges, with `PixelReader.sample`.
  - `EdgeSnapper.floodBounds(at p: CGPoint, in image: CGImage, tolerance: Int = 12, limit: Int = 1600) -> CGRect?`: the bounding box of the 4-connected region whose colour is within tolerance of the seed, searched inside a window of at most `limit`×`limit` around p. Returns nil if the region touches the window edge or is smaller than 4×4.
  - Snapping applies on mouse-up to new rectangle, oval, highlight, spotlight, conceal and crop rects. Holding ⌘ while releasing skips it.
  - In Select & Crop, a click without a drag on empty space sets the pending crop to `floodBounds`, as Shottr's `floodfill-select` does.

- [ ] **Step 1: Write failing tests**
  - `recognizesWobblyLine`: points along y = 0.02x plus noise of ±1 over 200 px give `.line`.
  - `recognizesCircle`: 60 points on a circle of radius 50 with ±2 noise give `.oval` with a box of about 100×100 (±6).
  - `recognizesRectangle`: points along a 120×60 rectangle outline give `.rect`.
  - `scribbleStaysFreehand`: a zigzag gives nil.
  - `EdgeSnapperTests.snapsToPanelEdge`: `TestImages.flatUI` has a panel edge at a known x. A rect whose edge is 4 px off snaps exactly onto it; an edge 10 px off with radius 6 does not move.
  - `floodBoundsFindsPanel`: a click inside a 100×60 uniform panel returns its rect. A click on noise returns nil.
- [ ] **Step 2: Run** `make test FILTER=ShapeRecognizerTests` and `FILTER=EdgeSnapperTests`. Expected: FAIL.
- [ ] **Step 3: Implement**, reusing `PixelReader.sample` for the band reads. The flood fill uses a `[UInt8]` visited buffer over the window only.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `editor: shape correction, edge snapping, click-to-select`.

### Task 9: Resize presets and rasterize

**Files:**
- Modify: `EditorDocument.swift`, `Exporter.swift`, `Annotation.swift` (EditOp), `EditorWindowController.swift`, `CanvasView.swift` (`replaceImage`), `MainMenu.swift`
- Test: `Tests/AnnotationsTests/EditorDocumentTests.swift`, `Tests/AnnotationsTests/RendererTests.swift`

**Interfaces:**
- Produces:
  - `EditorDocument.outputScale: CGFloat` (default 1) and `EditOp.resize(old: CGFloat, new: CGFloat)`.
  - `Exporter` scales the final image by `outputScale` with `.high` interpolation.
  - The size readout shows `cropRect.size × outputScale`, or the backdrop size × `outputScale` after Task 12.
  - Menu Image ▸ Resize ▸ 25%, 33%, 50%, 100%, 200%, 400%. Selecting one applies `.resize`.
  - Image ▸ Rasterize (⌥⌘R):
    - Renders the full image (no crop, no backdrop, scale 1) with every annotation into a new base.
    - `CanvasView.replaceImage(_:)`.
    - Resets the document to `EditorDocument(imageSize:scale:)` with the same crop, backdrop and outputScale.
    - Clears undo and shows the toast "Rasterized — undo history cleared".
    - Kept deliberately non-undoable, because undo stores ops and never images.

- [ ] **Step 1: Write failing tests**
  - `resizeExportsScaledImage`: a 100×80 document with `.resize(old:1,new:0.5)` exports 50×40. Undo returns it to 100×80.
  - `rasterizeKeepsCropAndClearsUndo`: test through a pure helper, `EditorDocument.rasterized(keeping:) -> EditorDocument`. The result has empty annotations, the same cropRect and `canUndo == false`.
- [ ] **Step 2: Run** `make test FILTER=EditorDocumentTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `editor: resize presets and rasterize`.

### Task 10: Colour picker and contrast

**Files:**
- Create: `Sources/Imaging/ColorTools.swift`, `Sources/Imaging/Contrast.swift`
- Modify: `Sources/Imaging/PixelReader.swift` (optional native colour space), `EditorToolbar.swift`, `EditorWindowController+Keys.swift`, `EditorWindowController.swift`
- Test: `Tests/ImagingTests/ColorToolsTests.swift`, `Tests/ImagingTests/ContrastTests.swift`

**Interfaces:**
- Produces:
  - `ColorTools`:
    - `darkest(_ image: CGImage, around p: CGPoint, radius: Int = 10) -> RGBA8?`: the lowest luminance in a 20×20 px window.
    - `average(_ image: CGImage, in rect: CGRect) -> RGBA8?`: downsample to at most 64×64, then take the mean.
    - `dominantPair(_ image: CGImage, in rect: CGRect) -> (RGBA8, RGBA8)?`:
      - Quantise to 4 bits per channel on a ≤64×64 sample.
      - Keep the colours covering ≥ 2% of it.
      - Return the lightest and darkest of those by luminance, or nil if fewer than 2.
  - `Contrast`:
    - `wcag(_ a: RGBA8, _ b: RGBA8) -> Double`: (L1 + 0.05) / (L2 + 0.05) with sRGB relative luminance.
    - `apca(text: RGBA8, background: RGBA8) -> Double`: APCA-W3 0.0.98G-4g constants, returning Lc, signed.
  - `PixelReader.sample(_:pixelRect:convertToSRGB: Bool = true)`. When false, it draws into the image's own RGB space.
  - Keys:
    - Tab copies the hovered colour in `colorFormat`.
    - ⇧Tab copies `darkest` in that format.
    - C copies `average(pendingCrop)` only when the tool is `.crop` and a pending crop exists; otherwise C selects Counter.
    - Every copy shows a toast with the copied string.
  - A fourth readout, `contrastInfo` (`SLInfoItem`), is visible only while a Select & Crop selection exists. It shows "4.6:1" with the caption "WCAG contrast", or "Lc 62" with "APCA contrast", computed from `dominantPair`.
  - `EditorWindowController` gets `colorFormat: ColorFormat`, `contrastMode: ContrastMode` (`public enum ContrastMode: String, CaseIterable, Sendable { case wcag, apca }` in `Imaging/Contrast.swift`, so Settings can store it) and `convertsToSRGB: Bool` through a new `EditorPreferences` struct passed to `init`. It replaces the bare `escCopies` parameter and keeps `escCopies` inside.

- [ ] **Step 1: Write failing tests**
  - `wcagBlackOnWhiteIs21`: 21.0 ±0.01. `#777777` on white is 4.48 ±0.01.
  - `apcaKnownPairs`: black text on white is Lc 106.04 ±0.5. White text on black is −107.88 ±0.5. `#888888` on white is Lc 63.06 ±0.5.
  - `darkestFindsTextPixel`: a white image with one (20,20,20) pixel near p returns that pixel.
  - `averageOfHalfBlackHalfWhite`: about 128 ±2.
  - `dominantPairOfTextOnPanel`: a #F5F5F5 panel with #333333 text strokes covering about 10% gives (#F0F0F0-ish, #303030-ish) within the quantisation step.
- [ ] **Step 2: Run** `make test FILTER=ContrastTests` and `FILTER=ColorToolsTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `editor: colour picker formats, darkest/average, contrast readout`.

### Task 11: Ruler and imprint

**Files:**
- Create: `Sources/Imaging/RulerScanner.swift`, `Sources/Editor/RulerOverlay.swift`
- Modify: `Annotation.swift` (`Shape.ruler`), geometry and renderer, `CanvasView.swift` (`onKeyUp`), `EditorWindowController(+Keys).swift`, `OptionsBar.swift`
- Test: `Tests/ImagingTests/RulerScannerTests.swift`, `Tests/AnnotationsTests/NewShapeTests.swift`

**Interfaces:**
- Produces:
  - `enum RulerAxis { case horizontal, vertical }`
  - `RulerScanner.measure(_ image: CGImage, at p: CGPoint, axis: RulerAxis, threshold: Int = 28, maxSpan: Int = 4096) -> ClosedRange<Int>?`
    - Scans outward from p along the axis while each pixel's max-channel difference from p's colour is ≤ threshold.
    - Returns the inclusive pixel range of the run.
    - Reads one 1-px strip of at most 2 × maxSpan with `PixelReader.sample`.
  - `Shape.ruler(from: CGPoint, to: CGPoint, label: String)` is drawn as:
    - a 1.5 pt line with 6 pt end ticks in the style colour
    - a label pill at the midpoint, white text on the style colour
  - Ruler behaviour:
    - With the ruler tool, hovering shows a live measurement; the axis is horizontal until 2 is pressed and 1 switches back.
    - In any other tool, holding 1 or 2 shows it temporarily, and releasing the key hides it.
    - The arrow keys move the probe point by 1 px. The probe is the last mouse position.
    - A click with the ruler tool, or Return while a temporary ruler shows, imprints `.ruler` (undoable).
    - P toggles px/pt. The options bar for the ruler shows a px/pt segment and colour. The label is `"\(n) px"` or `"\(n/scale) pt"`, using `%g` formatting.
  - `RulerOverlay`: one `CAShapeLayer` plus a text layer inside the canvas content layer, updated inside a `CATransaction` with no actions.

- [ ] **Step 1: Write failing tests**
  - `measuresPanelWidth`: in `flatUI`, a probe inside a panel row returns exactly the panel's x-range.
  - `stopsAtImageEdge`: a uniform image returns 0...(width−1).
  - `rulerLabelFormats`: a span of 101 px at scale 2 gives "101 px" in px mode and "50.5 pt" in pt mode. Test the pure helper `RulerScanner.label(pixels:scale:points:)`.
- [ ] **Step 2: Run** `make test FILTER=RulerScannerTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS. Enable the ruler entry.
- [ ] **Step 5: Commit** `editor: ruler with imprint`.

### Task 12: Backdrop and window backgrounds

**Files:**
- Create: `Sources/Annotations/Backdrop.swift`, `Sources/Annotations/BackdropRenderer.swift`, `Sources/SnaplineUI/SLSlider.swift`, `Sources/Editor/BackdropBar.swift`, `Sources/Imaging/WindowBackground.swift`
- Modify: `EditorDocument.swift`, `Annotation.swift` (`EditOp.backdrop`), `Exporter.swift`, `CanvasView.swift`, `EditorWindowController.swift`, `Sources/AppShell/Settings.swift`, `CaptureCoordinator.swift`, `GeneralSettingsPane.swift`
- Test: `Tests/AnnotationsTests/BackdropTests.swift`, `Tests/EditorTests/CanvasViewTests.swift`, `Tests/ImagingTests/WindowBackgroundTests.swift`, `Tests/SnaplineUITests/SnaplineUITests.swift`

**Interfaces:**
- Produces:
  - The model:

    ```swift
    public struct Backdrop: Codable, Hashable, Sendable {
        public enum Fill: Codable, Hashable, Sendable {
            case solid(RGBAColor)
            case gradient(GradientKind, RGBAColor, RGBAColor)
            case mesh([RGBAColor])        // exactly 4, corners TL TR BL BR
            case wallpaper(blur: Double)  // the current desktop picture, 0...1 blur
        }
        public enum GradientKind: String, Codable, Sendable, CaseIterable { case vertical, diagonal, radial }
        public enum Aspect: String, Codable, Sendable, CaseIterable { case free, square, fourThree, threeTwo, sixteenNine, fourFive, socialCard, story }
        public var fill: Fill
        public var padding: CGFloat      // points, 0...200, default 48
        public var shadow: Double        // 0...1, default 0.5
        public var inset: CGFloat        // points, 0...60, default 0
        public var outerRadius: CGFloat  // points, 0...40, default 0
        public var innerRadius: CGFloat  // points, 0...40, default 10
        public var aspect: Aspect        // default .free
        public init(...)                 // all fields, with these defaults
        public static let presets: [Fill]
    }
    ```

    - The aspect ratios: square 1:1, fourThree 4:3, threeTwo 3:2, sixteenNine 16:9, fourFive 4:5, socialCard 1.91:1, story 9:16.
    - `presets` holds 12 entries: 8 two-colour diagonal gradients from Snapline's own pairs (pick pleasant, distinct pairs; no Shottr assets), 3 solids (#FFFFFF, #E9E9EB, #1C1C1E) and 1 `.wallpaper(blur: 0.5)`.
  - `EditorDocument.backdrop: Backdrop?` and `EditOp.backdrop(old: Backdrop?, new: Backdrop?)`.
  - `BackdropLayout`:
    - `public struct BackdropLayout: Equatable { public var canvas: CGSize; public var content: CGRect }`, in pixels.
    - `BackdropRenderer.layout(contentSize: CGSize, backdrop: Backdrop, scale: CGFloat) -> BackdropLayout`:
      - The content is the crop plus 2 × inset × scale.
      - The canvas is the content plus 2 × padding × scale.
      - Then the canvas grows along one axis, never shrinks, to reach the aspect ratio, with the content centred.
  - `BackdropRenderer.render(content: CGImage, backdrop: Backdrop, scale: CGFloat, wallpaper: CGImage?) -> CGImage?`, drawing in this order:
    1. the fill
    2. the shadow: black, alpha 0.5 × shadow, blur 40 × shadow × scale, y-offset 10 × shadow × scale
    3. the inset frame, a rounded rect filled with `ColorTools.average` of the image's 1-px border
    4. the image, clipped to innerRadius
    5. the whole canvas clipped to outerRadius, with transparent corners
  - `BackdropRenderer.preparedWallpaper(_ image: CGImage, maxSide: Int = 1600, blur: Double) -> CGImage`: downsample, then a vImage tent blur with radius `blur × 40`.
  - `Exporter` applies the backdrop after the crop and annotations and before `outputScale`.
  - `CanvasView`:
    - `setBackdrop(_ b: Backdrop?, wallpaper: CGImage?)` builds layers:
      - `backdropLayer` fill: `backgroundColor`, `CAGradientLayer` (`.axial` or `.radial`), or a 2×2 bitmap with `.linear` filtering for mesh.
      - `contentShadow` uses `shadowPath`.
      - An inset frame layer.
      - `contentLayer` gets `cornerRadius` and `masksToBounds`.
    - The canvas frame becomes `layout.canvas / scale`.
    - `imagePoint(fromView:)` and `viewRect(fromImage:)` subtract the content offset.
  - `SLSlider`:
    - `public final class SLSlider: SLControl { public var value: Double; public var range: ClosedRange<Double>; public var onChange: ((Double, _ final: Bool) -> Void)? }`
    - Shottr look: an accent-filled track up to a white knob. `final` is true on mouse-up.
  - `BackdropBar` (height 92 pt):
    - Row 1: preset swatches (24 pt each), a gradient kind `SLDropdown`, Randomize, Reverse, and Remove (`SLButton`, "Remove Backdrop").
    - Row 2: labelled sliders for Padding, Shadow, Inset, Corners (outer) and Image corners (inner), plus an Aspect `SLDropdown`.
    - Slider drags update a live preview; `final` applies one `.backdrop` op.
    - Randomize picks a random hue pair (HSB, s 0.55–0.8, b 0.85–1, hue gap 40–90°) and keeps the current kind. Reverse swaps the gradient colours.
  - The K tool:
    - Selecting it creates a backdrop from `Settings.lastBackdrop`, or `Backdrop.default` if there is none, when the document has none, and shows `BackdropBar` instead of `OptionsBar`.
    - Every change also saves `lastBackdrop`. `EditorActions.backdropChanged: (Backdrop) -> Void` carries it to `Settings`, since Editor doesn't import AppShell.
    - `EditorPreferences.lastBackdrop: Backdrop?` supplies the start value.
  - `WindowBackground.compose(window: CGImage, fill: WindowFill) -> CGImage?`, with `public enum WindowFill { case solid(RGBA8), image(CGImage) }`. The output has the same pixel size as `window`; the fill goes behind it, and the image fill is aspect-filled.
  - `Settings.WindowBackground` gains `.wallpaper` and `.solid`, plus `windowSolidColor: String` (hex, default "#E9E9EB").
    - Window captures with `.wallpaper` or `.solid` keep the shadow (`ignoreShadow: false`) and are composed.
    - The wallpaper comes from `NSWorkspace.shared.desktopImageURL(for: screen)`, loaded with `CGImageSourceCreateThumbnailAtIndex` at the window's max pixel side.
  - In General, the tile picker shows 4 tiles: Wallpaper, Transparent, Solid Color, Trim shadow. When Solid Color is selected, an `SLSwatch` appears after the section title and opens the backdrop solid palette.

- [ ] **Step 1: Write failing tests**
  - `backdropLayoutScalesPaddingByCaptureScale`: content 200×100, padding 48 and inset 0 at scale 2 give a 392×292 canvas with the content at (96,96). At scale 1 the canvas is 296×196.
  - `aspectGrowsShortSide`: content 200×100, padding 0, square gives a 200×200 canvas with the content at y = 50.
  - `renderedBackdropMatchesLayoutAndFill`: a red 100×50 content with `.solid(#0000FF)` and padding 10 at scale 1 has pixel (2,2) blue, pixel (60,35) red, and image size 120×70.
  - `outerRadiusMakesCornersTransparent`: outerRadius 20 gives alpha 0 at (0,0).
  - `canvasMapsPointsThroughBackdropOffset`: a `CanvasView` with a 100×100 image at scale 1 and a backdrop with padding 20. `imagePoint(fromView: (20, 120 − 20))` is (0,0).
  - `windowBackgroundSolidFillsTransparentPixels`: a window image with transparent margins composed with solid green has green at (0,0) and keeps the window pixels.
  - `SnaplineUITests.sliderReportsFinalOnMouseUp`: drive `setValueFromUser(_:final:)` and expect `onChange` to receive `final == true` once.
- [ ] **Step 2: Run** `make test FILTER=BackdropTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS.
  - `make snapshot` gains `--backdrop`, which writes `backdrop-snapshot.png`. Review it visually.
  - Run `make editortest`: open stays ≤ 200 ms and memory stays within budget with a backdrop on a 5K image.
- [ ] **Step 5: Commit** `editor: backdrop panel; window wallpaper and solid backgrounds`.

### Task 13: OCR flows and thumbnail buttons

**Files:**
- Modify: `Sources/AppShell/Hotkey.swift`, `AfterCapturePlan.swift`, `CaptureCoordinator.swift`, `AppDelegate.swift`, `StatusMenu.swift`, `Settings.swift`, `Sources/Editor/ThumbnailPanel.swift`, `EditorWindowController.swift`, `MainMenu.swift`
- Test: `Tests/AppShellTests/OCRFlowTests.swift`, `Tests/AppShellTests/HotkeyTests.swift`

**Interfaces:**
- Consumes: `Recognizer` (Task 6).
- Produces:
  - `Settings.defaultHotkeys[.ocr]` = ⌃⌥⌘O (keyCode `0x1F`). `registerHotkeys` no longer skips `.ocr`.
  - `Settings` gains:
    - `ocrLanguage: String?` (nil means automatic)
    - `ocrRemoveLineBreaks: Bool` (false)
    - `colorFormat: ColorFormat` (.hex)
    - `contrastMode: ContrastMode` (.wcag)
    - `convertToSRGB: Bool` (true)
    - `lastBackdrop: Backdrop?`
    - `scrollMaxHeight: Int` (20000)
    - `scrollSpeed: Int` (2)
  - `CaptureCoordinator.recognizeText()`: runs the area overlay. Then `OCRMessage.for(result:removeLineBreaks:) -> (copy: String?, toast: String)`, which is pure:
    - text → copy the joined text; toast "Copied text (N lines)"
    - only codes → copy the first code; toast "Copied QR code: <first 40 chars>"
    - text and codes → copy the text; toast "Copied text · QR code found"
    - nothing → no copy; toast "No text found"
  - `CaptureCoordinator.captureAreaOnly() async -> (CGImage, CGFloat)?`, used by OCR and Add Capture.
  - `ThumbnailActions` gains `ocr` and `pin`. The thumbnail buttons follow Shottr: Edit, Copy, Save, OCR, Pin.
    - Close moves to a 16 pt × badge at the card's top-left, shown on hover.
    - The card width grows from 202 to 236 so the 5 buttons fit at the same spacing.
  - Editor menu: Edit ▸ "Copy Text (OCR)" ⇧⌘T recognizes the pending selection, or the whole exported image without one.
  - Status menu: "Recognize Text/QR" with its hotkey, after "Delayed Screenshot".

- [ ] **Step 1: Write failing tests**
  - `ocrMessageCases`: one case for each of the four branches above, with exact strings.
  - `HotkeyTests.ocrHasDefault`: `Settings.defaultHotkeys[.ocr]?.displayString == "⌃⌥⌘O"`.
- [ ] **Step 2: Run** `make test FILTER=OCRFlowTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS. Run `make snapshot`: the thumbnail shows 5 buttons.
- [ ] **Step 5: Commit** `ocr: hotkey, menu, thumbnail and editor flows`.

### Task 14: Pin windows

**Files:**
- Create: `Sources/Pin/PinWindowController.swift`, `Sources/Pin/PinManager.swift`, plus the `Package.swift` target and `Tests/PinTests`.
- Modify: `CaptureCoordinator.swift`, `EditorToolbar.swift` (enable Pin), `EditorWindowController.swift` (`validateMenuItem`), `MainMenu.swift` (File ▸ Pin to Screen ⌘P)
- Test: `Tests/PinTests/PinTests.swift`

**Interfaces:**
- Produces:
  - `@MainActor public final class PinManager`:
    - `public static let shared`
    - `public func pin(_ image: CGImage, scale: CGFloat, at screenRect: CGRect?, edit: @escaping @MainActor (CGImage, CGFloat) -> Void)`
    - `public var count: Int`
  - `PinWindowController`:
    - A borderless `.floating` `NSPanel` (`.nonactivatingPanel`, `isMovableByWindowBackground`, `hasShadow`), with `collectionBehavior` `[.canJoinAllSpaces, .fullScreenAuxiliary]`.
    - It shows the image once as layer contents with a 1 px `SLTheme.cardBorder` border.
    - It opens at `screenRect` when given (the capture's own location), otherwise centred on the cursor's screen at 100% (point size = pixels / scale).
  - `PinWindowController.zoom(by delta: CGFloat, around p: CGPoint)`, clamped to 0.1–4.0.
    - Scrolling zooms around the cursor.
    - A zoom label ("150%", an `SLLabel` HUD pill) shows for 1 s through a one-shot `DispatchWorkItem`.
  - Hover toolbar: a top-right pill with drag-out, edit, copy and close (`SLIconButton`, 22 pt). It appears on `mouseEntered` and hides on `mouseExited`.
  - Right-click menu (`SLMenuPanel` in an `SLPopover`): Edit, Copy, 50%, 100%, 200%, Semi-transparent (checked, alpha 0.5), Close.
  - Esc and ⌘W close the key pin; double-click does nothing.
  - Pinning frees the pin's image when it closes. The manager keeps no image references after close.
  - Pure helper `PinGeometry.frame(imagePixels: CGSize, scale: CGFloat, zoom: CGFloat, anchor: CGPoint, oldFrame: CGRect) -> CGRect` keeps the anchor point fixed while zooming.

- [ ] **Step 1: Write failing tests**
  - `zoomKeepsAnchorFixed`: oldFrame (100,100,200,100) with the anchor at its centre, zoom 1 → 2, gives (0,50,400,200).
  - `zoomClamps`: zoom 10 is clamped to 4.
  - `pinFramePointsFromPixels`: a 400×200 px image at scale 2 and zoom 1 gives 200×100 pt.
- [ ] **Step 2: Run** `make test FILTER=PinTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Wire pinning from the editor (⌘P and the toolbar Pin) and from the thumbnail's Pin. The editor's pin uses the exported image and closes nothing.
- [ ] **Step 4: Run tests.** Expected: PASS. `make perf` idle memory is unchanged with no pins open.
- [ ] **Step 5: Commit** `pin: floating pins with zoom, hover toolbar and menu`.

### Task 15: Scroll matcher and stitcher (pure)

**Files:**
- Create: `Sources/ScrollCapture/LumaProfile.swift`, `ScrollMatcher.swift`, `Stitcher.swift`, plus the `Package.swift` target and `Tests/ScrollCaptureTests`.
- Modify: `Sources/TestSupport/TestImages.swift` (`page(width:height:seed:)` and `frames(...)`)
- Test: `Tests/ScrollCaptureTests/MatcherTests.swift`, `StitcherTests.swift`

**Interfaces:**
- Produces:
  - `public struct LumaProfile: Sendable { public let width: Int; public let height: Int; public let rows: [UInt8]; public let rowMeans: [Float]; public init(image: CGImage, columns: Int = 256) }`
    - `rows` is row-major, with `columns` samples per row taken at evenly spaced x.
  - `public struct ScrollMatch: Equatable, Sendable { public var shift: Int; public var stickyTop: Int; public var stickyBottom: Int; public var error: Double }`
    - `shift > 0` means the content moved up by `shift` rows; in Up mode, down.
  - `ScrollMatcher.match(previous: LumaProfile, current: LumaProfile, direction: ScrollDirection) -> ScrollMatch?`, with `public enum ScrollDirection { case down, up }`:
    1. **Sticky bands.** `stickyTop` and `stickyBottom` count the leading and trailing rows where both profiles are equal (mean abs diff ≤ 2). If every row is equal, return shift 0.
    2. **Coarse pass.** For every candidate shift 1…(h − sticky − 16), score the mean abs difference of `rowMeans` over the overlap of the moving band. Keep the best 5.
    3. **Fine pass.** Score each of the 5 on the full 256-column rows (mean abs diff). The best one wins if its error is ≤ 6 and the overlap is ≥ 16 rows; otherwise return nil.
  - `public final class Stitcher`:
    - `init(first: CGImage, direction: ScrollDirection)`
    - `func append(_ frame: CGImage, match: ScrollMatch) -> Bool` returns false when shift is 0. Each strip is copied with `ImageCopy.region`, never a `cropping` that would retain the frame.
    - `var height: Int`
    - `func composite(maxHeight: Int) -> CGImage?` lays out header (from the first frame), body strips in order, then footer (from the last frame), clamped to maxHeight, and frees the strips once it returns.
  - Test fixtures: `TestImages.page(width: 400, height: 3000, seed:)` generates a deterministic "web page" with text-like noise rows and blank gaps. `frames(page:viewport: 600, offsets:[...], stickyHeader: 40, stickyFooter: 30)` overlays a constant header and footer on each frame.

- [ ] **Step 1: Write failing tests**
  - `findsExactShift`: frames at offsets 0 and 237 give shift 237.
  - `findsShiftWithStickyBands`: the same with a header and footer gives shift 237, stickyTop 40 and stickyBottom 30.
  - `identicalFramesShiftZero`: identical frames give shift 0.
  - `unrelatedFramesReturnNil`: two different seeds give nil.
  - `upDirectionFindsShift`: frames at offsets 500 then 263 in `.up` give shift 237.
  - `stitchesPageWithStickyHeaderAndFooter`: frames at offsets 0, 250, 500, … up to the end. The composite equals the page's rows 0…end with the header once at the top and the footer once at the bottom. Compare via `PixelReader.sample` row checksums.
  - `compositeRespectsMaxHeight`: maxHeight 1000 gives height 1000.
  - `endOfPageStopsAfterThreeStillFrames`: a pure `ScrollProgress` (`record(_ match: ScrollMatch?) -> ScrollDecision { continue, stop(reason) }`) stops after 3 shift-0 matches (`.reachedEnd`), after 5 nil matches (`.lostTrack`), and when the height reaches the maximum (`.maxHeight`).
- [ ] **Step 2: Run** `make test FILTER=ScrollCaptureTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** For performance, the matcher must finish in under 15 ms for two 1600-row profiles; add a timing test with a 50 ms ceiling so CI noise doesn't fail it.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `scroll: luma-profile matcher and strip stitcher`.

### Task 16: Scrolling capture session and flows

**Files:**
- Create: `Sources/ScrollCapture/ScrollSession.swift`, `Sources/ScrollCapture/ScrollHUD.swift`, `Sources/AppShell/AccessibilityPrompt.swift`
- Modify: `Hotkey.swift` (`HotkeyAction` adds `scrolling, scrollingUp, manualScrolling`), `AfterCapturePlan.swift` (`CaptureKind` adds the same three, presented like area), `CaptureCoordinator.swift`, `StatusMenu.swift`, `AppDelegate.swift`, `HotkeyCenter.swift` (temporary Esc/Return registration)
- Test: `Tests/AppShellTests/AfterCapturePlanTests.swift`, plus a self-test hook `--scroll-selftest`

**Interfaces:**
- Consumes: Task 15 types.
- Produces:
  - `@MainActor public final class ScrollSession`:
    - `init(region: CGRect /*global CG points*/, display: DisplayInfo, mode: ScrollMode, maxHeight: Int, speed: Int)`, with `public enum ScrollMode { case auto(ScrollDirection), manual }`
    - `func run() async -> ScrollOutcome`, with `public enum ScrollOutcome { case image(CGImage, scale: CGFloat), cancelled, failed(String) }`
  - Frames:
    - An `SCStream` on the display with `sourceRect` set to the region in display points.
    - `width` and `height` set to the region in pixels, pixel format `kCVPixelFormatType_32BGRA`, `minimumFrameInterval` 1/30 s, `queueDepth` 3, `showsCursor` false.
    - The output handler is on a private serial queue. It converts a frame with `VTCreateCGImageFromCVPixelBuffer`, builds a `LumaProfile`, and drops the pixel buffer immediately.
  - Settling: a frame counts only once two consecutive frames have equal `rowMeans`, within 0.5 mean abs.
  - Auto mode:
    - Post a pixel scroll event with `CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: ±step, wheel2: 0, wheel3: 0)`, with its `location` at the region centre, to `.cgSessionEventTap`.
    - The step is `region.height × [0.3, 0.45, 0.6, 0.75][speed]` points. Wait for the frame to settle (with a 400 ms ceiling), then match.
  - Manual mode: match every settled frame.
  - Stop on any of:
    - `ScrollProgress` deciding to stop
    - Esc, which cancels
    - Return, or Done in the HUD, which finishes
    - Esc and Return come from `HotkeyCenter.registerTemporary`, Carbon, which needs no permission. They are unregistered when the session ends.
  - `ScrollHUD`:
    - A dashed `SLTheme.accent` border panel drawn 3 pt outside the region, so it is never in the frames. It is click-through.
    - A side panel (on the side with more room) with:
      - a live preview of downscaled strips: each strip is downsampled to 120 pt width when appended; the layers are stacked and scrolled to the bottom
      - "1,240 px", Done and Cancel (`SLButton`)
      - a status line ("Scroll the page…" for manual, "Scrolling…" for auto)
  - Flow:
    - `CaptureCoordinator.perform(.scrolling | .scrollingUp | .manualScrolling)` runs the area overlay (the region choice), then the session, then `deliver`.
    - Auto modes first check `AXIsProcessTrusted()`. If it is false, they call `AXIsProcessTrustedWithOptions` with the prompt once (remembered in UserDefaults) and show `AccessibilityPrompt`, a kit-drawn window with the copy below and two buttons, "Open System Settings" (the Privacy_Accessibility URL) and "Use Manual Scrolling":

      > Scrolling capture needs Accessibility permission to scroll for you. You can also scroll by hand with Manual Scrolling.
  - The status menu adds "Scrolling Capture", "Scrolling Capture (Up)" and "Manual Scrolling Capture" after "Capture Any Window", with their hotkeys.

- [ ] **Step 1: Write failing tests**
  - `AfterCapturePlanTests.scrollingKindsPresentLikeArea`: `.scrolling` with areaPresentation `.thumbnail` gives `.thumbnail`.
  - `HotkeyTests.newActionsAreUnboundByDefault`: `defaultHotkeys[.scrolling] == nil`.
- [ ] **Step 2: Run** `make test FILTER=AfterCapturePlanTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Add the `--scroll-selftest` hook (SNAPLINE_SELFTEST only) and `make scrolltest`:
  - It opens a test window holding a tall generated page in an `NSScrollView` and runs a manual-mode session.
  - The hook itself scrolls the scroll view programmatically by 237 pt per step.
  - It prints `scroll-height=<px> expected=<px> peak-mb=<footprint>`.
- [ ] **Step 4: Run tests.** Expected: PASS. Run `make scrolltest`: the height is within ±2 px of expected, and the footprint returns within 5 MB of its pre-session value 2 s after the result is released.
- [ ] **Step 5: Commit** `scroll: SCStream scrolling capture (auto, up, manual)`.

### Task 17: Advanced tab, General additions, Hotkeys rows

**Files:**
- Create: `Sources/AppShell/AdvancedSettingsPane.swift`
- Modify: `SettingsWindowController.swift` (third tab, `SLIcon.advanced`, a flask/sliders glyph), `GeneralSettingsPane.swift`, `HotkeysSettingsPane.swift`, `CaptureCoordinator.swift` (pass `EditorPreferences`)
- Test: `Tests/AppShellTests/SettingsPaneTests.swift`, `SettingsTests.swift`

**Interfaces:**
- Produces:
  - The Advanced pane uses the same 196 pt label column as General. Its rows:
    - "Color format": `SLDropdown` with HEX #FFC200, HEX FFC200, CSS rgba(255, 194, 0, 1), RGB 255, 194, 0
    - "Contrast": radio WCAG 2 / APCA
    - "Color space": checkbox "Convert colors to sRGB"
    - "Text recognition": `SLDropdown`, "Automatic" plus `Recognizer.supportedLanguages` shown with `Locale.current.localizedString(forIdentifier:)`
    - a line under it: checkbox "Remove line breaks"
    - "Scrolling capture": an Accessibility status label ("Allowed" or "Not allowed") plus `SLButton` "Open Settings…"
  - General gains a group after the folder group, as in the user's Shottr screenshot:
    - "Scrolling screenshot max height": `SLTextField` with digits only, clamped to 1000–200000 on commit, plus "px"
    - "Scrolling screenshot speed": `SLStepSlider(steps: 4)`
  - The Hotkeys pane gets rows for Recognize Text/QR, Scrolling Capture, Scrolling Capture (Up) and Manual Scrolling Capture.
  - `CaptureCoordinator` builds `EditorPreferences` from `Settings` for every editor.

- [ ] **Step 1: Write failing tests**
  - `SettingsTests.newDefaults`:
    - `colorFormat == .hex`, `contrastMode == .wcag`, `convertToSRGB == true`
    - `scrollMaxHeight == 20000`, `scrollSpeed == 2`
    - `ocrRemoveLineBreaks == false`, `windowBackground == .transparent`
  - `SettingsTests.maxHeightClamps`: setting 50 stores 1000, and setting 900000 stores 200000.
  - `SettingsPaneTests.advancedFormatDropdownMapsToSetting`: choosing index 2 sets `.cssRGBA`.
  - `SettingsPaneTests.backgroundTilesAreFour`: tile index 0 maps to `.wallpaper` and index 2 to `.solid`.
- [ ] **Step 2: Run** `make test FILTER=SettingsTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** Run `make settingsshot`, which now writes settings-0/1/2.png. View them.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit** `settings: advanced tab, scrolling options, new hotkeys`.

### Task 18: Performance check, review and phase 2 notes

**Files:**
- Modify: `scripts/perf-check.sh` (adds `make scrolltest` numbers), `docs/superpowers/plans/phase2-review-notes.md` (new), `README.md` (feature list)

- [ ] **Step 1:** Run:
  - `make test`: all pass, no warnings.
  - `make perf`: all PASS. Run this from a fresh build; the user's long-running instance must not be measured. Quit it first or launch the built copy by path.
  - `make editortest`, `make overlaytest`, `make scrolltest`, `make snapshot`, `make settingsshot`.
  - Compare the bundle size against the 5 MB budget.
- [ ] **Step 2:** Run a whole-branch code review with `/code-review high` on the phase 2 diff. Fix the confirmed findings, adding a regression test for each.
- [ ] **Step 3:** Write the numbers and a hands-on checklist into `phase2-review-notes.md`. One line per feature, for the user to try against Shottr.
- [ ] **Step 4: Commit** `phase 2: perf check, review fixes, notes`.

---

## Decisions recorded (made by the builder, per the user's autonomy instruction)

- **Text-only conceal modes:** Shottr names them "Pixelate Text" and "Erase Text" (from its binary's strings), so there is no "Blur Text". The spec's list is corrected to these.
- **Hand-drawn style:** it is a fill option, as in Shottr's `editorSetFill:` / `handdrawn`. It means an unfilled sketchy outline.
- **Contrast readout:** it measures the selection box, as Shottr does ("Contrast ratio within the selection box"), using the dominant light and dark colours.
- **Backdrop inset:** a frame in the screenshot's own edge colour, which balances uneven margins.
- **Rasterize:** not undoable, so no full images are ever kept in undo.
- **Blur:** vImage instead of Core Image, to avoid loading a Metal context into the editor.
- **Scrolling matching:** uses only row profiles with a coarse-to-fine search. Vision registration (spec §6.6) is left out unless the fixtures show it's needed.
- **Thumbnail:** Close becomes a hover badge so the five buttons match Shottr's card.
- **Uploading tab:** stays phase 3. The Settings tabs are General, Hotkeys, Advanced.

---

## Amendments after plan review (2026-11-15)

An independent review checked this plan against the SDK headers and the code. These corrections override the task text above where they conflict.

**Build and interface fixes**
- `Annotations` now depends on `Imaging` (Task 12 needs `ColorTools`). There is no cycle, because Imaging has no dependencies.
- Imaging's window compositor is named `WindowComposer`, so it can't collide with AppShell's `WindowBackground` enum.
- Each task adds the settings it uses:
  - Task 10 adds `colorFormat`, `contrastMode` and `convertToSRGB`.
  - Task 12 adds `lastBackdrop`, `windowSolidColor` and `Backdrop.default`, a static with the stated defaults and `.gradient(.diagonal, …)` from the first preset.
  - Task 13 adds the OCR settings.
  - Task 16 adds the scroll settings.
  - `captureAreaOnly()` moves into Task 5.
- Task 10 updates every `EditorWindowController.init` call site: `CaptureCoordinator.openEditor`, `SelfTest` and `EditorGestureTests`.
- Task 14 makes `DragOutSession` public.
- Task 16 uses `"AXTrustedCheckOptionPrompt" as CFString`, because Swift 6 rejects the global `kAXTrustedCheckOptionPrompt`.

**OCR (Task 6)**
- `withTimeout` races two unstructured tasks through a resume-once continuation (`OSAllocatedUnfairLock<Bool>`). It never waits for a hung Vision call to finish.
- The test's primary ignores cancellation: it awaits a `DispatchQueue.asyncAfter` continuation of 2 s.
- Languages are `Locale.Language`. "Automatic" sets `automaticallyDetectsLanguage = true`, and a chosen language is dropped when `.fast` doesn't support it.
- Barcodes run outside the text timeout, with `symbologies` limited to `[.qr, .aztec, .dataMatrix, .pdf417]`.
- `wordBoxes` uses `.accurate` under the same timeout. `.fast` misses small text, which would leak content the user meant to hide.

**Conceal (Task 7)**
- Signature: `Conceal.patch(source:rect:mode:regions:strength:scale:)`.
- The source is a small render of the rect plus a margin, containing the base and every annotation *below* the conceal in z-order, so pasted images are blurred too.
- Blur kernel: `((10 + strength × 6) × scale) | 1`. Pixelate block: `(6 + strength × 3) × scale` px. Pixelate scales up to `n × block` and then clips, so every block is uniform.
- vImage uses two buffers, one per pass.
- Erase is a real Coons patch, with the bilinear corner term subtracted.
- Text-mode regions are re-detected after a move or reshape. Patches are recomputed whenever the annotation value changes, including on undo and redo.
- Tests use top/bottom-asymmetric fixtures (`TestImages.topRowRed`) so a vertical flip can't pass.

**Snapping and recognition (Task 8)**
- `CanvasMouse.up` carries the modifier flags; ⌘ skips snapping.
- The snap radius is 6 pt × scale. Snapping is skipped for Shift-constrained shapes.
- Edge strength is the sum of the channel differences. A new fixture, `TestImages.panels`, provides high-contrast panels; `flatUI`'s 16-step neighbours are too subtle.
- `floodBounds`:
  - Reads one raw RGBA window of up to 1200×1200 (5.8 MB, transient) into its own buffer, without converting to `[RGBA8]`.
  - Click-to-select runs only when there's no pending crop; otherwise the click clears it, as today.
- `ShapeRecognizer`:
  - A stroke is closed when the end gap is < 15% of the bounding-box diagonal and the path length is 0.8–1.4× the fitted perimeter.
  - The maximum residual must be < 12%.
  - The hold detection allows 3 pt of movement.

**Colour (Task 10)**
- `dominantPair` returns each bucket's mean of the real pixels. APCA treats the larger bucket as the background.
- New `PixelReader.sample(_:pixelRect:fitting maxSide:)` downsamples a rect.

**Ruler and keys (Task 11)**
- Return imprints when a temporary ruler is showing; otherwise it commits the crop.
- Auto-repeat key-downs are ignored. The temporary ruler hides when the window resigns key.
- Digits set spotlight darkness only while the spotlight tool is active.

**Backdrop (Task 12)**
- A crop-sized clip layer carries `cornerRadius` (the content layer spans the whole image). `viewPoint(fromImage:)` also applies the offset.
- On screen, `shadowRadius` is half the CG blur value.
- Mesh gradients use one shared 64×64 bitmap, rendered by our own code for both screen and export.
- `Exporter` renders everything into one final context: content, then backdrop, then output scale. There are no intermediate full-size bitmaps.
- Output is capped at 100 MP, with a toast if a resize would exceed it.
- Wallpaper is decoded off the main thread and falls back to solid if it can't be decoded (dynamic or aerial wallpapers).
- Test fixes:
  - `canvasMapsPointsThroughBackdropOffset` expects image (0,0) at view (20, 120).
  - `renderedBackdropMatchesLayoutAndFill` uses shadow 0.
- On-screen multiply uses `compositingFilter`, checked in the snapshot. If the string form fails, use `CIFilter(name: "CIMultiplyBlendMode")`.
- The magnifier extends edge pixels at the image border in export, matching Core Animation.

**Add Capture (Task 5).** Recorded decision: the capture is inserted as a movable image object (Shottr's Add Capture), not appended to the canvas edge. Wait about 60 ms after `orderOut` so the editor isn't in the frozen frame.

**Memory**
- `ImageAssets.purge(keeping:)` runs on Rasterize. Deleting an image keeps its asset so undo still works.
- Stitcher: allocate the final context, draw each strip, then release it, so the peak is about 1× the result plus one strip. The result is capped at 800 MB of pixels.

**Hotkeys (Task 13).** `Settings.hotkeys` adds defaults for actions missing from a stored `knownHotkeyActions` set, so users with customised phase 1 hotkeys still get ⌃⌥⌘O. Actions they clear stay cleared.

**Pins (Task 14)**
- The panel subclass overrides `canBecomeKey` to true, so Esc and ⌘W reach it.
- Hover tracking uses `.activeAlways`.

**Scrolling (Tasks 15–16)**
- Matcher:
  - Requires texture: the overlap's row-mean variance must be above a floor.
  - Minimum overlap is 20% of the moving band.
  - Ties go to the larger overlap.
  - In auto mode, the search window is ±40% around the expected step.
  - Columns that stay static across both frames (fixed sidebars) are masked before scoring.
  - Sticky bands are the minimum over the first 3 matches, then fixed.
- `ScrollProgress`:
  - Auto mode counts scroll attempts with no movement, 3 meaning the end.
  - Manual mode never stops for stillness.
  - After a nil match in auto mode, scroll back half a step once.
- Manual mode matches both directions and appends only past the high-water mark.
- `ScrollSession` and stream:
  - Profiles come from the locked `CVPixelBuffer`. Only frames that get stitched are copied into their own bitmap.
  - A `.idle` frame status, or 250 ms without frames, counts as settled.
  - `sourceRect` is display-local, and the filter excludes Snapline's own windows. `colorSpaceName` is sRGB.
  - `CaptureService` gains `display(for id:) async -> SCDisplay?`.
  - Before auto-scrolling, warp the cursor to the region centre (`CGWarpMouseCursorPosition`). Scrolling down uses negative `wheel1`.
  - `ScrollSession` has `cancel()` and `finish()`. `HotkeyCenter.registerTemporary` uses IDs from 1000 up.
- Results taller than 16,384 px: `make scrolltest` checks that the editor, thumbnail and pin show a 20,000 px result. If not, the image layers split into strip sublayers backed by `cropping(to:)` (shared memory).
- The matcher timing test reads through unsafe buffers, with a 150 ms ceiling in debug builds.
