# Inlay

<img src="docs/icon.png" width="128" alt="Inlay icon">

A fast, lightweight, open-source screenshot tool for macOS, modelled on Shottr's
clean UI. Native Swift and AppKit, with no third-party dependencies and a
custom-drawn UI kit (`SnaplineUI`). It idles at about 15 MB with 0% CPU.

**Status:** phases 1 (core) and 2 (parity) are done:
- fullscreen, area, window, repeat-area, delayed and **scrolling** capture (auto, up, manual)
- a frozen-screen selection with a pixel loupe
- an editor with Shottr's full toolbar: select & crop, arrow (straight, curved, double,
  hand-drawn), text (plain, background, outline), ruler with imprint, rectangle and oval
  (hand-drawn, translucent and opaque fills), backdrop, freehand with shape correction,
  magnifier, add capture, blur/pixelate/erase (also text-only), highlighter, spotlight,
  counter, line and paste image; handles, edge snapping, resize presets and rasterize
- colour picking (Tab, ⇧Tab, C) in four formats, with WCAG/APCA contrast
- text and QR recognition (⌃⌥⌘O, in the thumbnail and editor)
- pinned screenshots, copy, save and drag-out, a post-capture thumbnail
- Settings: General, Hotkeys, Advanced; window backgrounds (wallpaper, transparent, solid, trim)

Phase 3 (library, S3 upload, URL scheme) is planned in
`docs/superpowers/specs/2026-11-14-shottr-clone-design.md`.

## Requirements

- macOS 26 or later
- Xcode 26 or later (Swift 6.2+)

## Build and run

```bash
make cert      # once: create the free self-signed "Snapline Dev" signing identity
make app       # build + sign → ~/Library/Caches/Snapline-build/Inlay.app
make run       # launch it
make install   # copy to /Applications as Inlay.app (needed for Launch at Login)
make test      # unit tests
make clean     # delete all build output (~650 MB)
```

Build output never goes into the repository folder (`INLAY_BUILD_DIR=...` puts it
elsewhere; the older `SNAPLINE_BUILD_DIR` still works). `make tidy` deletes the `._*`
files that exFAT drives create.

The app icon is an Icon Composer file, `Support/AppIcon.icon`, which `make app`
compiles with `actool` (Liquid Glass on macOS 26). Its artwork is drawn in code:
edit `scripts/make-icon.swift` and run `swift scripts/make-icon.swift` to redraw the
layers and the `docs/icon.png` preview.

### Formerly Snapline

Inlay was called Snapline. The bundle identifier (`dev.snapline.Snapline`) and the
signing identity ("Snapline Dev") keep the old name on purpose: macOS ties the
Screen Recording and Accessibility permissions to them, and settings, capture
history and Launch at Login go with the bundle identifier. An existing install
keeps all of these; `make install` replaces `/Applications/Snapline.app` with
`/Applications/Inlay.app`.

### Why a self-signed certificate?

macOS ties the Screen Recording permission to the app's code signature. Ad-hoc
signing changes the signature on every build, so you'd have to grant the
permission again each time. A stable self-signed identity avoids that, and it's
free; no Apple Developer account is needed.

### First launch

1. Grant **Screen Recording** in System Settings → Privacy & Security →
   Screen & System Audio Recording, then relaunch Inlay.
2. macOS asks again roughly once a month. Every screenshot app gets this prompt.
3. A downloaded, unnotarized build needs **Open Anyway** in System Settings →
   Privacy & Security on its first launch.

## Default shortcuts

| Action | Shortcut |
|---|---|
| Fullscreen screenshot | ⇧⌘1 |
| Area capture | ⇧⌘2 |
| Recognize Text/QR | ⌃⌥⌘O |

Scrolling captures have no default shortcut; set them in Settings → Hotkeys.
Automatic scrolling needs Accessibility permission (asked on first use); Manual
Scrolling Capture needs none. During a scrolling capture, Return finishes and Esc
cancels.

In the editor:

| Key | Action |
|---|---|
| V, A, T, R, K, D, M, B, H, S, C, O, L | Select & Crop, Arrow, Text, Rectangle, Backdrop, Freehand, Magnifier, Blur, Highlighter, Spotlight, Counter, Oval, Line |
| 1 / 2 (hold) | Horizontal / vertical ruler; Return or click imprints, P switches px/pt |
| 1–9 (Spotlight) | Spotlight darkness |
| Tab / ⇧Tab | Copy the colour under the cursor / the darkest colour near it |
| C (with a selection) | Copy the selection's average colour |
| ⌘P | Pin to screen |
| ⇧⌘T | Copy text (OCR) |
| Hold still, then release | Turn a freehand stroke into a line, rectangle or oval |
| ⌘ while releasing | Don't snap to edges |
| Esc | Copy and close |
| ⌘S | Save |
| ⌘Z | Undo |

Shottr uses the same capture shortcuts, so quit it (or change its shortcuts)
while using Inlay.

## Command line

`inlay` lets you, your scripts and coding agents (Claude Code, Codex, Gemini CLI…) take
screenshots, annotate them and export the result, through the running app. It's off until you
turn it on:

1. Settings ▸ Advanced ▸ Command line ▸ **Install Command-Line Tool**. This links
   `~/.local/bin/inlay` to the copy inside `Inlay.app` (no sudo) and turns on **Allow
   command-line control**. If `~/.local/bin` isn't on your `PATH`, the pane shows the line to add
   to `~/.zprofile`. From a terminal, `/Applications/Inlay.app/Contents/Helpers/inlay install`
   (or `make install-cli`) makes the same link, and `inlay uninstall` removes it.
2. Try it:

```bash
inlay status                                    # running? enabled? permissions?
inlay displays list                             # displays, their frames and scales
inlay capture window --app Safari --out ./shot.png
inlay doc add last arrow --from 40,60 --to 300,180
inlay doc export last --out ./final.png
```

Command-line work is quiet: no overlay, card, sound or focus change, only a small dot on the
menu-bar icon while a request runs (Settings can also notify you of each capture). `--show` opens a
document in the editor; `--interactive` lets you select on screen. Output is one JSON object;
`inlay describe` prints the whole command reference (`docs/agents/inlay-commands.json`), and
`inlay <noun> --help` the readable form.

**For agents:** [`docs/agents/inlay-skill.md`](docs/agents/inlay-skill.md) is an Agent Skills
`SKILL.md`. `inlay describe --skill --install claude` (or `codex`) copies it into that agent's skills
folder; for Gemini CLI, reference it from `GEMINI.md`. The app talks only over a socket in your
private temp folder; nothing listens on the network.

## Development checks

These targets build a separate `Inlay-selftest.app`. Its self-test hooks are
never compiled into the real app.

```bash
make bench          # raw capture latency per display
make overlaytest    # hotkey → frozen overlay latency
make editortest     # editor open time and memory, with every annotation kind, 10 blurs and a backdrop
make snapshot       # editor, backdrop, thumbnail and pin screenshots → build cache
make settingsshot   # screenshots of the three Settings tabs
make ocrtest        # text recognition time and app memory (OCR runs in a helper process)
make scrolltest     # scrolling capture of a generated page: stitched height and memory
make perf           # check the running app against the efficiency budgets
make clitest        # the inlay CLI end to end: capture, annotate, export, on its own socket
make cli-docs       # regenerate docs/agents/inlay-commands.json after changing the command table
```

## Layout

| Module | Contents |
|---|---|
| `Sources/SnaplineUI` | Shottr-style controls, theme and vector icons (AppKit, custom-drawn) |
| `Sources/Capture` | ScreenCaptureKit capture, display geometry, permissions |
| `Sources/Overlay` | Frozen-screen selection overlay and loupe |
| `Sources/Annotations` | Annotation model, undo, geometry, renderer, exporter |
| `Sources/Editor` | Editor window, canvas, tools, output (copy, save, drag, thumbnail, toast) |
| `Sources/Imaging` | Pixel reading, colour formats, file naming, encoding, saving |
| `Sources/AppShell` | App lifecycle, hotkeys, settings, capture flows, menu bar, the CLI server and installer |
| `Sources/InlayProtocol` | The CLI's command table, wire format and JSON (Foundation-free; shared by app and CLI) |
| `Sources/InlayCLI` | The `inlay` command (bundled as `Inlay.app/Contents/Helpers/inlay`) |

## License

MIT. Inlay is an independent project; it contains no code or assets from
Shottr or any other app.
