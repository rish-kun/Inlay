<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/icon-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/media/icon-light.png">
    <img src="docs/media/icon-light.png" width="112" height="112" alt="Inlay icon">
  </picture>

  <h1>Inlay</h1>

  <p><strong>Capture, mark up, get back to work.</strong></p>

  <p>A free, open-source screenshot app for Mac: area, window and scrolling screenshots, screen recording, annotation, blur and text recognition (OCR). Quick for you, and ready for your AI agents.</p>

  <p>
    <a href="https://rish-kun.github.io/Inlay/"><strong>Website</strong></a> ·
    <a href="https://github.com/rish-kun/Inlay/releases/latest"><strong>Download</strong></a> ·
    <a href="docs/agents/inlay-skill.md"><strong>Agent skill</strong></a>
  </p>

  <p><sub>Free and open source · macOS 26+ · MIT License</sub></p>

  <a href="https://rish-kun.github.io/Inlay/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="site/assets/demo-dark.jpg">
      <source media="(prefers-color-scheme: light)" srcset="site/assets/demo-light.jpg">
      <img src="site/assets/demo-light.jpg" width="840" alt="Inlay editor with an annotated settings page, a blurred API key, a gradient backdrop and a Copied notice">
    </picture>
  </a>

  <p><sub><a href="https://rish-kun.github.io/Inlay/">Watch the demo video on the website</a></sub></p>
</div>

Inlay is a student-built alternative to paid macOS screenshot apps, inspired by Shottr and CleanShot X. It weighs about 8 MB, uses around 25 MB of memory, takes no CPU at idle, and makes no network connections unless you browse Unsplash for a background.

## What it does

- **Capture**: area, window (with or without shadow), fullscreen, scrolling (automatic or manual), and repeat last area. Press `⇧⌘6` for the All-in-One bar with a self-timer, and optionally hide desktop icons while capturing. If automatic scrolling needs Accessibility, Inlay says so clearly and gives you a button to open the setting.
- **Record**: record an area, a window or the whole screen to MP4 with `⇧⌘7`, or with **Record** in the All-in-One bar. Show the pointer, click highlights and the shortcuts you press, and add microphone or system sound if you like. A small control pill stays out of the video. Trim afterwards and export as MP4 or GIF.
- **Animate**: choose **File ▸ Export Animation…** to save a short MP4 or GIF. Zoom in gently and show annotations one at a time. The opening shows what’s under any blur or redaction.
- **Annotate**: straight, curved and double arrows; plain, outlined and pill text; rectangles and ovals (outline or filled); highlighter, spotlight, numbered counters, blur and pixelate (including blur text only), magnifier, ruler, freehand, crop, rotate and Backdrop (gradient presets, solid colours, your wallpaper or your own image, in aspect ratios like 16:9 and 1:1). Copy or Save closes the editor automatically, and everything adapts to light and dark mode.
- **Redact**: one click finds and hides email addresses, phone numbers, card numbers, API keys and tokens, IP addresses and more, all on your Mac. Review what was hidden, undo it, or have Inlay redact automatically before you copy or save.
- **Layouts**: combine several captures into one image as a grid, masonry (great for a collage of tweets), row, column, fanned stack or set of devices. Start from **Combine** on the capture cards or **New Layout…** in the menu bar.
- **Effects**: motion blur, grain, dither, halftone, colour fringe and vignette, plus Focus (blur everything except one area) and Fade (dissolve toward an edge). They never change the original, you can undo them, and arrows and text stay sharp.
- **Device frames**: show captures on a laptop, phone, tablet, display or browser window, alone or together (a laptop with a phone in front, a staircase of phones), with tilt and perspective.
- **Zoom callouts**: magnify a detail in a glass loupe or a lens beside it, or lift a card out of the screenshot.
- **Photo backgrounds and finishes**: use a built-in scene, your own photo or one from Unsplash. Print the background as a risograph, newsprint or halftone, repaint it in oil, watercolour or ink, or set it behind fluted glass. The finish never touches your screenshot.
- **Per-app styles**: Inlay learns the backdrop and effects you use for each app and starts the next capture from that app the same way, with Undo. Pin or forget styles in Settings.
- **Guides**: turn a series of captures into a numbered how-to with captions, then export it as one image, Markdown or a PDF.
- **Store images**: make exact-size App Store and social images with a headline, a device and your brand kit (colours, logo, font and watermark).
- **Before and after**: compare two captures side by side, with a slider, or with the changes highlighted.
- **Share and pin**: recent shots stack neatly on a floating corner card. Hover to Copy or Save, swipe away to dismiss, drag an image straight into any app, or pin screenshots on top of everything.
- **See-through pins**: make a pinned screenshot transparent and click-through to lay a design over the real app and check alignment. Nudge it, lock it in place, or switch on a difference view.
- **Text, QR and colour**: recognize text (OCR) and QR codes, pick colours in HEX, RGB or OKLCH, and restore your last captures whenever you need them back.
- **A calm start**: a short welcome guide takes you through the permissions. Each one turns green the moment you allow it, and the guide ends with your shortcuts and a first capture. Open it again any time from **Welcome Guide…** in the menu bar.
- **Haptics**: on a Force Touch trackpad, you feel a light tap when a selection snaps onto a window or an edge. You can turn it off in Settings.

<table align="center">
  <tr>
    <td align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="site/assets/annotate-markup-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="site/assets/annotate-markup.png">
        <img src="site/assets/annotate-markup.png" width="400" alt="Annotated settings page with numbered steps, a red Rotate this key pill and an arrow pointing to Regenerate">
      </picture>
      <br><sub>Arrows, labels and numbered steps</sub>
    </td>
    <td align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="site/assets/annotate-backdrop-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="site/assets/annotate-backdrop.png">
        <img src="site/assets/annotate-backdrop.png" width="400" alt="Finished screenshot framed on a gradient backdrop with rounded corners">
      </picture>
      <br><sub>Framed on a Backdrop gradient</sub>
    </td>
  </tr>
</table>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/annotate-redact-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="site/assets/annotate-redact.png">
    <img src="site/assets/annotate-redact.png" width="640" alt="Close-up showing only the API key blurred while the surrounding interface stays sharp">
  </picture>
  <br><sub>Text-only blur hides sensitive details without smudging the layout</sub>
</p>

## For AI agents

The `inlay` command lets Claude Code, Codex, Gemini CLI, Cursor, or any agent that runs commands on your Mac, take and edit screenshots through the running app. An agent that only runs in the cloud can't reach it. An agent can list your screens and their sizes, capture an area between two points, capture another app's window in the background without bringing it forward (even when it is covered), annotate, preview its own work, export and run OCR. Layouts, effects, device frames, zoom callouts, photo backgrounds and per-app styles all work from `inlay` too. So do recording, redaction, see-through pins, guides and store images, and an agent can check its own UI changes with `inlay diff` and `inlay capture after`.

### Get your agent using it

1. Open **Settings ▸ Advanced ▸ Command line**, turn on **Allow command-line control**, and click **Install Command-Line Tool** (it links `inlay` into `~/.local/bin`). If Settings shows a PATH line, copy it into your shell profile, then reopen your agent's terminal.
2. Claude Code and Codex get the skill by themselves: Inlay installs it into their skills folders and keeps it up to date with each update (you can turn this off in the same place). For another agent, paste the output of `inlay describe --skill` into it, or write the skill into its skills folder with `inlay describe --skill --install claude --dir DIR` (also in [`skills/inlay`](skills/inlay/SKILL.md) and [`docs/agents/inlay-skill.md`](docs/agents/inlay-skill.md)).
3. Just ask. For example: *"Take a screenshot of the Figma window, blur the email and save it to my Desktop."*

### You stay in control

- **Off by default**: nothing runs until you turn it on, and one switch turns it off again.
- **Local only**: only your Mac user account can connect, never over the network, and there's no account. Nothing goes online unless you or your agent pick an Unsplash background.
- **Quiet**: no flashes, sounds or focus changes while you work. A small dot on the menu-bar icon shows when an agent is working, and you can turn on an optional notification for every capture in Settings.

```sh
inlay displays list
inlay capture area --display 1 --from 100,100 --to 900,600
inlay windows list --app Safari
inlay capture window --app Safari            # or --window-id 4242
inlay ocr --doc last
inlay doc add last arrow --from 120,80 --to 300,200
inlay doc preview last --labels --grid 200 --out ./check.png
inlay doc export last --out ~/Desktop/shot.png
inlay animate --out ./steps.mp4
```

The newer features work the same way. Here `d1`, `d2` and so on are the documents your captures return:

```sh
inlay layout --doc d1,d2,d3,d4,d5 --kind masonry --columns 3 --gap 24 --padding 64 \
  --radius 16 --shadow 0.35 --background monterey
inlay mockup --doc d1 --doc d2 --out ./devices.png
inlay doc effect d1 grain --amount 35 --size 1.5
inlay doc add d1 magnifier --source 812,402,96,22 --zoom 2.5
inlay doc backdrop d1 --background builtin:ridges --background-finish risograph
inlay prefs list
```

Recording, redaction, see-through pins, before and after, guides and store images:

```sh
inlay record start --rect 100,120,1280,720 --clicks
inlay record stop --out ./demo.mp4 --gif --gif-width 480
inlay doc redact d1
inlay doc pin d1 --opacity 0.5 --click-through
inlay capture after --mode difference
inlay diff d1 d2
inlay guide export --format pdf --pdf-layout flow --out ./dark-mode.pdf
inlay store-image --doc d1 --preset x --device laptop --background sonoma --caption "Screenshots, finished" --out ./x.png
```

Run `inlay describe` for the full list of commands, or `inlay describe --skill` to print the agent skill at any time.

## Default shortcuts

| Action | Shortcut |
| --- | --- |
| All-in-One capture | `⇧⌘6` |
| Record the screen | `⇧⌘7` |
| Fullscreen screenshot | `⇧⌘1` |
| Area capture | `⇧⌘2` |
| Recognize text or QR | `⌃⌥⌘O` |

Change any shortcut, or add ones for scrolling and window capture, in **Settings ▸ Hotkeys**.

## Install

Requires **macOS 26 (Tahoe)** or later.

1. Download `Inlay.zip` from the [latest release](https://github.com/rish-kun/Inlay/releases/latest), unzip it, and drag **Inlay** into **Applications**.
2. Because Inlay is a free project and isn't notarized by Apple, open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway** (or right-click **Inlay** and choose **Open**).
3. Grant **Screen Recording** when asked. Optionally grant **Accessibility** for automatic scrolling capture and a few keyboard extras.

**Build from source:** with Xcode installed, run `make cert` once to create a local signing certificate, then `make install`.

## License

MIT License. See [LICENSE](LICENSE).

<sub>Formerly Snapline.</sub>
