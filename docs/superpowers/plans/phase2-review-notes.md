# Phase 2 review notes

Measured on the dev Mac (macOS 27, Apple Silicon), release builds, 2026-11-15. The Mac was
busy with other work during several runs (load average 2–6).

## Budgets (spec §5)

`make perf` on a freshly launched build (not the long-running installed copy):

| Check | Result | Budget |
|---|---|---|
| Idle footprint | 15 MB | ≤ 25 MB |
| Idle CPU | 0% | ≤ 0.1% |
| Bundle | 1.5 MB | ≤ 5 MB |
| Hotkey → frozen overlay | median 62 ms, max 77.5 ms | ≤ 100 ms |
| Editor open (4K capture) | 34–76 ms | ≤ 200 ms |

`make editortest` (4K capture; each run adds every annotation kind, 10 blurs of 600×400 px
and a backdrop, exports, then closes):
- **Memory:**
  - open 21–25 MB
  - annotated 29 MB
  - after close 24 MB (phase 1 was 20.5 MB)
- **Speed:**
  - 10 blurs 72–83 ms in total
  - export with backdrop 89–91 ms

`make ocrtest` (full 4K screen): 300 ms per recognition, and the app stays at 14 MB because
Vision runs in a short-lived helper process.

`make scrolltest` (8 × 237 pt programmatic steps, run twice): stitched height 4632 px,
exactly as expected, both times; peak 82 MB during stitching.

## Known overages and limits

- **Scrolling capture memory:** after the first scrolling capture the app sits at about
  31 MB (one-time cost of ScreenCaptureKit's streaming machinery; it doesn't grow with
  more captures). That is 6 MB over the 25 MB idle budget until the app is relaunched.
- **First OCR after a Vision cache eviction:** the accurate model recompiles (13–50 s
  measured). Until it's done, recognition uses the fast model (now tuned to find small
  text), and text-only blur waits for the accurate model rather than risk missing words.
- **Highlighter on dark backgrounds:** it's a multiply, as in export, so it barely shows on
  dark UI (correct, but worth knowing).

## Memory lessons (for later phases)

macOS 26's allocator keeps freed pages dirty. These patterns each left 10–100 MB behind
after an editor closed, until they were changed:
- Swift `[UInt8]` buffers for image work. Use `CGContext(data: nil)` or `mmap`.
- Image work on several background threads at once.
- Core Graphics shadows and transparency layers over full-size canvases.
- Rounded-rect clips over full-size canvases.
- `Data` copies of full captures.
- Per-frame allocations on a 30 fps capture queue.

## Hands-on checklist (needs a person at the keyboard)

Quit Shottr first; it uses the same hotkeys.

### Editor tools
- [ ] Toolbar matches Shottr's order; every tool's tooltip shows its key
- [ ] Arrow: straight, curved (drag the middle handle), double, hand-drawn
- [ ] Rectangle/oval fills: none, hand-drawn, translucent, opaque; drag handles to resize; Shift keeps squares
- [ ] Text: plain, on a background, outlined
- [ ] Highlighter (H) uses its own palette; Counter (C) numbers 1, 2, 3…; Spotlight (S) and keys 1–9
- [ ] Magnifier (M): drag out from the centre; the size slider sets the zoom
- [ ] Blur (B): blur, pixelate, erase, Pixelate Text, Erase Text (on a page of text)
- [ ] Paste Image (toolbar or ⌘V) and Add Capture (toolbar)
- [ ] Ruler: hold 1 or 2 over a panel; arrows nudge; Return imprints; P switches px/pt
- [ ] Freehand: draw a rough box, hold still, release → it becomes a rectangle
- [ ] Rectangles snap to edges in the screenshot; ⌘ while releasing doesn't
- [ ] Select & Crop: click inside a panel selects it; the contrast readout appears; C copies its average colour
- [ ] Tab / ⇧Tab copy colours in the format set under Advanced
- [ ] Image ▸ Resize 50% halves the export; Image ▸ Rasterize keeps the look and clears undo
- [ ] Backdrop (K): presets, gradient types, randomize, reverse, sliders, aspect, Remove; desktop picture fill

### Outside the editor
- [ ] ⌃⌥⌘O → select text → it's on the clipboard; a QR code's link is copied
- [ ] Thumbnail: Edit, Copy, Save, OCR, Pin; the × on hover closes it
- [ ] Pin: drag, scroll to zoom, hover toolbar, right-click menu, Semi-transparent, Esc
- [ ] Window capture on Wallpaper and on Solid Color (pick the colour next to the title)
- [ ] Scrolling Capture on a long web page (asks for Accessibility once); Esc cancels, Return finishes
- [ ] Manual Scrolling Capture: scroll by hand, then Done
- [ ] Scrolling Capture (Up) from the bottom of a page
- [ ] Settings → Advanced: each option changes the next capture or editor

## Notes

- 
