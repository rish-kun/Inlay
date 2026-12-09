<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/icon-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/media/icon-light.png">
    <img src="docs/media/icon-light.png" width="112" height="112" alt="Inlay icon">
  </picture>

  <h1>Inlay</h1>

  <p>A free, open-source screenshot tool for macOS — calm, fast, and built to stay out of your way.</p>

  <p>
    <a href="https://rish-kun.github.io/Inlay/">Website</a> ·
    <a href="https://github.com/rish-kun/Inlay/releases/latest">Download latest release</a> ·
    <a href="docs/agents/inlay-skill.md">Agent skill</a>
  </p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/editor-r15-styles.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/media/editor-light-r15-styles.png">
  <img src="docs/media/editor-light-r15-styles.png" alt="Inlay annotation editor">
</picture>

Inlay is a student-built alternative to paid macOS screenshot apps, inspired by Shottr and CleanShot X. It weighs about 5 MB, uses around 25 MB of memory, and takes no CPU when idle.

## What it does

- **Capture anything** — area, window (with or without shadow), fullscreen, scrolling (automatic or manual), and repeat last area. Press `⇧⌘6` for the All-in-One bar with a self-timer, and optionally hide desktop icons while capturing.
- **Floating post-capture card** — recent shots stack neatly in the corner. Hover to Copy or Save, swipe away to dismiss, drag an image straight into any app, or pin screenshots on top of everything.
- **Annotation editor** — straight, curved, and double arrows; plain, outlined, and pill text; rectangles and ovals (outline or filled); highlighter, spotlight, numbered counters, blur and pixelate (including blur text only), magnifier, ruler, freehand, crop, and rotate. Copy or Save closes the editor automatically, and everything adapts to light and dark mode.
- **Backdrop** — frame captures with gradient presets, solid colours, your wallpaper, or your own image, in aspect ratios like 16:9 and 1:1.
- **Text, QR, and colour tools** — recognize text (OCR) and QR codes, pick colours in HEX, RGB, or OKLCH, and restore your last captures whenever you need them back.

![All-in-One capture bar with self-timer and pixel loupe](docs/media/modebar-timer-light-on-white.png)

| Floating card stack | Pinned on top |
| :---: | :---: |
| ![Floating post-capture card stack](docs/media/card-dark-stack-hover.png) | ![Pinned screenshot floating on top of other windows](docs/media/pin-dark.png) |

![Backdrop editor with mesh gradient and aspect ratio controls](docs/media/editor-dark-r15-backdrop.png)

## Default shortcuts

| Action | Shortcut |
| --- | --- |
| All-in-One capture | `⇧⌘6` |
| Fullscreen screenshot | `⇧⌘1` |
| Area capture | `⇧⌘2` |
| Recognize text or QR | `⌃⌥⌘O` |

Change any shortcut — or add ones for scrolling and window capture — in **Settings ▸ Hotkeys**.

## For AI agents

The `inlay` command lets ChatGPT, Claude, Gemini, or any agent take and edit screenshots through the running app. Agents can list screens and their sizes, capture an area between two points on a given display, capture another app's window in the background without bringing it forward (even if it's covered), annotate, preview, export, and run OCR.

Command-line work is quiet by default — no flashes, sounds, or focus changes while you work, just a small dot on the menu-bar icon while a command runs.

It stays off until you turn it on:

1. Open **Settings ▸ Advanced ▸ Command line**.
2. Turn on **Allow command-line control** and click **Install Command-Line Tool** (puts `inlay` in `~/.local/bin`).

```sh
inlay displays list
inlay capture area --display 1 --from 100,100 --to 900,600
inlay windows list
inlay capture window --app Safari
inlay doc add d1 arrow --from 120,80 --to 300,200
inlay doc export d1 --out ~/Desktop/shot.png
```

Run `inlay describe` to list every command, or `inlay describe --skill` to print a ready-made skill file for agents (also in [`docs/agents/inlay-skill.md`](docs/agents/inlay-skill.md), or install it with `inlay describe --skill --install claude` / `codex`).

## Install

Requires **macOS 26 (Tahoe)** or later.

1. Download `Inlay.zip` from the [latest release](https://github.com/rish-kun/Inlay/releases/latest), unzip it, and drag **Inlay** into **Applications**.
2. Because Inlay is a free project and isn't notarized by Apple, open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway** (or right-click **Inlay** and choose **Open**).
3. Grant **Screen Recording** when asked. Optionally grant **Accessibility** for automatic scrolling capture and a few keyboard extras.

**Build from source:** with Xcode installed, run `make cert` once to create a local signing certificate, then `make install`.

## License

MIT License — see [LICENSE](LICENSE).

<sub>Formerly Snapline.</sub>
