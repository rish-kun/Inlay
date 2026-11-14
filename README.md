# Snapline

A fast, lightweight, open-source screenshot tool for macOS, modelled on Shottr's
clean UI. Native Swift and AppKit, with no third-party dependencies and a
custom-drawn UI kit (`SnaplineUI`). It idles at about 15 MB with 0% CPU.

**Status:** phase 1 (core) is done:
- fullscreen, area, window, repeat-area and delayed capture
- a frozen-screen selection with a pixel loupe
- an editor with arrow, text, rectangle, freehand, oval, line and crop, plus undo and zoom
- copy, save and drag-out
- a post-capture thumbnail
- Settings

Phase 2 (more tools, OCR, pin, scrolling capture, backdrop) and phase 3
(library, S3 upload, URL scheme) are planned in
`docs/superpowers/specs/2026-11-14-shottr-clone-design.md`.

## Requirements

- macOS 26 or later
- Xcode 26 or later (Swift 6.2+)

## Build and run

```bash
make cert      # once: create the free self-signed "Snapline Dev" signing identity
make app       # build + sign → ~/Library/Caches/Snapline-build/Snapline.app
make run       # launch it
make install   # copy to /Applications (needed for Launch at Login)
make test      # unit tests
make clean     # delete all build output (~650 MB)
```

Build output never goes into the repository folder. `make tidy` deletes the `._*`
files that exFAT drives create.

### Why a self-signed certificate?

macOS ties the Screen Recording permission to the app's code signature. Ad-hoc
signing changes the signature on every build, so you'd have to grant the
permission again each time. A stable self-signed identity avoids that, and it's
free; no Apple Developer account is needed.

### First launch

1. Grant **Screen Recording** in System Settings → Privacy & Security →
   Screen & System Audio Recording, then relaunch Snapline.
2. macOS asks again roughly once a month. Every screenshot app gets this prompt.
3. A downloaded, unnotarized build needs **Open Anyway** in System Settings →
   Privacy & Security on its first launch.

## Default shortcuts

| Action | Shortcut |
|---|---|
| Fullscreen screenshot | ⇧⌘1 |
| Area capture | ⇧⌘2 |

In the editor:

| Key | Action |
|---|---|
| A, T, R, D, O, L, V | Arrow, Text, Rectangle, Freehand, Oval, Line, Crop |
| Tab | Copy the colour under the cursor |
| Esc | Copy and close |
| ⌘S | Save |
| ⌘Z | Undo |

Shottr uses the same capture shortcuts, so quit it (or change its shortcuts)
while using Snapline.

## Development checks

These targets build a separate `Snapline-selftest.app`. Its self-test hooks are
never compiled into the real app.

```bash
make bench          # raw capture latency per display
make overlaytest    # hotkey → frozen overlay latency
make editortest     # editor open time and memory
make snapshot       # screenshot of the editor UI → build cache
make settingsshot   # screenshots of Settings
make perf           # check the running app against the efficiency budgets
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
| `Sources/AppShell` | App lifecycle, hotkeys, settings, capture flows, menu bar |

## License

MIT. Snapline is an independent project; it contains no code or assets from
Shottr or any other app.
