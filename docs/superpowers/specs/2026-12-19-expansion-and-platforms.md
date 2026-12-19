# Inlay after 0.4: wider scope, and the multi-platform question

Status: proposal, not yet approved · Date: 2026-12-19

## 1. Where Inlay stands

Inlay 0.4.2 already covers more than Shottr: area, window, fullscreen and scrolling capture; recording with trim and GIF export; annotation; redaction; layouts; effects; device frames; guides; store images; before/after comparison; pins; OCR, QR codes and colour picking; and an agent CLI. It is about 79k lines of Swift/AppKit in 14 modules, targets macOS 26 and later, and is held to tight budgets: about 8 MB on disk, about 25 MB of memory, no CPU at idle, and no network traffic.

## 2. What Shotbase adds that Inlay lacks

Shotbase (shotbase.com, a paid app at $13–25 a month) bills itself as being "for everything after the capture". It has five pillars: Capture, Edit, Animate, Organize and Share. Most of its capture and edit features match what Inlay already has. These are the gaps:

| Shotbase | Inlay today | Gap |
|---|---|---|
| **One library** of screenshots, recordings and web captures | Restore Previous Capture (the last 5, kept in Caches) | No library. The 2026-11-14 spec planned one for phase 3 (§6.5), but it was never built |
| **Smart names, automatic tags, summaries, search**, all from local AI | Name templates (`%Y-%m-%d…`) | No content-aware naming, tagging or search |
| **Web page capture**: full page or viewport, light or dark, any breakpoint | Scrolling capture of what's on screen | No capture of a URL without opening it |
| **Studio recording**: automatic zooms that follow the action, 3D tilt, backgrounds, shadow, text | MP4 with click and key overlays, trim, GIF | No editing after capture (zoom, cursor smoothing, backdrop for video) |
| **Animated screenshots** | None | No motion export for a still capture |
| **Instant sharing** links | None (no network, by design) | Needs a server, so it's opt-in at most |
| **Social presets**, "perfect padding" | Store images, Backdrop aspect ratios | Mostly covered |
| **Onboarding** with sound, haptics and permission animations | OnboardingWindow | A polish gap, not a feature gap |

## 3. Expanded scope, in order

Each track ships on its own and keeps the budgets in §1. A track that can't meet them stays out.

**A. Library and local intelligence (start here).** This fills the spec's missing phase 3, and it is Shotbase's main selling point.
1. *Index*: one SQLite file with FTS5 (the system `libsqlite3`, so no new dependency). It holds one row per capture: path, kind, time, size, source app, title, tags, summary and OCR text. A few KB per capture, with no image copies.
2. *Analysis*, in the background on a utility queue, after a capture is saved:
   - Vision OCR (already in `Recognition`) and Vision image classification produce the tags.
   - Apple's **Foundation Models** framework (the on-device model in macOS 26) writes a title, a one-line summary and a few tags. It's used only when `SystemLanguageModel.default` is available. Otherwise a heuristic built from the app name and the OCR text does the job. Either way nothing leaves the Mac, and nothing is downloaded.
3. *Smart names*: an optional `%A` token in the file-name template, filled from the title. A save never waits for the model: the file is renamed afterwards, or keeps its date name if analysis hasn't finished.
4. *Library window*: a grid of the screenshots folder with search over everything above, plus kind and app filters and drag-out. Thumbnails come from QuickLookThumbnailing on demand, cached only in memory.
5. *CLI*: `inlay library search <query> --json`, so agents can find old captures.

**B. Web page capture.** An offscreen `WKWebView` at a chosen width (preset breakpoints: 390, 768, 1280 and 1440), in light or dark appearance, captured as the viewport or the full page via `WKWebView.takeSnapshot`. The result opens in the editor like any other capture. The CLI gets `inlay capture web <url> --width --dark --full`. WebKit loads only when this feature is used, so it costs nothing at idle.

**C. Studio recording.** Edit a recording after it's captured; this is the largest track.
- Record cursor and click positions alongside the MP4 (the click overlay already tracks clicks).
- Automatic zoom segments at clicks and typing, with eased pans, editable on the trim timeline.
- Cursor smoothing and resizing.
- Backdrop, padding, corner radius and shadow for video, reusing `BackdropRenderer` through AVFoundation's Core Image video compositing.
- Optional 3D tilt.
- An optional webcam bubble.

**D. Animated screenshots.** Export a capture as a short MP4 or GIF: a slow push-in to the region of interest, annotations drawn in one at a time, and a spotlight sweep. It reuses C's compositor.

**E. Share, opt-in only.** Any S3-compatible bucket (R2, B2, MinIO), as the original spec planned: SigV4 with CryptoKit, and presigned or public links. It is off by default, so "no network connections" stays true out of the box.

**F. Onboarding polish.** Animated permission steps, a capture sound and trackpad haptics (`NSHapticFeedbackManager`) at snap points.

## 4. Moving to GPUI or Rune for multi-platform support

### What the two frameworks are (December 2026)

- **GPUI** (zed-industries/gpui, about 7.8k stars) is the framework behind Zed, which ships on macOS (Metal), Windows (DirectX 11) and Linux (Vulkan). It is still pre-1.0 with frequent breaking changes; the crates.io release is old, so projects pin a git revision. Longbridge's `gpui-kit` (formerly gpui-component, about 23k stars) supplies more than 75 widgets and is what makes GPUI practical outside Zed. GPUI is proven in two large shipping apps.
- **Rune** (anomalyco/rune, about 12k stars) was created on 2026-10-22, so it's about two months old. It targets macOS, Windows, Linux, iOS, Android and the web, with its own renderer, text, layout, springs, a component kit, and headless PNG rendering for agents. It is pre-release; you pin a `dev` revision. Development is agent-driven: the project takes no pull requests and its agents act on issues. Its authors moved to it because they "couldn't get gpui to look good enough", and they plan to port the OpenCode desktop app from Electron to it.

### What a UI framework would and wouldn't solve for Inlay

A UI framework draws inside windows. Most of what makes Inlay hard isn't drawing; it is the operating-system work around it:

| Part of Inlay | Covered by GPUI or Rune? | Per-OS work still needed |
|---|---|---|
| Editor canvas, toolbars, settings, library grid, layouts | **Yes**: a good fit, especially for the GPU-drawn canvas | — |
| Annotation model, layout math, redaction patterns, CLI protocol | Plain logic: put it in a shared Rust crate | — |
| Screen capture | No | ScreenCaptureKit / Windows.Graphics.Capture / xdg-desktop-portal + PipeWire |
| The instant fullscreen selection overlay above every app and Space | Partly at best (window levels, non-activating panels, all-Spaces) | Per OS. **On Wayland, apps can't draw this overlay at all; the portal shows its own picker** |
| Global hotkeys | No | Carbon / `RegisterHotKey` / the GlobalShortcuts portal (Wayland) |
| Recording, encoding, cursor and click events | No | AVFoundation / Media Foundation / GStreamer, plus event taps on each OS |
| OCR, classification, local LLM | No | Vision and Foundation Models on Mac; Windows.Media.Ocr and Windows AI on Windows; Tesseract or nothing on Linux |
| Drag-out of files, pasteboard formats, click-through pins, scrolling capture (Accessibility) | No | Per OS |
| Native feel on Mac: Liquid Glass materials, VoiceOver, IME text input, system menus | **Weaker** than AppKit: both frameworks draw their own controls and approximate system materials | — |

So switching frameworks would make perhaps 35–40% of the code shareable. The capture, overlay, recording and recognition layers would be rewritten three times either way, and on Linux some features (the instant overlay, global hotkeys) are limited by Wayland itself, whatever the framework.

### Verdict

- **Rewriting the Mac app in either framework: no.** It would take months to return to where 0.4.2 already is. The Mac version would lose system materials, VoiceOver quality and IME behaviour, and gain nothing a Mac user can see. Inlay's SnaplineUI controls are already custom-drawn, so the look would carry over, but the native integration that makes it feel smooth would not.
- **Rune: too early.** It is promising (mobile and web targets, springs, headless testing suits agent-built apps), but it is two months old, pre-release, and only its owners' agents can change it. A screenshot tool lives or dies by window-level edge cases, and Rune hasn't been tested against them yet. Look at it again in about six months.
- **GPUI: the realistic choice *if* Windows and Linux become a goal.** Zed shows it works in production on all three desktop OSes, and gpui-kit covers the widgets. The canvas and editor would perform as well as they do today. Pin a revision and plan for breaking changes about once a quarter.

### Recommended path

1. Keep the Mac app native, and keep building scope (§3) on it.
2. When a second platform is wanted, start **"Inlay for Windows"** as a new GPUI app. It would share a Rust `inlay-core` crate: the document and annotation model (the `.inlay` JSON the editor already writes), layout and compare math, redaction patterns, and the CLI wire protocol (`InlayProtocol` is already Foundation-free, so it ports directly). Windows comes before Linux because its capture and overlay APIs allow the same UX; Linux under Wayland can't offer it.
3. Before committing, spend **two weeks on a spike**: in GPUI on Windows, the selection overlay across two monitors (latency from hotkey to overlay under 100 ms) and the editor canvas with 200 annotations at 120 Hz. If either misses, stop there, having spent two weeks rather than a rewrite.
4. Only once `inlay-core` is stable, decide whether the Mac app should use it too (through UniFFI) so the document formats can't drift apart.

## 5. First build slice

Track A, step 1–2 groundwork, with no UI yet: a new `Library` module containing `LibraryIndex` (SQLite + FTS5), the `CaptureDescription` model, a heuristic describer, a Vision- and Foundation-Models-backed describer, and title slugs for smart names, all with tests. It is hooked into nothing yet, so the shipping app's behaviour doesn't change.
