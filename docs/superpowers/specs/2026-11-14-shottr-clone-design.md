# Open-source Shottr alternative: design

Status: approved by the user 2026-11-14 · Date: 2026-11-14 · Name: **Snapline**

## 1. Intent

The user is a student who uses Shottr (shottr.cc) every day and doesn't want to pay for it. They want a free, open-source macOS screenshot app that:

- does what Shottr does,
- looks and feels like Shottr, because they already know its UI by heart (CleanShot X was explicitly ruled out as a UI model for being too busy),
- is **built from scratch**: no fork of macshot or any other app, and no copied code,
- is **light on their machine**: low CPU and memory, smooth interaction, a small app, and little disk use. Their internal disk has only about 12 GB free.

They allowed reading macshot's source (GPL-3) to learn from its mistakes. Ideas only; no code is copied.

## 2. Goals, non-goals, anti-goals

**Goals**
- Shottr's capture modes, editor tools, color picker, ruler, OCR/QR, pin windows, backdrop, scrolling capture, settings, URL scheme, library and S3 upload, delivered in phases (section 7).
- Shottr's layout and workflow: a thin top toolbar, a contextual bottom options bar, the same single-letter tool shortcuts, the same palette, and keyboard-first operation.
- Measurable efficiency budgets (section 5).

**Non-goals**
- Screen recording, GIF or video capture, webcam, and other CleanShot-only features.
- Shottr Cloud, licensing, purchase nags, the "Friends Club", and telemetry.
- Notarized distribution (it needs the $99/year Apple account). Mac App Store.
- Supporting macOS versions older than 26. The audience is the user's own Mac; the code is still published as open source.

**Anti-goals** (failure even if it technically works)
- The app sits at hundreds of MB of memory, or uses CPU while idle (macshot's reported 460–600 MB is the counter-example).
- The selection overlay appears with visible lag after the hotkey, or dragging stutters.
- The app quietly fills the disk: temp copies, thumbnail caches, duplicate files per capture.
- The UI drifts into CleanShot-style clutter.
- Shottr's proprietary icons, images or code end up in the repo.

## 3. Constraints

- **Platform:** **macOS 26 or later** (the user's decision: the app is for their own Mac, which runs macOS 27). Use only the macOS 26 capture API, `SCScreenshotManager.captureScreenshot(rect:/contentFilter:)` with `SCScreenshotConfiguration`, behind a single code path; there is no 14/15 fallback. The dev machine runs macOS 27, Xcode 27 and Swift 6.4.
- **Language/UI:** Swift 6 with AppKit for everything performance-sensitive (overlay, editor canvas, pins, menus). SwiftUI is allowed only for the Settings window and onboarding, and is loaded lazily.
- **Zero third-party dependencies in phases 1 and 2.** Global hotkeys use Carbon `RegisterEventHotKey` directly, with a small hand-written shortcut-recorder control. Phase 3 may add Sparkle for updates if the user wants it; it is optional.
- **No software installs on the user's machine** without explicit permission. Only Xcode, Swift, git and the system tools already present.
- **Disk layout:** the source lives on `/Volumes/rishit`, which is an **exFAT** external drive. exFAT creates `._*` AppleDouble files, which `codesign` rejects inside bundles. Build output (SwiftPM `.build` / DerivedData) and the assembled `.app` therefore go to the internal APFS disk under one directory (e.g. `~/Library/Caches/Snapline-build`), with a `make clean` that removes it. Verify early that build plus sign works this way.
- **Signing:** no Apple Developer account. Sign every build with **one stable self-signed certificate**, created once in Keychain Access, and keep the bundle ID constant (e.g. `io.github.<user>.snapline`). Screen-recording permission then survives rebuilds. Ad-hoc signing changes the code hash and resets the permission every build. Verify this in phase 1, step 1.
- **License:** MIT (my call: permissive, which is why nothing from GPL macshot may be copied).
- **Unavoidable OS behaviour:** macOS shows a monthly "continue to allow screen access" prompt to every ScreenCaptureKit screenshot app (Shottr too). Users of a downloaded build must click "Open Anyway" on first launch.

## 4. Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| A. From scratch, native Swift/AppKit, Shottr's layout | Most work, but full control over efficiency and look | **Chosen by the user** |
| B. Fork macshot (GPL-3) and reskin it | Fastest, but inherits an 11k-line overlay view, full-screen bitmap caches and high memory | Rejected: efficiency is the point |
| C. Fork Snapzy (BSD-3) | Permissive, but shaped like CleanShot; you'd spend the effort removing things | Rejected: wrong UI model |
| Tauri/Rust + web UI (stack option) | Weak overlay (WKWebView cold start, multi-monitor bugs), ~150 MB+ of WebKit, approximate look | Rejected |

## 5. Efficiency budgets (acceptance criteria)

Measured on the user's Mac, Apple Silicon, release build:

| Metric | Budget |
|---|---|
| Idle memory (menu-bar only) | ≤ 32 MB physical footprint (25 MB until round 16; macOS 27 baseline is 29 MB) |
| Idle CPU | 0% (no timers, no polling; event-driven only) |
| Hotkey → frozen overlay visible | ≤ 100 ms on the cursor's screen, measured to the moment the **frozen image** is shown. Capture first, then show; no live-then-swap "jump", and no always-warm capture stream (that would break the idle budgets) |
| Selection drag | Display refresh rate (60 Hz on both of the user's screens); no full-screen redraws |
| Editor open with a 5K capture | ≤ 200 ms; memory ≈ capture size + ≤ 40 MB |
| After the editor closes | Memory returns to within 5 MB of idle |
| App bundle size | ≤ 10 MB (raised from 5 MB in round 16) |
| Disk writes per capture | Only the file(s) the user asked for; nothing in temp when not saving |

Rules that follow from the macshot review:
- Nothing at full screen resolution except the capture itself: no screen-sized edge indexes, annotation caches or extra bitmap copies. Read pixels directly from the `CGImage`'s data provider.
- Overlay chrome (dim, selection hole, handles, loupe, size label) is made of `CALayer`s moved inside `CATransaction`s, never full-view `draw(_:)` redraws.
- Encoding, saving, OCR, sound and uploads all run off the main thread.
- The pasteboard is filled lazily via `NSPasteboardItemDataProvider`: PNG on request, TIFF only if a receiver asks for it.
- Scrolling capture keeps a list of strips and composites once, rather than regrowing one bitmap per frame.

## 6. Design

### 6.1 App shell
- Menu-bar app (`LSUIElement`), with an option to hide the menu-bar icon (free here; paid in Shottr).
- The menu mirrors Shottr's: Fullscreen, Area, Repeat Area, Active Window, Any Window, Scrolling, Scrolling (Up), Manual Scrolling, Delayed (3s), Recognize Text/QR, Load From Clipboard, Open File, Library, Settings, Launch at Login, Quit.
- Default hotkeys follow Shottr: ⌘⇧1 Fullscreen, ⌘⇧2 Area, ⌃⌥⌘O OCR. The others are unbound. Detect and report registration failures and conflicts; pause hotkeys while the recorder is capturing.
- Launch at login via `SMAppService.mainApp`. Settings are kept in `UserDefaults`. S3 secrets go in the Keychain.
- Screen Recording permission: check with `CGPreflightScreenCaptureAccess`. If it is missing or stale, show an explicit re-grant screen with a deep link to System Settings. Never fall back to a silent wallpaper-only capture. Accessibility permission is requested only when auto-scrolling capture is first used.

### 6.2 Capture engine
- `SCScreenshotManager`, one display at a time, starting with the cursor's display; the system queues parallel requests anyway. Cache `SCShareableContent` briefly (around 2 s) and prefetch it when the hotkey fires.
- Convert AppKit (bottom-left) coordinates to CoreGraphics (top-left) in exactly one place. Check the corners to detect a partly-painted frame and retry once.
- Window capture: `SCContentFilter(desktopIndependentWindow:)`, with the shadow kept or removed according to the setting. Background options are Wallpaper, Transparent, Solid or Trim-shadow, as in Shottr.
- Delayed capture shows a 3-second countdown HUD. Repeat Area stores the rect and display ID.
- Capture the cursor according to the setting (auto, include or exclude).

### 6.3 Area-selection overlay (the most performance-critical part)
- Keep a pool of one borderless, non-activating `NSPanel` per screen, created at launch and warmed once off-screen. Rebuild the pool on wake and when displays change. Idle panels are hidden and click-through.
- On hotkey: capture the cursor's screen, then set the frozen `CGImage` as layer contents and show the panel. Do the other screens next.
- Layers: the frozen image, a dim layer with an even-odd cut-out path, selection handles, a size label (W×H in px), and a **loupe**. The loupe is a small layer with nearest-neighbour magnification of the frozen bitmap, a crosshair and the hex color. This is the Shottr v1.10 "advanced area capture" feel.
- Window hover-highlight mode (Space toggles) uses `CGWindowListCopyWindowInfo` for hit-testing.
- Keyboard events go only to the panel under the cursor. Ignore synthetic events from other apps (macshot #477). Respect Reduce Motion (no zoom-in animation). Keep UI clear of the notch.
- The loupe's exact look (size, zoom level, label placement) is the builder's own design, since Shottr 1.10's version can't be inspected on the installed 1.9.3.
- Afterwards, per the setting: open the editor or a thumbnail, and copy and/or save.

### 6.4 Editor window (Shottr's layout)
- **Window:** a standard titled window with the title hidden and an `NSToolbar`, which is what Shottr itself uses. The target is "looks like Shottr as it renders on the same Mac": on macOS 26/27 the system toolbar is taller than 24 pt and gets Liquid Glass styling, for Shottr too, so match that rather than forcing a custom 24 pt bar. Pixel sizes in this doc are guides.
- **Top bar, 24 pt, left to right:**
  - Copy / Save / Pin segments.
  - A drag-out handle (drag the image file to another app).
  - The tool strip, in Shottr's order with Shottr's keys: Arrow A, Text T, Ruler 1/2, Rectangle R, Backdrop K, Freehand D, Magnifier M, Add Capture, Blur/Erase B, Highlighter H, Spotlight S, Counter C, Oval O, Line L, Paste Image, Crop/Select V.
  - Info on the right: the swatch and hex of the pixel under the cursor ("Tab to copy"), the selection size in px, and the zoom %.
- **Bottom options bar, 48 pt, contextual per tool:**
  - Color
  - Size: an 8-step slider, default 2
  - Line style: solid or dashed
  - Arrow variants
  - Conceal mode: Blur, Blur Text, Erase, Erase Text
  - Fill: hand-drawn, transparent, translucent or opaque
  - Text style
  - Ruler units: px or pt
- **Palette:** #FF0C01 (default), #00A490, #00AFEE, #1C2B41, #F7F4E7, #7758EF, #FFDC2C, #FA3C63. Custom colors are allowed (free here).
- **Highlighter palette:** #FFF68D, #F2FE01, #D8FF55, #DDF5C6, #ADF6FF, #C2EAFE, #E6E6FF, #FFDAEF.
- **Icons:** vector icons drawn in code by the `SnaplineUI` kit (crisp at any scale, zero bundle size). No SF Symbols in the app's own UI and no Shottr assets.
- **Menus and shortcuts:**
  - Copy ⌘⇧C (Esc and ⌘C copy too, per setting), Save ⌘S, Save As ⌘⇧S, Upload ⌘E, Pin ⌘P, Open ⌘⇧O, Open from Clipboard ⌘⇧V.
  - Undo ⌘Z, Redo ⌘⇧Z.
  - Zoom: ⌘+ / ⌘−, Fit ⌘1, 100% ⌘0, Selection ⌘2.
  - Points/pixels toggle P.
- **Canvas architecture:**
  - The base `CGImage` is immutable. Annotations are an array of value-type structs, one `CALayer` each, so editing one annotation never re-renders the others.
  - Undo stores deltas and crop rects, never images.
  - Expensive effects (blur, pixelate, text erase) are rendered once at mouse-up, limited to that annotation's bounds. A cheap live preview runs on a downscaled region while dragging.
  - Export renders the same models into a `CGContext` at native pixel size; there is one drawing code path for screen and export.
  - The canvas sits in an `NSScrollView` with magnification and an optional expandable canvas.
- **Tools:**
  - arrows (straight, curved/bendable, hand-drawn and double variants)
  - rectangle and oval (filled or outline)
  - line, freehand (with shape correction), text, highlighter
  - spotlight (keys 1–9 set the darkness)
  - step counter
  - magnifier lens
  - blur and pixelate
  - text-only blur/erase using Vision text boxes
  - erase/object removal: fill a selection with a gradient from colours sampled at its border, which suits flat UI backgrounds as Shottr's does
  - paste image overlay, add capture (append another screenshot)
  - crop
  - resize presets (25/33/50/100/200/400%)
  - rasterize
  - snap to objects
- **Color picker in the editor:**
  - Tab copies the pixel's colour, ⇧Tab copies the darkest colour in the 20×20 px around the cursor (text colour). C copies the average colour of the selection **only in Crop/Select (V) mode with an active selection**; otherwise C selects the Counter tool.
  - Formats: HEX, HEX without #, CSS rgba, RGB.
  - Contrast ratio in WCAG 2 or APCA.
  - Convert to sRGB explicitly.
- **Ruler:** hold 1 or 2, or use the arrow keys, to measure. It scans out from the cursor until the colour changes beyond a threshold, done as plain pixel scans on the bitmap within a bounded window. "Imprint" draws the measurement onto the image.
- **Backdrop panel:**
  - Solid colour, gradient (vertical, diagonal, radial or mesh, with randomize and reverse) or image (with blur).
  - Sliders: padding, shadow, inset, outer radius and inner radius.
  - Aspect presets: 1:1, 4:3, 3:2, 16:9 and social sizes.

### 6.4a SnaplineUI kit (user request, 2026-11-14)
- All of the app's UI is built from a separate module, `SnaplineUI`, of custom-drawn controls styled after Shottr. Default macOS controls are not used for the app's UI: no NSSegmentedControl, NSSlider, NSButton, NSPopUpButton, NSPopover, NSToolbar or NSTextField chrome.
- **Contents:**
  - `SLTheme`: colour and metric tokens, light and dark. Accent #FF0C01, label #282828/#D0D0D0, info #747474/#A2A2A2; 24 pt control height, 30 pt segments, 48 pt bottom bar.
  - `SLIcon`: vector icons as CGPaths.
  - Controls: `SLIconButton`, `SLSegmentedBar`, `SLStepSlider`, `SLSwatch`, `SLPopover`, `SLCheckbox`, `SLDropdown`, `SLTextField`, `SLLabel`, `SLSeparator`, `SLTitleBar` (custom title bar, transparent system titlebar with traffic lights kept) and `SLTabBar` (Settings).
- **Implementation:** AppKit views drawing with Core Graphics/CALayer, not SwiftUI, because of SwiftUI's runtime memory cost. Text entry uses AppKit's text system underneath, inside kit-drawn chrome. Window frames and traffic lights stay system ones, and HUD blur may use NSVisualEffectView as a material.

### 6.5 Thumbnail, pin, OCR, library, upload, URL scheme
- **Thumbnail:**
  - A small floating preview with Edit, Copy, Save, Upload, OCR, Pin and Close buttons, plus drag-out.
  - It hides automatically on an outside click or only manually, depending on the setting.
- **Pin:**
  - A borderless `.floating` `NSPanel` that is movable by its background, with scroll-to-zoom and a zoom label.
  - Hover toolbar: drag-out, edit, copy, close.
  - Right-click menu: 50/100/200%, semi-transparent, close.
  - Each pin draws its image once as layer contents.
- **OCR/QR:**
  - Vision `RecognizeTextRequest` (accurate) off the main thread, with a timeout that falls back to `.fast`, because the accurate model can hang on its first compile (macshot #482). QR codes come from `DetectBarcodesRequest`.
  - Settings: primary language, and an option to remove line breaks.
  - Result: the text is copied, with a toast.
- **Library (phase 3):**
  - A menu-bar popover (about 380×580): capture buttons on top, a search field, and list or tile layouts showing the screenshots folder.
  - Thumbnails come from QuickLookThumbnailing on demand and are cached **in memory only**, with a size cap.
  - OCR text for search goes in one small SQLite (system `libsqlite3`) or plist index, a few KB per image. It can be switched off.
- **Upload (phase 3):** any S3-compatible storage (AWS, R2, B2, MinIO), signed with hand-written SigV4 using CryptoKit. It produces a presigned link (up to 7 days) or a public URL, and has a Test Connection button.
- **URL scheme:** `snapline://` with Shottr's verbs, `grab/{fullscreen,area,window,window/active,scrolling,scrolling/reverse,delayed,repeat}`, `ocr`, `load/{clipboard,file}` and `show`, plus `then=copy|save|edit|pin|thumbnail`. It is off by default; when enabled, it asks before running.

### 6.6 Scrolling capture (phase 2, highest risk)
- The user selects a region. In auto mode the app posts `CGEvent` pixel scroll-wheel events at `.cgSessionEventTap` (which needs Accessibility). In manual mode the user scrolls.
- Frames come from an `SCStream` limited to the region (fresh frames, no stale screenshots), and are dropped as soon as they have been matched.
- Settling: two consecutive frames with an identical hash of sampled luma rows.
- Offset detection:
  - Build per-row luma profiles from about 256–320 sampled columns, normalized against the background.
  - Exclude sticky header and footer bands and fixed sidebars.
  - Use Vision `VNTranslationalImageRegistrationRequest` as a coarse estimate and row matching for pixel-exact confirmation.
  - Throw away low-confidence frames.
- Stop when the end is reached (several frames with no movement), after N failed matches, at the max height (default 20,000 px, up to 200,000 px), or on Esc.
- Keep a list of strips, show a live preview built from downscaled strips, and composite the full image once at the end.
- Supports up and down. Horizontal is a stretch goal.

### 6.7 Saving and disk use
- **After a capture** (Shottr's defaults): show + copy. Save is optional. The user currently has save **on**, writing to a OneDrive folder.
- **Save format:**
  - **Auto** (default): PNG for UI-like content with few colours, HEIC for photographic content. Decided by a cheap colour-count sample.
  - Also offered: PNG, JPEG and HEIC.
  - Optional: downscale Retina captures to 1× when saving (about 4× smaller).
  - All encoding uses `CGImageDestination`. No WebP and no bundled codecs.
- **File names:** template default `SCR-%Y%m%d-%T`. Tokens: strftime-style date parts, plus `%T` = 4 lowercase letters encoding the time of day in base 26 (n = 26³ + quarter-seconds since local midnight, written as 4 letters a–z), so names sort chronologically and contain no colons (OneDrive-safe). This matches Shottr's observed names, e.g. `SCR-20261114-ostl`, `…-pvoc`, `…-qahe`.
- **Nothing extra on disk:**
  - No temp files when not saving.
  - No raw-plus-composite pairs.
  - No on-disk thumbnail cache.
  - "Reopen and keep editing later" is **off by default**. When it's on, the annotation model is stored as a small JSON sidecar and the original as a single extra file.
- **Build output:** on internal disk in one directory, with release builds stripped (`-Osize` where it doesn't hurt speed, dead-code stripping, no dSYMs kept by default). `make clean` frees all of it.

### 6.8 Project structure (my call)
- A Swift package with an executable target plus internal modules:
  - `AppShell` (menu bar, hotkeys, permissions, settings)
  - `Capture`
  - `Overlay`
  - `Editor` (canvas, tools, toolbar, options bar)
  - `AnnotationModel` (pure, testable, no AppKit drawing state)
  - `Imaging` (effects, colour, ruler scan, encoders)
  - `Recognition` (OCR/QR)
  - `ScrollCapture` (matcher and stitcher, unit-testable on fixture images)
  - `Pin`, `Library`, `Upload`
- A `Makefile` / shell script assembles the `.app` (Info.plist, entitlements-free, icon) on the internal disk and signs it with the self-signed certificate. There is no hand-maintained `.xcodeproj`; Xcode can still open `Package.swift` for debugging.
- Unit tests: `AnnotationModel`, colour conversions and contrast, ruler scanning, the scroll matcher (fixture frames committed in small sizes), the file-name template, and SigV4 signing (AWS test vectors).
- Performance checks: a scripted run that records idle memory (`footprint`/`vmmap`) and the hotkey→overlay latency (signposts), compared against section 5.

## 7. Phases

| Phase | Scope | Relative effort |
|---|---|---|
| **1. Core** | Build/sign pipeline and permission persistence verified; menu-bar app; hotkeys and recorder; permission onboarding; fullscreen, area (frozen overlay, loupe, size label) and window capture; delayed and repeat capture; editor shell with Shottr's toolbar layout; arrow, rectangle, oval, line, text, freehand, crop, undo/redo, zoom; copy/save/drag-out; thumbnail; Settings: General and Hotkeys | 1× |
| **2. Parity** | Remaining tools (highlighter, spotlight, counter, blur/pixelate/erase incl. text-only, magnifier, paste image, add capture, resize, snapping); colour picker and contrast; ruler and imprint; backdrop; OCR/QR; pin windows; scrolling capture (auto, up and manual); the Advanced settings tab | 2–2.5× |
| **3. Extras** | Library with search; S3 upload; URL scheme; reopen-editable; optional Sparkle updates; GitHub release zip and a personal Homebrew tap | 1× |

Riskiest items, in order: scrolling-capture stitching; overlay latency and correctness on mixed-DPI multi-monitor setups and Spaces; permission persistence with self-signed builds on an exFAT source drive; canvas architecture (getting the model/layer split right early).

## 8. Working setup and review
- **Scope** is section 6 as written. It isn't an open-ended "everything Shottr does" audit.
- **Hardware for testing:** the user's MacBook Air (built-in 2560×1664 Retina, 60 Hz) plus an external LG 4K display (3840×2160). That covers the mixed-DPI multi-monitor case.
- **The user is at the keyboard** for one-time manual steps: creating the self-signed certificate (or approving a scripted one), keychain "Always Allow", and granting Screen Recording and Accessibility permissions. After the first rebuild, they confirm the permission survived.
- **Look and feel are judged by the user** at the end of each phase, on a running build with screenshots next to Shottr. Fixes go into the next phase.

## 9. Left to the builder
- Exact SF Symbol choices and the few custom icons; the app icon.
- Internal APIs between modules, threading primitives (actors vs queues), and test fixture formats.
- Thresholds: ruler colour delta, scroll matching confidence, the Auto-format colour-count cutoff, OCR timeout.
- Whether the Settings window is SwiftUI or AppKit, as long as it loads lazily and frees its memory when closed.

## Appendix: Shottr reference (from inspecting the installed v1.9.3; layout facts only)
- Editor toolbar heights: top 24 pt, bottom options bar 48 pt. Copy/Save/Pin segments 30 pt each.
- Text colours: toolbar label #282828 (light) / #D0D0D0 (dark); info text #747474 / #A2A2A2.
- Preferences tabs, each about 520 pt wide: General, Hotkeys, Uploading, Advanced (License dropped).
- Notification toast: blurred panel, about 360×54.
- Scrolling: max height setting, speed slider 0–3 (default 2).
- Pin context menu: Edit, Copy, 50%, 100%, 200%, Semi-transparent, Close.
