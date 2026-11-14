# Snapline Phase 1 (Core) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A menu-bar screenshot app with the following, all within the spec's efficiency budgets:
- hotkeys
- fullscreen, area (frozen overlay with loupe), window, delayed and repeat capture
- a Shottr-style editor with arrow, text, rectangle, freehand, oval, line and crop tools, undo and zoom
- copy, save and drag-out
- a thumbnail
- General and Hotkeys settings

**Architecture:**
- A Swift package with six library targets plus a thin executable.
- Pure logic (geometry, selection, annotation model and renderer, file naming, settings) is unit-tested with Swift Testing. AppKit/CALayer UI sits on top and is checked by manual steps with the user at the keyboard.
- One drawing code path (`AnnotationRenderer`) serves both the on-screen layers and export.
- A shell script assembles and signs the `.app` on the internal disk.

**Tech Stack:**
- Swift 6 (language mode 6, strict concurrency), AppKit, Core Animation
- ScreenCaptureKit (macOS 26 `SCScreenshotManager.captureScreenshot`), ImageIO, Carbon hot keys, ServiceManagement
- Swift Testing
- No third-party packages.

**Spec:** `docs/superpowers/specs/2026-11-14-shottr-clone-design.md`. Read sections 3, 5 and 6.1–6.4 before starting any task.

## Global Constraints

- Minimum macOS **26**. Only the macOS 26 capture API is used: `SCScreenshotManager.captureScreenshot(rect:configuration:)` and `captureScreenshot(contentFilter:configuration:)`. Never `CGWindowListCreateImage` or `CGDisplayCreateImage`.
- Swift language mode 6. Everything that touches AppKit is `@MainActor`.
- **Zero third-party dependencies.** Package.swift has no `dependencies:` entries.
- Name **Snapline**. Bundle ID `dev.snapline.Snapline`. Logger subsystem `dev.snapline.Snapline`.
- License MIT. No code copied from macshot (GPL) and no Shottr assets; SF Symbols are used for icons.
- All build output goes to `$(HOME)/Library/Caches/Snapline-build` (internal APFS). Nothing is built on `/Volumes/rishit`, which is exFAT. `make clean` deletes that directory.
- Signing identity: one stable self-signed certificate named exactly **`Snapline Dev`**. Hardened runtime is off. No sandbox.
- Budgets, from spec §5:
  - idle footprint ≤ 25 MB
  - idle CPU 0%, so no repeating timers, polling or global event monitors while idle
  - hotkey → frozen overlay visible ≤ 100 ms
  - editor opens in ≤ 200 ms
  - memory returns within 5 MB of idle after the editor closes
  - bundle ≤ 5 MB
- No full-screen-sized buffers other than the captured `CGImage`s themselves. Overlay chrome is `CALayer`s moved inside `CATransaction` with actions disabled, never full-view `draw(_:)`.
- Encoding, saving and file I/O run off the main thread.
- Nothing is written to disk unless the user saves, drags out, or has auto-save on.
- Palette, in order: `#FF0C01` (default), `#00A490`, `#00AFEE`, `#1C2B41`, `#F7F4E7`, `#7758EF`, `#FFDC2C`, `#FA3C63`.
- Size steps 0–7, default 2.
- Default hotkeys: Fullscreen ⌘⇧1, Area ⌘⇧2. Recognize Text (⌃⌥⌘O) is phase 2, but its hotkey slot is stored now, unbound.
- File-name template default `SCR-%Y%m%d-%T`.
- No software installs. Use only the Xcode 27 / Swift 6.4 toolchain and the system tools.
- **Run SwiftPM only through `make`**, never as plain `swift build` in the repo, which writes `.build/` onto exFAT. Run `make tidy` before every commit. It deletes the `._*` AppleDouble files that exFAT creates, including the ones inside `.git`. Don't open `Package.swift` in Xcode unless needed; that writes `.swiftpm/` on exFAT and DerivedData on the internal disk.
- Every `public struct` used across modules declares an explicit `public init`.
- Perf log lines are written with `Logger(subsystem: "dev.snapline.Snapline", category: "perf").notice(…)` at **`.notice`** level, so `log show` includes them without `--info`.
- **Shottr is installed and also binds ⌘⇧1/⌘⇧2.** Carbon allows the same hotkey in several processes, so both apps would fire. Quit Shottr, or unbind its hotkeys, while testing Snapline.

## Review Focus

1. **A selection dragged past the edge of the display it started on**, with a built-in 2× screen and an external LG 4K side by side: the selection clamps to the starting display and never spans two. Test: Task 6, `selectionClampsToStartDisplay`.
2. **Screen Recording permission revoked or stale while running:** the capture shows the permission screen and never a wallpaper-only image. Test: Task 5, `declinedErrorMapsToPermissionDenied` and `blankImageIsDetectedAsUnpainted`.
3. **Save folder missing or unwritable** (OneDrive offline, drive unmounted): saving throws `SaveError.folderUnavailable`, the user gets a toast, and the image is still on the clipboard. Test: Task 3, `saveToMissingFolderThrows`.
4. **Click without drag in area mode:** a 0–2 px drag never produces a 0×0 or 1×1 capture. In window mode a click captures the hovered window; in area mode it does nothing. Test: Task 6, `tinyDragIsNotASelection`.
5. **The same hotkey assigned to two Snapline actions, or a registration failure:** it is reported as `HotkeyError.alreadyTaken` / `.registrationFailed` and shown in Settings, never silently ignored. Carbon cannot detect another *app* using the same combo; it registers with `kEventHotKeyExclusive` so later apps can't take it, and the Hotkeys pane notes the limitation. Test: Task 4, `duplicateHotkeyIsRejected` and `osStatusMapsToAlreadyTaken`.

---

## File structure

```
Package.swift
Makefile
Support/Info.plist
scripts/build-app.sh          # assemble + sign .app on internal disk
scripts/perf-check.sh         # idle footprint, CPU, bundle size, latency log
Sources/Snapline/main.swift                     # entry point only
Sources/Imaging/        PixelReader.swift  ColorFormat.swift  FileNameTemplate.swift
                        SaveFormat.swift  ImageEncoder.swift  SaveService.swift
Sources/Capture/        ScreenGeometry.swift  DisplayInfo.swift
                        CaptureService.swift  CaptureError.swift  Permissions.swift
Sources/Overlay/        SelectionModel.swift  WindowHitTester.swift  OverlayPanel.swift
                        OverlayPanelPool.swift  OverlayLayers.swift  LoupeLayer.swift
                        OverlayController.swift
Sources/Annotations/    Annotation.swift  AnnotationStyle.swift  EditorDocument.swift
                        AnnotationGeometry.swift  AnnotationRenderer.swift  Exporter.swift
Sources/Editor/         EditorWindowController.swift  EditorToolbar.swift  OptionsBar.swift  MainMenu.swift
                        CanvasView.swift  AnnotationLayer.swift  Tool.swift  ToolController.swift
                        TextEditingController.swift  PasteboardWriter.swift  DragOutSource.swift
                        ThumbnailPanel.swift  Toast.swift
Sources/AppShell/       AppDelegate.swift  Settings.swift  Hotkey.swift  HotkeyCenter.swift
                        ShortcutRecorderView.swift  StatusMenu.swift  CaptureCoordinator.swift
                        AfterCapturePlan.swift  CountdownHUD.swift  OnboardingWindow.swift
                        SettingsWindowController.swift  GeneralSettingsPane.swift  HotkeysSettingsPane.swift
Tests/ImagingTests/  Tests/CaptureTests/  Tests/OverlayTests/  Tests/AnnotationsTests/
Tests/EditorTests/   Tests/AppShellTests/
```

Target dependencies:
- `Snapline` → `AppShell`
- `AppShell` → `Capture`, `Overlay`, `Editor`, `Imaging`
- `Editor` → `Annotations`, `Imaging`
- `Overlay` → `Capture`, `Imaging`
- `Capture` → `Imaging`
- `Annotations` and `Imaging` have no internal dependencies. They use only Foundation, CoreGraphics, CoreText and ImageIO, with no AppKit.

All commands below use the shell variable `B=$HOME/Library/Caches/Snapline-build`.

---

### Task 1: Package skeleton, build and sign pipeline, permission persistence

**Files:**
- Create: `Package.swift`, `Makefile`, `Support/Info.plist`, `scripts/build-app.sh`, `Sources/Snapline/main.swift`, `Sources/AppShell/AppDelegate.swift`, one placeholder `Sources/<Target>/<Target>.swift` per library target (an empty `enum <Target>Module {}`), and one placeholder `Tests/<Target>Tests/Placeholder.swift` per test target (`import Testing`), so SwiftPM finds sources for every target.
- Test: `Tests/AppShellTests/SmokeTests.swift`

**Interfaces:**
- Produces:
  - `make app` builds `$B/Snapline.app`.
  - `make test` runs `swift test`.
  - `make run` opens the app.
  - `make install` copies the app to `/Applications/Snapline.app` (with `ditto --noextattr --norsrc`), so launch-at-login survives `make clean`.
  - `make tidy` deletes `._*` files repo-wide, `.git` included.
  - `make clean` deletes `$B`.
  - `make perm` runs the app through LaunchServices with `--print-permissions` and prints `screen-capture: granted|denied`.
  - `make bench` runs the app with `--bench-capture` (added in Task 5).
  - `@MainActor final class AppDelegate: NSObject, NSApplicationDelegate`

- [ ] **Step 1: Write `Package.swift`**

  `swift-tools-version: 6.2`, `platforms: [.macOS(.v26)]`, the targets and test targets from "File structure", and `swiftSettings: [.swiftLanguageMode(.v6)]` on every target. Executable product `Snapline`.

- [ ] **Step 2: Write `Support/Info.plist`**

  | Key | Value |
  |---|---|
  | `CFBundleIdentifier` | `dev.snapline.Snapline` |
  | `CFBundleName` / `CFBundleExecutable` | `Snapline` |
  | `CFBundlePackageType` | `APPL` |
  | `CFBundleShortVersionString` | `0.1.0` |
  | `CFBundleVersion` | `1` |
  | `LSMinimumSystemVersion` | `26.0` |
  | `LSUIElement` | `true` |
  | `NSPrincipalClass` | `NSApplication` |
  | `NSSupportsAutomaticTermination` | `false` |
  | `NSSupportsSuddenTermination` | `false` |

- [ ] **Step 3: Write `scripts/build-app.sh`**

  ```bash
  set -euo pipefail
  B="$HOME/Library/Caches/Snapline-build"
  FLAGS=(-c release --scratch-path "$B/spm" -Xswiftc -Osize -Xlinker -dead_strip)
  swift build "${FLAGS[@]}"
  BIN=$(swift build "${FLAGS[@]}" --show-bin-path)   # build-system layout differs between swiftbuild and native
  APP="$B/Snapline.app"; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
  cp -X "$BIN/Snapline" "$APP/Contents/MacOS/Snapline"
  cp -X Support/Info.plist "$APP/Contents/Info.plist"
  strip -x "$APP/Contents/MacOS/Snapline"
  xattr -cr "$APP"
  codesign --force --sign "Snapline Dev" --identifier dev.snapline.Snapline "$APP"
  codesign --verify --strict "$APP"
  du -sh "$APP"
  ```

  Notes:
  - `cp -X` and `xattr -cr` stop exFAT AppleDouble files from reaching `codesign`.
  - If `-Osize` measurably slows the overlay in Task 15, switch to `-O`.

- [ ] **Step 4: Write the `Makefile`**

  Targets:
  - `app`: runs the script.
  - `test`: `swift test --scratch-path $B/spm-test`. It passes `FILTER=` through as `--filter`.
  - `run`: `open $B/Snapline.app`.
  - `install`: see the interfaces above.
  - `tidy`: `find . -name '._*' -delete`.
  - `clean`: `rm -rf $B`.
  - `perm`: `open -W --stdout $B/perm.txt $B/Snapline.app --args --print-permissions; cat $B/perm.txt`. It runs through LaunchServices so the app, not the terminal, is the process macOS checks the permission for.
  - `bench`: the same, with `--bench-capture`.

- [ ] **Step 5: Write `main.swift` and `AppDelegate`**

  - `main.swift` checks `CommandLine.arguments.contains("--print-permissions")`. If present, it prints `screen-capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "denied")` and calls `exit(0)`.
  - Otherwise `main.swift` runs `NSApplication.shared` with `AppDelegate` and `.accessory` activation policy.
  - `AppDelegate.applicationDidFinishLaunching` creates an `NSStatusItem` with the SF Symbol `camera.viewfinder` and a menu containing a single Quit item. Task 13 replaces this menu.
  - On first launch, call `CGRequestScreenCaptureAccess()` once.

- [ ] **Step 6: Write the smoke test**

  `@Test func packageBuilds() { #expect(true) }`, so `make test` exercises the toolchain.

- [ ] **Step 7: Run `make test`** (never plain `swift test` in the repo)

  Expected: `Test run with 1 test passed`.

- [ ] **Step 8: Manual, user at keyboard: create the certificate**

  1. Keychain Access → Certificate Assistant → Create a Certificate.
  2. Name `Snapline Dev`, Identity Type "Self Signed Root", Certificate Type "Code Signing", in the login keychain.
  3. Verify with `security find-identity -p codesigning | grep "Snapline Dev"`, which should print one identity line. That proves the private key is there too.

- [ ] **Step 9: Run `make app && make run`**

  Expected:
  - The script prints a bundle size under 2 MB.
  - A camera icon appears in the menu bar.
  - macOS asks for Screen Recording. The user grants it in System Settings, then quits and reopens the app.

- [ ] **Step 10: Check that the permission survives a rebuild**

  Change the `CFBundleVersion` in `Info.plist` to `2`, then run:

  `make app && make perm`

  Expected: `screen-capture: granted`.

  If it prints `denied`, stop and report. The signing approach is wrong, and every later task depends on it.

- [ ] **Step 11: Commit**

  `git add -A && git commit -m "build: package skeleton, signed app bundle pipeline"`

  Run `make tidy && git status` first. No `._*` files may be staged.

---

### Task 2: Pixel reading and colour formats

**Files:**
- Create: `Sources/Imaging/PixelReader.swift`, `Sources/Imaging/ColorFormat.swift`
- Test: `Tests/ImagingTests/PixelReaderTests.swift`

**Interfaces:**
- Produces:
  - `public struct RGBA8: Equatable, Sendable { public var r, g, b, a: UInt8 }`
  - `public enum PixelReader { public static func sample(_ image: CGImage, pixelRect: CGRect) -> [RGBA8] }`
    - Returns row-major pixels from the top-left, converted to sRGB.
    - Clamps `pixelRect` to the image; returns `[]` for an empty result.
  - `public static func color(_ image: CGImage, at pixel: CGPoint) -> RGBA8?`
  - `public static func downsample(_ image: CGImage, to size: Int) -> [RGBA8]`
    - One draw of the whole image into a `size×size` sRGB context with `interpolationQuality = .none`. It is used by Auto format detection.
  - `public enum ColorFormat { case hex, hexNoHash, cssRGBA, rgb; public func string(_ c: RGBA8) -> String }`

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func readsSinglePixelInSRGB() {
      let img = TestImages.solid(width: 4, height: 4, rgba: (255, 12, 1, 255))
      #expect(PixelReader.color(img, at: CGPoint(x: 2, y: 1)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
  }
  @Test func sampleClampsToImageBounds() {
      let img = TestImages.solid(width: 4, height: 4, rgba: (0, 0, 0, 255))
      #expect(PixelReader.sample(img, pixelRect: CGRect(x: 2, y: 2, width: 10, height: 10)).count == 4)
      #expect(PixelReader.sample(img, pixelRect: CGRect(x: 9, y: 9, width: 2, height: 2)).isEmpty)
  }
  @Test func topLeftOrigin() {
      let img = TestImages.topRowRed(width: 2, height: 2)   // row 0 red, row 1 white
      #expect(PixelReader.color(img, at: .zero)?.r == 255 && PixelReader.color(img, at: .zero)?.g == 0)
  }
  @Test func downsampleReturnsGrid() {
      #expect(PixelReader.downsample(TestImages.solid(width: 300, height: 200, rgba: (9, 9, 9, 255)), to: 64).count == 64 * 64)
  }
  @Test func formats() {
      let c = RGBA8(r: 255, g: 12, b: 1, a: 255)
      #expect(ColorFormat.hex.string(c) == "#FF0C01")
      #expect(ColorFormat.hexNoHash.string(c) == "FF0C01")
      #expect(ColorFormat.cssRGBA.string(c) == "rgba(255, 12, 1, 1)")
      #expect(ColorFormat.rgb.string(c) == "255, 12, 1")
  }
  ```

  `TestImages` is a test helper in `Tests/ImagingTests/TestImages.swift` that builds sRGB `CGImage`s with a `CGContext`.

- [ ] **Step 2: Run the tests to verify they fail**

  Run: `swift test --scratch-path $B/spm-test --filter ImagingTests`

  Expected: compile failure, `PixelReader` not found.

- [ ] **Step 3: Implement `PixelReader` and `ColorFormat`**

  - Approach: `image.cropping(to:)` the clamped rect, then draw it into a small `CGContext` (sRGB, `premultipliedLast`, 8 bpc) sized to that rect.
  - Never draw the whole image. A whole-image draw is the full-size copy the constraints forbid.

- [ ] **Step 4: Run the tests to verify they pass**

  Same command. Expected: 5 passed.

- [ ] **Step 5: Commit**

  `git commit -am "imaging: sRGB pixel reader and colour formats"` (run `git add` on the new files first).

---

### Task 3: File names, save format, encoding, saving

**Files:**
- Create: `Sources/Imaging/FileNameTemplate.swift`, `SaveFormat.swift`, `ImageEncoder.swift`, `SaveService.swift`
- Test: `Tests/ImagingTests/FileNameTemplateTests.swift`, `SaveServiceTests.swift`

**Interfaces:**
- Produces:
  - `public enum FileNameTemplate { public static func render(_ template: String, date: Date, timeZone: TimeZone) -> String }`
  - `public enum SaveFormat: String, CaseIterable, Sendable { case auto, png, jpeg, heic }`
  - `public enum ImageEncoder { public static func resolvedFormat(_ f: SaveFormat, for image: CGImage) -> SaveFormat; public static func encode(_ image: CGImage, as f: SaveFormat, downscaleTo1x: Bool, scale: CGFloat) throws -> Data }`
    - `resolvedFormat` never returns `.auto`.
  - `public enum SaveError: Error, Equatable { case folderUnavailable(URL), encodeFailed, writeFailed(String) }`
  - `public struct SaveService: Sendable { public init(folder: URL, template: String, format: SaveFormat, downscaleTo1x: Bool); public func save(_ image: CGImage, scale: CGFloat, date: Date) async throws -> URL }`

- [ ] **Step 1: Write the failing tests**

  ```swift
  // %T = 4 lowercase base-26 letters of (26^3 + quarter-seconds since local midnight).
  // Matches Shottr's real file SCR-20261114-qahe.png, created 18:19:16.5 IST.
  @Test func shottrSuffixMatchesObservedFile() {
      let ist = TimeZone(identifier: "Asia/Kolkata")!
      let d = date(2026, 11, 14, 18, 19, 16, ist).addingTimeInterval(0.5)
      #expect(FileNameTemplate.render("SCR-%Y%m%d-%T", date: d, timeZone: ist) == "SCR-20261114-qahe")
  }
  @Test func suffixSortsChronologically() {
      let tz = TimeZone(identifier: "UTC")!
      let a = FileNameTemplate.render("%T", date: date(2026, 1, 1, 9, 0, 0, tz), timeZone: tz)
      let b = FileNameTemplate.render("%T", date: date(2026, 1, 1, 9, 0, 1, tz), timeZone: tz)
      #expect(a < b && a.count == 4)
  }
  @Test func dateTokens() {
      let tz = TimeZone(identifier: "UTC")!
      #expect(FileNameTemplate.render("%Y-%m-%d %H.%M.%S", date: date(2026, 3, 4, 5, 6, 7, tz), timeZone: tz) == "2026-03-04 05.06.07")
  }
  @Test func neverEmitsPathSeparatorsOrColons() {
      let tz = TimeZone(identifier: "UTC")!
      #expect(!FileNameTemplate.render("a/b:c", date: .now, timeZone: tz).contains(where: { "/:".contains($0) }))
  }
  @Test func autoPicksPNGForFlatUIAndHEICForPhoto() {
      #expect(ImageEncoder.resolvedFormat(.auto, for: TestImages.flatUI(width: 400, height: 300)) == .png)
      #expect(ImageEncoder.resolvedFormat(.auto, for: TestImages.noise(width: 400, height: 300)) == .heic)
  }
  @Test func saveToMissingFolderThrows() async {
      let s = SaveService(folder: URL(fileURLWithPath: "/nonexistent-\(UUID())"), template: "x", format: .png, downscaleTo1x: false)
      await #expect(throws: SaveError.self) { try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 2, date: .now) }
  }
  @Test func saveAddsSuffixOnCollision() async throws {
      let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let s = SaveService(folder: dir, template: "shot", format: .png, downscaleTo1x: false)
      let u1 = try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 1, date: .now)
      let u2 = try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 1, date: .now)
      #expect(u1.lastPathComponent == "shot.png" && u2.lastPathComponent == "shot-2.png")
  }
  @Test func downscaleHalvesRetina() throws {
      let data = try ImageEncoder.encode(TestImages.flatUI(width: 400, height: 200), as: .png, downscaleTo1x: true, scale: 2)
      let src = CGImageSourceCreateWithData(data as CFData, nil)!
      #expect(CGImageSourceCreateImageAtIndex(src, 0, nil)!.width == 200)
  }
  ```

  Helpers:
  - `date(…)` is a test helper built with `DateComponents`.
  - Add `flatUI` and `noise` to `TestImages`. `flatUI` uses ≤ 16 distinct colours in blocks. `noise` uses a seeded pseudo-random RGB per pixel.

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter ImagingTests`

  Expected: compile failure.

- [ ] **Step 3: Implement**

  - **Tokens:** `%Y %m %d %H %M %S %T`. Unknown tokens pass through literally. Replace `/` and `:` with `-` in the output.
  - **`%T` algorithm:** `n = 17576 + Int(secondsSinceLocalMidnight * 4)`. Write `n` as exactly 4 base-26 digits (`a`=0), most significant first.
  - **Auto:**
    - Sample `PixelReader.downsample(image, to: 64)`.
    - Count distinct colours after quantising to 5 bits per channel.
    - If there are more than 1,500 distinct colours, choose `.heic`; otherwise `.png`.
    - The 1,500 cutoff is the builder's to tune (spec §9). Keep it a named constant.
  - **Encoding:** `CGImageDestination` with these UTTypes: PNG `.png`, JPEG quality 0.9, HEIC quality 0.85.
  - **Downscaling:** draw into a context at `width/scale × height/scale` with high interpolation.
  - **`SaveService.save`:**
    - Runs its work in `Task.detached`.
    - Checks that the folder exists and is writable, otherwise throws `.folderUnavailable`.
    - Writes atomically.
    - Collision suffixes are `-2`, `-3`, …

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all ImagingTests pass.

- [ ] **Step 5: Commit**

  `git add Sources/Imaging Tests/ImagingTests && git commit -m "imaging: filename template, auto format, encoder, save service"`

---

### Task 4: Settings and hotkeys

**Files:**
- Create: `Sources/AppShell/Settings.swift`, `Hotkey.swift`, `HotkeyCenter.swift`, `ShortcutRecorderView.swift`
- Test: `Tests/AppShellTests/SettingsTests.swift`, `HotkeyTests.swift`

**Interfaces:**
- Produces:
  - `public enum HotkeyAction: String, CaseIterable, Codable, Sendable { case fullscreen, area, repeatArea, activeWindow, anyWindow, delayed, ocr }`
  - `public struct Hotkey: Codable, Hashable, Sendable { public var keyCode: UInt32; public var modifiers: NSEvent.ModifierFlags.RawValue; public var carbonModifiers: UInt32 { get }; public var displayString: String { get } }`
  - `public enum HotkeyError: Error, Equatable { case alreadyTaken, registrationFailed(OSStatus) }`
  - `@MainActor public final class HotkeyCenter`:
    - `func register(_ hk: Hotkey, for action: HotkeyAction) -> HotkeyError?`, where `nil` means success
    - `func unregister(_ action: HotkeyAction)`
    - `func pauseAll()`, `func resumeAll()`
    - `var onTrigger: ((HotkeyAction) -> Void)?`
    - `nonisolated static func mapStatus(_ s: OSStatus) -> HotkeyError?`
  - `public enum AreaPresentation: String, Sendable { case editor, thumbnail }`
  - `ThumbnailHide` is defined in `Editor` (Task 12) and imported here.
  - `public enum CaptureCursor: String, Sendable { case auto, include, exclude }`
  - `public enum WindowBackground: String, Sendable { case transparent, trimShadow }`
  - `@MainActor public final class Settings`, built on an injected `UserDefaults`, with `static let shared`. Properties and defaults:

    | Property | Default |
    |---|---|
    | `afterCaptureShow: Bool` | true |
    | `afterCaptureCopy: Bool` | true |
    | `afterCaptureSave: Bool` | false |
    | `areaPresentation` | `.editor` |
    | `thumbnailHide` | `.auto` |
    | `saveFolder: URL` | `~/Desktop` |
    | `saveFormat` | `.auto` |
    | `downscaleRetina` | false |
    | `fileNameTemplate` | `"SCR-%Y%m%d-%T"` |
    | `captureCursor` | `.exclude` |
    | `windowBackground` | `.transparent` |
    | `escCopies` | true |
    | `hotkeys: [HotkeyAction: Hotkey]` | fullscreen ⌘⇧1 (keyCode 0x12), area ⌘⇧2 (0x13) |
    | `lastArea: StoredArea?` | `nil` |
    | `launchAtLogin` | false |
    | `hideMenuBarIcon` | false |
    | `hotkeyErrors: [HotkeyAction: HotkeyError]` | `[:]` (in memory only, not persisted) |

    `public struct StoredArea: Codable, Equatable, Sendable { public var cgRect: CGRect; public var displayID: UInt32 }`

  `Wallpaper` and `Solid` window backgrounds arrive in phase 2 with the backdrop renderer.

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test @MainActor func defaults() {
      let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
      #expect(s.afterCaptureCopy && s.afterCaptureShow && !s.afterCaptureSave)
      #expect(s.fileNameTemplate == "SCR-%Y%m%d-%T")
      #expect(s.hotkeys[.area] == Hotkey(keyCode: 0x13, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue))
  }
  @Test @MainActor func roundTripsLastArea() {
      let d = UserDefaults(suiteName: "t-\(UUID())")!
      Settings(defaults: d).lastArea = StoredArea(cgRect: CGRect(x: 10, y: 20, width: 300, height: 200), displayID: 7)
      #expect(Settings(defaults: d).lastArea?.cgRect.width == 300)
  }
  @Test func carbonModifiers() {
      let hk = Hotkey(keyCode: 0x1F, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)
      #expect(hk.carbonModifiers == UInt32(controlKey | optionKey | cmdKey))
      #expect(hk.displayString == "⌃⌥⌘O")
  }
  @Test func osStatusMapsToAlreadyTaken() {
      #expect(HotkeyCenter.mapStatus(OSStatus(eventHotKeyExistsErr)) == .alreadyTaken)
      #expect(HotkeyCenter.mapStatus(noErr) == nil)
  }
  @Test @MainActor func duplicateHotkeyIsRejected() {
      let c = HotkeyCenter()
      let hk = Hotkey(keyCode: 0x13, modifiers: NSEvent.ModifierFlags([.command, .shift, .option, .control]).rawValue)
      _ = c.register(hk, for: .area)
      #expect(c.register(hk, for: .fullscreen) == .alreadyTaken)
      c.unregister(.area)
  }
  ```

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter AppShellTests`

  Expected: compile failure.

- [ ] **Step 3: Implement**

  - **Settings:**
    - Codable values are stored as JSON `Data`.
    - `saveFolder` is stored as a path string.
    - `Settings` is a plain class, not `@Observable`; the AppKit panes read and write its properties directly. Post `Settings.didChange`, a `Notification.Name`, from each setter so `AppDelegate` can re-register hotkeys.
  - **Display string:** modifier glyphs in the order ⌃⌥⇧⌘, then the key name. Use a small keyCode→name table for letters, digits, F-keys, arrows, space, return and escape.
  - **`HotkeyCenter`:**
    - Installs one `InstallEventHandler` on `GetApplicationEventTarget()` for `kEventHotKeyPressed`. Map the `EventHotKeyID.id` to an action.
    - Signature: `OSType` `"SNPL"`.
    - Check for in-app duplicates before calling `RegisterEventHotKey`. Pass `OptionBits(kEventHotKeyExclusive)` as the options.
  - **`ShortcutRecorderView: NSControl`:**
    - Click to record: it calls `HotkeyCenter.pauseAll()` and captures the next keyDown that has at least one of ⌘⌃⌥.
    - Esc cancels and Delete clears.
    - It calls `onChange(Hotkey?)`, then `resumeAll()`.

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all AppShellTests pass.

- [ ] **Step 5: Commit**

  `git commit -m "appshell: settings store, carbon hotkeys, shortcut recorder"`

---

### Task 5: Capture service, geometry, permissions

**Files:**
- Create: `Sources/Capture/ScreenGeometry.swift`, `DisplayInfo.swift`, `CaptureError.swift`, `CaptureService.swift`, `Permissions.swift`
- Modify: `Sources/Snapline/main.swift` (adds `--bench-capture`)
- Test: `Tests/CaptureTests/ScreenGeometryTests.swift`, `CaptureServiceTests.swift`

**Interfaces:**
- Consumes: `PixelReader` (Task 2).
- Produces:
  - `public struct DisplayInfo: Sendable, Equatable { public var id: CGDirectDisplayID; public var appKitFrame: CGRect; public var scale: CGFloat; public var safeTopInset: CGFloat; public init(…) }`
    - `appKitFrame` is in global AppKit points (bottom-left origin).
    - `safeTopInset` comes from `NSScreen.safeAreaInsets.top` and covers the notch.
    - `@MainActor static func all() -> [DisplayInfo]`, built from `NSScreen.screens`. The ID comes from `deviceDescription["NSScreenNumber"]`.
    - `@MainActor static func containingMouse() -> DisplayInfo`
    - `@MainActor static var primaryHeight: CGFloat`, which is `NSScreen.screens[0].frame.height`
  - `public enum ScreenGeometry`:
    - `static func appKitToCG(_ r: CGRect, primaryHeight: CGFloat) -> CGRect`
    - `static func cgToAppKit(_ r: CGRect, primaryHeight: CGFloat) -> CGRect`
    - `static func pixelRect(forLocal r: CGRect, in display: DisplayInfo) -> CGRect`
      - `r` is in display-local points with a bottom-left origin. The result is a top-left pixel rect, rounded outward to whole pixels.
  - `public struct CapturedImage: @unchecked Sendable { public let image: CGImage; public let display: DisplayInfo }`
  - `public enum CaptureError: Error, Equatable { case permissionDenied, windowNotFound, failed(String) }`
  - `public actor CaptureService`:
    - `init()`
    - `func captureDisplay(_ d: DisplayInfo, showsCursor: Bool) async throws(CaptureError) -> CapturedImage`
    - `func captureRect(cgRect: CGRect, display: DisplayInfo, showsCursor: Bool) async throws(CaptureError) -> CGImage`
    - `func captureWindow(id: CGWindowID, ignoreShadow: Bool) async throws(CaptureError) -> CGImage`
    - `func prefetchShareableContent()`
    - `nonisolated static func mapError(_ e: Error) -> CaptureError`
    - `nonisolated static func isLikelyUnpainted(_ img: CGImage) -> Bool`
    - `nonisolated static func isFresh(fetchedAt: Date?, now: Date, ttl: TimeInterval) -> Bool`
    - The `SCShareableContent` cache is plain actor state (`content`, `fetchedAt`) with a 2 s TTL. It is not a generic cache type, because `SCShareableContent` isn't `Sendable`.
  - `public enum Permissions { static var screenCaptureGranted: Bool; static func requestScreenCapture(); static func openScreenCaptureSettings(); static var accessibilityGranted: Bool }`
    - The settings URL is `x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`.

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func appKitToCGFlipsAroundPrimaryHeight() {
      // primary 1280×832 pt; rect 100pt from bottom
      let r = ScreenGeometry.appKitToCG(CGRect(x: 10, y: 100, width: 50, height: 40), primaryHeight: 832)
      #expect(r == CGRect(x: 10, y: 692, width: 50, height: 40))
      #expect(ScreenGeometry.cgToAppKit(r, primaryHeight: 832) == CGRect(x: 10, y: 100, width: 50, height: 40))
  }
  @Test func externalDisplayAboveAndLeft() {   // LG 4K at 1920×1080pt, scale 2, placed left of and above the primary
      let d = DisplayInfo(id: 2, appKitFrame: CGRect(x: -1920, y: 832, width: 1920, height: 1080), scale: 2, safeTopInset: 0)
      #expect(ScreenGeometry.pixelRect(forLocal: CGRect(x: 0, y: 0, width: 10.25, height: 10), in: d)
              == CGRect(x: 0, y: 2140, width: 21, height: 20))
  }
  @Test func declinedErrorMapsToPermissionDenied() {
      let e = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
      #expect(CaptureService.mapError(e) == .permissionDenied)
  }
  @Test func blankImageIsDetectedAsUnpainted() {
      #expect(CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (0, 0, 0, 255))))
      #expect(CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (0, 0, 0, 0))))
      #expect(!CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (30, 30, 30, 255))))
  }
  @Test func shareableContentFreshness() {
      let t0 = Date(timeIntervalSince1970: 0)
      #expect(!CaptureService.isFresh(fetchedAt: nil, now: t0, ttl: 2))
      #expect(CaptureService.isFresh(fetchedAt: t0, now: t0 + 1.9, ttl: 2))
      #expect(!CaptureService.isFresh(fetchedAt: t0, now: t0 + 2.1, ttl: 2))
  }
  ```

  Copy `TestImages` into `Tests/CaptureTests/` (a test helper; duplicating it is fine).

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter CaptureTests`

  Expected: compile failure.

- [ ] **Step 3: Implement**

  - **`captureDisplay`:**
    - Calls `SCScreenshotManager.captureScreenshot(rect:configuration:)`, with `rect` = the display's frame converted to CG global points.
    - Config: `width`/`height` = points × scale, `showsCursor`, `dynamicRange = .sdr`, `displayIntent = .canonical`.
    - Use `output.sdrImage`.
    - If `isLikelyUnpainted` is true, retry once and return the second result whatever it is; a truly black screen is legitimate.
  - **`isLikelyUnpainted`:** returns true when the four 1-px corner samples and the centre sample are all alpha 0, or all exactly RGB (0,0,0).
  - **`captureWindow`:**
    - Looks up the `SCWindow` by ID in `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`, using the actor's 2 s cache.
    - Uses `SCContentFilter(desktopIndependentWindow:)` and `captureScreenshot(contentFilter:configuration:)` with `ignoreShadows = ignoreShadow`.
  - **`mapError`:** `SCStreamError.userDeclined` and a false `CGPreflightScreenCaptureAccess()` become `.permissionDenied`. Never fall back to any other capture API.

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all CaptureTests pass.

- [ ] **Step 5: Measure raw capture latency, before any overlay work**

  - `--bench-capture` in `main.swift` captures the display under the mouse 11 times with `captureDisplay`, drops the first, and prints `capture-ms median=<m> max=<x> first=<f>` before exiting.
  - Run `make app && make bench` with the mouse on the built-in screen, then again with it on the LG 4K.
  - **Gate:** if the median is above 70 ms on either screen, stop and report to the user before Task 7. That leaves too little of the 100 ms budget, and the overlay design must change, e.g. by showing a live overlay first and swapping the frozen image in.

- [ ] **Step 6: Commit**

  `git commit -m "capture: SCK screenshot service, geometry, permissions, capture bench"`

---

### Task 6: Selection model and window hit-testing (pure)

**Files:**
- Create: `Sources/Overlay/SelectionModel.swift`, `Sources/Overlay/WindowHitTester.swift`
- Test: `Tests/OverlayTests/SelectionModelTests.swift`, `WindowHitTesterTests.swift`

**Interfaces:**
- Produces:
  - `public enum Handle: CaseIterable, Sendable { case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, body }`
  - `public struct SelectionModel: Sendable`:
    - `init(bounds: CGRect)` (display-local points)
    - `var rect: CGRect?`
    - `mutating func mouseDown(at p: CGPoint)`
    - `mutating func mouseDragged(to p: CGPoint, shift: Bool)`
    - `mutating func mouseUp(at p: CGPoint)`
    - `mutating func nudge(dx: CGFloat, dy: CGFloat, resize: Bool)`
    - `func handle(at p: CGPoint, tolerance: CGFloat) -> Handle?`
    - `static let minimumDrag: CGFloat = 3`
    - When the mouse goes down on a handle of an existing rect, that handle drives resize or move. Otherwise a new rect starts.
    - `shift` keeps the rect square.
  - `public struct WindowCandidate: Sendable, Equatable { public var id: CGWindowID; public var cgFrame: CGRect; public var layer: Int; public var ownerPID: pid_t; public var alpha: Double }`
  - `public enum WindowHitTester`:
    - `static func candidates() -> [WindowCandidate]`, a front-to-back list from `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)`
    - `static func window(at cgPoint: CGPoint, in list: [WindowCandidate], excludingPID: pid_t) -> WindowCandidate?`
      - Returns the first candidate with layer 0 and alpha > 0 that contains the point and is not owned by `excludingPID`.

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func dragCreatesRect() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
      m.mouseDown(at: CGPoint(x: 100, y: 100)); m.mouseDragged(to: CGPoint(x: 300, y: 50), shift: false); m.mouseUp(at: CGPoint(x: 300, y: 50))
      #expect(m.rect == CGRect(x: 100, y: 50, width: 200, height: 50))
  }
  @Test func tinyDragIsNotASelection() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
      m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 12, y: 11), shift: false); m.mouseUp(at: CGPoint(x: 12, y: 11))
      #expect(m.rect == nil)
  }
  @Test func selectionClampsToStartDisplay() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1280, height: 832))
      m.mouseDown(at: CGPoint(x: 1200, y: 800)); m.mouseDragged(to: CGPoint(x: 1500, y: 1000), shift: false); m.mouseUp(at: CGPoint(x: 1500, y: 1000))
      #expect(m.rect == CGRect(x: 1200, y: 800, width: 80, height: 32))
  }
  @Test func shiftMakesSquare() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000))
      m.mouseDown(at: .zero); m.mouseDragged(to: CGPoint(x: 200, y: 50), shift: true)
      #expect(m.rect?.width == m.rect?.height)
  }
  @Test func dragBodyMovesWithinBounds() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
      m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 110, y: 110), shift: false); m.mouseUp(at: CGPoint(x: 110, y: 110))
      m.mouseDown(at: CGPoint(x: 50, y: 50)); m.mouseDragged(to: CGPoint(x: 1000, y: 50), shift: false)
      #expect(m.rect?.maxX == 500 && m.rect?.width == 100)
  }
  @Test func nudgeResizeAndMove() {
      var m = SelectionModel(bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
      m.mouseDown(at: CGPoint(x: 10, y: 10)); m.mouseDragged(to: CGPoint(x: 110, y: 110), shift: false); m.mouseUp(at: CGPoint(x: 110, y: 110))
      m.nudge(dx: 1, dy: 0, resize: false); #expect(m.rect?.minX == 11)
      m.nudge(dx: 1, dy: 0, resize: true);  #expect(m.rect?.width == 101)
  }
  @Test func hitTesterSkipsOwnAndNonZeroLayers() {
      let list = [WindowCandidate(id: 1, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 25, ownerPID: 9, alpha: 1),
                  WindowCandidate(id: 2, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 0, ownerPID: 42, alpha: 1),
                  WindowCandidate(id: 3, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 0, ownerPID: 9, alpha: 1)]
      #expect(WindowHitTester.window(at: CGPoint(x: 5, y: 5), in: list, excludingPID: 42)?.id == 3)
  }
  ```

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter OverlayTests`

  Expected: compile failure.

- [ ] **Step 3: Implement both types**

  - A drag shorter than `minimumDrag` in both axes leaves `rect` nil.
  - All results are clamped to `bounds`.
  - Moving keeps the size and shifts the rect back inside `bounds`.

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all OverlayTests pass.

- [ ] **Step 5: Commit**

  `git commit -m "overlay: selection model and window hit-testing"`

---

### Task 7: Overlay UI (frozen screen, dim, handles, size label, loupe)

**Files:**
- Create: `Sources/Overlay/OverlayPanel.swift`, `OverlayPanelPool.swift`, `OverlayLayers.swift`, `LoupeLayer.swift`, `OverlayController.swift`

**Interfaces:**
- Consumes: `SelectionModel`, `WindowHitTester` (Task 6), `CaptureService`, `DisplayInfo`, `ScreenGeometry` (Task 5), `PixelReader`, `ColorFormat` (Task 2).
- Produces:
  - `public enum OverlayMode: Sendable { case area, window }`
  - `public enum OverlayResult { case area(CGImage, DisplayInfo, localRect: CGRect), window(CGWindowID), cancelled }`
    - `.area` carries the selected region from the frozen capture, so no second capture happens. It is **redrawn into its own bitmap context** of exactly the crop size, because `cropping(to:)` alone would keep the whole 33–59 MB frame alive.
  - `@MainActor public final class OverlayController`:
    - `init(capture: CaptureService)`
    - `func rebuildPool()`
    - `func run(mode: OverlayMode, showsCursor: Bool, triggeredAt: ContinuousClock.Instant) async -> OverlayResult`
      - `triggeredAt` is taken in the Carbon hotkey handler, or the menu action, by the caller.
    - It logs `overlay-latency-ms=<n>` at `.notice` itself.

- [ ] **Step 1: Implement the panel and the pool**

  `OverlayPanel: NSPanel`:
  - `styleMask: [.borderless, .nonactivatingPanel]`
  - `level = .screenSaver`
  - `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`
  - `animationBehavior = .none`, `hasShadow = false`, `isOpaque = true`
  - `canBecomeKey` returns true
  - `ignoresMouseEvents = true` while hidden

  `OverlayPanelPool` keeps one panel per `NSScreen`:
  - Each panel is ordered front once at alpha 0 and then ordered out (warm-up).
  - The pool rebuilds on `NSApplication.didChangeScreenParametersNotification` and `NSWorkspace.didWakeNotification`.

- [ ] **Step 2: Implement the layers**

  On the panel's `contentView.layer`, from bottom to top:
  1. `imageLayer`, whose contents is the frozen `CGImage`, with `contentsGravity = .resize` and `magnificationFilter = .nearest`.
  2. `dimLayers`: **four** plain `CALayer`s (top, bottom, left and right of the selection), black at 0.35 alpha. They are only re-framed, never re-rasterised. Before the first drag, one of them covers the whole screen.
  3. `borderLayer`, a 1 pt white stroke.
  4. Eight 7 pt square `handleLayers`.
  5. `sizeLabel`, a `CATextLayer` showing `"\(pxW)×\(pxH)"` on a dark rounded background, just outside the selection's bottom-right corner, flipped inward near the screen edge, and kept below `display.safeTopInset` (the notch).
  6. `LoupeLayer`:
     - 120×120 pt, offset from the cursor by +20/−20 pt, flipped near edges, and kept below the notch.
     - Its `contents` is set **once per run** to the same frozen `CGImage`, with `magnificationFilter = .nearest`.
     - Each mouse move only updates `contentsRect` to the normalised 15×15-pixel window around the cursor. No cropping or copying happens per move.
     - It shows a crosshair sublayer and a hex label, from a 1-pixel `PixelReader.color` read.

  Every update runs inside `CATransaction.begin(); CATransaction.setDisableActions(true) … commit()`. No view `draw(_:)` overrides.

- [ ] **Step 3: Implement the controller flow**

  `run(mode:showsCursor:)`:
  1. Find `DisplayInfo.containingMouse()` and `captureDisplay` it.
  2. Set its `imageLayer`, show its panel, and make it key.
  3. Measure `triggeredAt`→now inside `CATransaction.setCompletionBlock` of the transaction that shows the image, so the measurement covers the committed frame, then log it.
  4. Then capture and show the remaining displays one at a time.

  Input handling:
  - Each panel's content view adds an `NSTrackingArea` with `[.mouseMoved, .activeAlways, .inVisibleRect]`, so non-key panels still get hover for the loupe and window highlighting.
  - Mouse events feed that display's `SelectionModel`.
  - Keyboard events are accepted only by the key panel. Ignore synthetic keyboard events (macshot #477): accept an event only if `cgEvent.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue)`. Verify by hand in Step 5(g); if real keys get rejected, fall back to `.eventSourceUnixProcessID == 0`.
  - Keys:
    - Return confirms.
    - Esc cancels.
    - Arrows nudge (⇧ resizes).
    - Space toggles `.area` ↔ `.window`.
  - In `.window` mode, mouseMoved hit-tests with `WindowHitTester` (list fetched once per run). The hovered window's frame is shown as the selection with a blue tint, and a click returns `.window(id)`.
  - In `.area` mode, mouseUp with a non-nil rect returns `.area(image.cropping(to: ScreenGeometry.pixelRect(forLocal:in:))!, display, localRect)`.

  On finish:
  - Hide all panels.
  - Set `imageLayer.contents = nil` on every panel so the frozen images are freed.
  - Set `ignoresMouseEvents = true`.

  Respect `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`: there are no animations anyway, so make sure there are none.

- [ ] **Step 4: Build**

  Run: `make app`

  Expected: the build succeeds with no warnings in `Sources/Overlay`.

- [ ] **Step 5: Manual verification (user at keyboard), with a temporary menu item "Debug: Area" that calls `run(mode: .area, showsCursor: false, triggeredAt: .now)` and logs the result size**

  Expected:
  - (a) On both the built-in screen and the LG, the frozen screen appears instantly with the dim, and the loupe follows the cursor with the hex value.
  - (b) The size label shows pixel sizes: on the built-in 2× screen a 100 pt drag shows `200×…`.
  - (c) Dragging past the screen edge clamps.
  - (d) Space switches to window highlighting.
  - (e) Esc returns `.cancelled`.
  - (f) `log stream --level info --predicate 'subsystem == "dev.snapline.Snapline"'` shows `overlay-latency-ms` for each run. It must be ≤ 100 ms on every run, including the first after launch.
  - (g) Return, Esc and the arrow keys work. A synthetic ⌘C (`osascript -e 'tell application "System Events" to keystroke "c" using command down'`) does not confirm the selection.
  - (h) Moving between screens updates the loupe on the non-key screen too.

- [ ] **Step 6: Commit**

  `git commit -m "overlay: frozen-screen selection overlay with loupe"`

---

### Task 8: Annotation model and undoable document

**Files:**
- Create: `Sources/Annotations/Annotation.swift`, `AnnotationStyle.swift`, `EditorDocument.swift`, `AnnotationGeometry.swift`
- Test: `Tests/AnnotationsTests/EditorDocumentTests.swift`, `AnnotationGeometryTests.swift`

**Interfaces:**
- Produces:
  - `public struct RGBAColor: Codable, Hashable, Sendable { r, g, b, a: Double; static let palette: [RGBAColor] }`
    - The eight palette colours from Global Constraints, in order. `palette[0]` is `#FF0C01`.
  - `public enum LineStyle: String, Codable, Sendable { case solid, dashed }`
  - `public enum FillMode: String, Codable, Sendable { case none, translucent, opaque }`
  - `public struct AnnotationStyle: Codable, Hashable, Sendable { color: RGBAColor; sizeStep: Int; line: LineStyle; fill: FillMode; static let `default` }`
    - The default uses `palette[0]`, step 2, solid, none.
    - `var strokeWidth: CGFloat` maps steps 0…7 to `[1.5, 2, 3, 4, 6, 8, 12, 16]`.
    - `var fontSize: CGFloat` maps steps 0…7 to `[12, 14, 18, 24, 32, 40, 56, 72]`.
  - `public enum Shape: Codable, Hashable, Sendable { case arrow(from: CGPoint, to: CGPoint), line(from: CGPoint, to: CGPoint), rect(CGRect), oval(CGRect), freehand([CGPoint]), text(origin: CGPoint, string: String) }`
  - `public struct Annotation: Codable, Hashable, Identifiable, Sendable { id: UUID; shape: Shape; style: AnnotationStyle }`
    - All coordinates are in image **pixels**, top-left origin.
  - `public enum EditOp: Equatable, Sendable { case add(Annotation), remove(Annotation), update(old: Annotation, new: Annotation), crop(old: CGRect, new: CGRect) }`
  - `public struct EditorDocument: Sendable`:
    - `init(imageSize: CGSize)`
    - `private(set) var annotations: [Annotation]`
    - `private(set) var cropRect: CGRect`
    - `mutating func apply(_ op: EditOp)`
    - `mutating func undo() -> EditOp?`
    - `mutating func redo() -> EditOp?`
    - `var canUndo: Bool`, `var canRedo: Bool`
    - `func annotation(at p: CGPoint, tolerance: CGFloat) -> Annotation?`, returning the topmost hit
  - `public enum AnnotationGeometry`:
    - `static func bounds(_ a: Annotation) -> CGRect`, which includes the stroke width and arrow head
    - `static func hitTest(_ a: Annotation, _ p: CGPoint, tolerance: CGFloat) -> Bool`
    - `static func arrowPath(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPath`
    - `static func strokePath(_ a: Annotation) -> CGPath?`: the path to stroke. Arrow: the shaft only. Line, rect, oval: their outline. Freehand: the Catmull-Rom smoothed polyline. Text: nil.
    - `static func fillPath(_ a: Annotation) -> CGPath?`: the arrow head triangle, or the rect/oval when `fill != .none`; otherwise nil.
    - These two functions are the **single source of geometry** for both `CAShapeLayer`s on screen (Task 10) and `AnnotationRenderer` (Task 9).

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func addUndoRedo() {
      var d = EditorDocument(imageSize: CGSize(width: 800, height: 600))
      let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 10, y: 10, width: 50, height: 50)), style: .default)
      d.apply(.add(a)); #expect(d.annotations == [a])
      _ = d.undo(); #expect(d.annotations.isEmpty)
      _ = d.redo(); #expect(d.annotations == [a])
  }
  @Test func newEditClearsRedo() {
      var d = EditorDocument(imageSize: CGSize(width: 10, height: 10))
      d.apply(.add(Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 5, y: 5)), style: .default)))
      _ = d.undo(); d.apply(.add(Annotation(id: UUID(), shape: .oval(.zero), style: .default)))
      #expect(!d.canRedo)
  }
  @Test func cropIsUndoableWithoutImages() {
      var d = EditorDocument(imageSize: CGSize(width: 800, height: 600))
      #expect(d.cropRect == CGRect(x: 0, y: 0, width: 800, height: 600))
      d.apply(.crop(old: d.cropRect, new: CGRect(x: 100, y: 100, width: 200, height: 100)))
      _ = d.undo(); #expect(d.cropRect.width == 800)
  }
  @Test func updateReplacesInPlaceKeepingZOrder() {
      var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
      let a = Annotation(id: UUID(), shape: .rect(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
      let b = Annotation(id: UUID(), shape: .oval(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
      d.apply(.add(a)); d.apply(.add(b))
      var a2 = a; a2.shape = .rect(.init(x: 5, y: 5, width: 10, height: 10))
      d.apply(.update(old: a, new: a2)); #expect(d.annotations.map(\.id) == [a.id, b.id])
  }
  @Test func styleTables() {
      #expect(AnnotationStyle.default.strokeWidth == 3 && AnnotationStyle.default.fontSize == 18)
      #expect(RGBAColor.palette.count == 8)
  }
  @Test func hitTestLineWithTolerance() {
      let a = Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 100, y: 0)), style: .default)
      #expect(AnnotationGeometry.hitTest(a, CGPoint(x: 50, y: 4), tolerance: 5))
      #expect(!AnnotationGeometry.hitTest(a, CGPoint(x: 50, y: 20), tolerance: 5))
  }
  @Test func boundsIncludeArrowHead() {
      let a = Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 0, y: 50), to: CGPoint(x: 100, y: 50)), style: .default)
      #expect(AnnotationGeometry.bounds(a).height > AnnotationStyle.default.strokeWidth)
  }
  @Test func topmostHitWins() {
      var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
      let a = Annotation(id: UUID(), shape: .rect(.init(x: 0, y: 0, width: 50, height: 50)), style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))
      var b = a; b.id = UUID()
      d.apply(.add(a)); d.apply(.add(b))
      #expect(d.annotation(at: CGPoint(x: 25, y: 25), tolerance: 3)?.id == b.id)
  }
  ```

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter AnnotationsTests`

  Expected: compile failure.

- [ ] **Step 3: Implement**

  - The undo stack holds `EditOp`s; undo applies the inverse op.
  - **Arrow head:** a filled triangle with length `max(10, width*4)` and half-width `max(5, width*2)`, pointing at `to`. The shaft stops at the head's base.
  - **Hit-testing:**
    - Rect and oval without fill hit on the outline within the tolerance; with fill they hit anywhere inside.
    - Text uses its bounds.
    - Freehand uses its polyline.

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all AnnotationsTests pass.

- [ ] **Step 5: Commit**

  `git commit -m "annotations: value-type model, undoable document, geometry"`

---

### Task 9: Renderer and exporter (one drawing path)

**Files:**
- Create: `Sources/Annotations/AnnotationRenderer.swift`, `Sources/Annotations/Exporter.swift`
- Test: `Tests/AnnotationsTests/RendererTests.swift`

**Interfaces:**
- Consumes: Task 8 types.
- Produces:
  - `public enum AnnotationRenderer { public static func draw(_ a: Annotation, in ctx: CGContext) }`
    - `ctx` is already in image-pixel space with a top-left origin; callers flip it.
    - Text is drawn with Core Text, `NSFont.systemFont`-equivalent `CTFontCreateUIFontForLanguage(.system, size, nil)`, at the annotation's colour. The font size is `style.fontSize × displayScale`; `Exporter` passes the scale.
  - `public enum Exporter { public static func render(base: CGImage, document: EditorDocument, scale: CGFloat) -> CGImage? }`
    - The output is exactly `cropRect` in size (pixels) and uses the base image's colour space.

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func exportDrawsFilledRect() {
      let base = TestImages.solid(width: 100, height: 100, rgba: (255, 255, 255, 255))
      var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
      d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 10, y: 10, width: 30, height: 30)),
                              style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))))
      let out = Exporter.render(base: base, document: d, scale: 1)!
      #expect(PixelReader.color(out, at: CGPoint(x: 25, y: 25)) == RGBA8(r: 255, g: 12, b: 1, a: 255))
      #expect(PixelReader.color(out, at: CGPoint(x: 80, y: 80)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
  }
  @Test func exportRespectsCropAndTopLeftOrigin() {
      let base = TestImages.topRowRed(width: 100, height: 100)
      var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
      d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 50, height: 20)))
      let out = Exporter.render(base: base, document: d, scale: 1)!
      #expect(out.width == 50 && out.height == 20)
      #expect(PixelReader.color(out, at: .zero)?.r == 255)
  }
  @Test func translucentFillIsHalfAlpha() {
      let base = TestImages.solid(width: 20, height: 20, rgba: (255, 255, 255, 255))
      var d = EditorDocument(imageSize: CGSize(width: 20, height: 20))
      d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 20, height: 20)),
                              style: .init(color: .palette[0], sizeStep: 0, line: .solid, fill: .translucent))))
      let g = PixelReader.color(Exporter.render(base: base, document: d, scale: 1)!, at: CGPoint(x: 10, y: 10))!.g
      #expect((120...140).contains(g))
  }
  ```

  The `Annotations` test target needs `Imaging` as a **test-only** dependency for `PixelReader`. Add `TestImages` here too.

- [ ] **Step 2: Run to verify failure**

  Run: `swift test --scratch-path $B/spm-test --filter AnnotationsTests`

  Expected: compile failure.

- [ ] **Step 3: Implement**

  - **Stroke style:** round caps and joins. Dashed lines use the pattern `[width*3, width*2]`.
  - **Translucent fill:** colour at alpha 0.5. **Opaque fill:** alpha 1. With either fill, the stroke is still drawn.
  - **Geometry:** `AnnotationRenderer` must draw only `AnnotationGeometry.strokePath`/`fillPath`, plus Core Text for text. It has no geometry of its own.
  - **Exporter:** create a context of `cropRect.size`, translate by `-cropRect.origin`, flip to a top-left origin, draw the base, then draw each annotation in order.

- [ ] **Step 4: Run tests to verify they pass**

  Expected: all pass.

- [ ] **Step 5: Commit**

  `git commit -m "annotations: shared renderer and exporter"`

---

### Task 10: Editor window shell (toolbar, options bar, canvas, zoom)

**Files:**
- Create: `Sources/Editor/EditorWindowController.swift`, `EditorToolbar.swift`, `OptionsBar.swift`, `CanvasView.swift`, `AnnotationLayer.swift`, `Tool.swift`, `MainMenu.swift`
- Test: `Tests/EditorTests/ToolTests.swift`

**Interfaces:**
- Consumes: `EditorDocument`, `Annotation`, `AnnotationGeometry`, `AnnotationRenderer` (Tasks 8–9), `PixelReader`, `ColorFormat` (Task 2).
- Produces:
  - `public enum Tool: CaseIterable, Sendable { case arrow, text, rectangle, freehand, oval, line, crop }`
    - Phase-1 subset in Shottr order.
    - `var key: Character` is A, T, R, D, O, L, V respectively.
    - `var symbolName: String` (SF Symbols, builder's choice).
    - `static func forKey(_ c: Character) -> Tool?`
    - `var showsLineStyle: Bool` and `var showsFill: Bool`
  - `@MainActor public final class EditorWindowController: NSWindowController`:
    - `init(image: CGImage, scale: CGFloat, escCopies: Bool, actions: EditorActions)`
    - `var document: EditorDocument`
    - `var currentTool: Tool`
    - `var currentStyle: AnnotationStyle`
    - `func apply(_ op: EditOp)`, which updates the document, layers and undo menu state
  - `public struct EditorActions { copy, save, saveAs, pin: @MainActor (CGImage) -> Void; public init(…) }`
    - Pin is wired in phase 2. In phase 1 the Pin button is visible but disabled.
  - `@MainActor public enum MainMenu { static func install(target: AnyObject?) }`. It builds `NSApp.mainMenu` in code, since a SwiftPM app has no nib:
    - **App menu:** About, Settings… ⌘,, Quit ⌘Q.
    - **File:** Copy Image ⌘⇧C, Save ⌘S, Save As… ⌘⇧S, Open… ⌘⇧O, Open From Clipboard ⌘⇧V, Close ⌘W.
    - **Edit:** Undo ⌘Z, Redo ⌘⇧Z, Cut/Copy/Paste/Select All (standard selectors for the text editor), Delete, Reset Crop.
    - **View:** Zoom In ⌘+, Zoom Out ⌘−, Fit ⌘1, 100% ⌘0, Zoom to Selection ⌘2.
    - Editor items use first-responder `#selector`s handled by `EditorWindowController`.
  - Activation policy: while at least one editor window is open the app is `.regular` (Dock icon and menu bar visible, as Shottr does), and it returns to `.accessory` when the last one closes. Call `NSApp.activate()` when an editor opens.
  - `@MainActor final class CanvasView: NSView`:
    - `func layer(for id: UUID) -> AnnotationLayer?`
    - `func sync(with doc: EditorDocument)`, which adds, removes or updates only the changed layers
    - `func imagePoint(from event: NSEvent) -> CGPoint`

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func toolKeysMatchShottr() {
      #expect(Tool.forKey("a") == .arrow && Tool.forKey("T") == .text && Tool.forKey("r") == .rectangle)
      #expect(Tool.forKey("d") == .freehand && Tool.forKey("o") == .oval && Tool.forKey("l") == .line && Tool.forKey("v") == .crop)
      #expect(Tool.allCases == [.arrow, .text, .rectangle, .freehand, .oval, .line, .crop])
      #expect(Tool.rectangle.showsFill && !Tool.arrow.showsFill && Tool.line.showsLineStyle)
  }
  ```

- [ ] **Step 2: Run, verify failure, implement `Tool`, run, verify pass**

  Run: `swift test --scratch-path $B/spm-test --filter EditorTests`

- [ ] **Step 3: Implement the window**

  - Titled, closable, resizable, miniaturizable. `titleVisibility = .hidden`, `toolbarStyle = .unified`.
  - Initial content size: the image at 1 pt per pixel ÷ scale, fitted within 80% of the cursor screen's `visibleFrame`.
  - `isReleasedWhenClosed = false`. The controller is dropped by its owner on close, so memory returns to idle.

- [ ] **Step 4: Implement the `NSToolbar` items, left to right**

  1. `actions`: an `NSSegmentedControl` (`.momentary`) with Copy, Save and Pin SF Symbols. Tooltips: "Copy (Esc or ⌘C)", "Save (⌘S)", "Pin to Screen (⌘P)".
  2. `drag`: a small view that starts the drag-out (Task 12 wires it).
  3. `tools`: an `NSSegmentedControl` (`.selectOne`) over `Tool.allCases`, with tooltips such as "Arrow (A)".
  4. Flexible space.
  5. `info`: a horizontal stack with a 12 pt colour swatch, the hex string plus "Tab to copy", the crop size `W×H px`, and the zoom `NN%`.

  Text colours: `#282828` in light mode and `#D0D0D0` in dark for labels; `#747474` / `#A2A2A2` for info. Use `NSColor(name:dynamicProvider:)`.

- [ ] **Step 5: Implement `OptionsBar`**

  A 48 pt bottom bar that is a plain `NSView` (Auto Layout) under the scroll view. Contents:
  - a colour button that opens an `NSPopover` with eight palette swatches
  - an `NSSlider` with 8 tick marks (0–7, `allowsTickMarkValuesOnly`)
  - a line-style segmented control (solid/dashed), visible when `currentTool.showsLineStyle`
  - a fill segmented control (none/translucent/opaque), visible when `showsFill`

  Changing a control updates `currentStyle`. If an annotation is selected, it also applies `.update`.

- [ ] **Step 6: Implement `CanvasView`, `AnnotationLayer` and zoom**

  - `CanvasView` is the `documentView` of an `NSScrollView` with `allowsMagnification = true`, `minMagnification = 0.1` and `maxMagnification = 16`. It is layer-backed with `layerContentsRedrawPolicy = .never`.
  - The base `CALayer` has the `CGImage` as contents, `contentsRect` set from `cropRect`, and `magnificationFilter = .nearest`.
  - Each annotation is an `AnnotationLayer: CALayer` container. It is vector-backed, so zoom costs no memory:
    - It holds up to two `CAShapeLayer`s: `stroke` (`path = strokePath`, `lineWidth`, `lineCap/Join = .round`, `lineDashPattern` for dashed, `fillColor = nil`) and `fill` (`path = fillPath`, `fillColor` = the colour at alpha 1 or 0.5).
    - Paths are in image-pixel space, so the canvas's sublayer transform maps pixels to view points.
    - **Text only** uses a drawn sublayer, with `draw(in:)` → `AnnotationRenderer.draw`, sized to the text bounds. Its `contentsScale` is `backingScale × magnification`, capped at **4**, and is updated once on `NSScrollView.didEndLiveMagnifyNotification`.
  - Only changed layers are touched.
  - Zoom: ⌘+ / ⌘− step by ×1.25, Fit ⌘1, 100% (1 pt = 1 image px ÷ scale) ⌘0. Zoom to Selection ⌘2 fits the selected annotation's bounds or the pending crop rect, and does nothing if there is neither. The zoom label updates.
  - Log `editor-open-ms=<n>` (`.notice`), measured from the start of `init` to the window's first `CATransaction` completion.
  - mouseMoved over the canvas updates the info swatch via `PixelReader.color`, and Tab copies `ColorFormat.hex` of it to the pasteboard. The tracking area is active only while the window is key.

- [ ] **Step 7: Build and check manually**

  `make app`, plus a temporary Debug menu item that opens the editor on a fullscreen capture.

  Expected:
  - the toolbar order shown above
  - the Dock icon and menu bar appear while the editor is open and disappear after it closes
  - the bottom bar changes with the tool
  - zoom works with ⌘+/⌘−/⌘0/⌘1 and pinch
  - the hex value updates under the cursor and Tab copies it

- [ ] **Step 8: Commit**

  `git commit -m "editor: window shell, toolbar, options bar, layered canvas, zoom"`

---

### Task 10b: SnaplineUI kit and editor migration (added 2026-11-14 at the user's request)

**Files:**
- Create: `Sources/SnaplineUI/` with:
  - `SLTheme.swift`
  - `SLIcon.swift`
  - `SLControl.swift` (base view: hover, press, enabled, tooltip)
  - `SLIconButton.swift`
  - `SLSegmentedBar.swift`
  - `SLStepSlider.swift`
  - `SLSwatch.swift`
  - `SLPopover.swift`
  - `SLCheckbox.swift`
  - `SLDropdown.swift`
  - `SLTextField.swift`
  - `SLLabel.swift`
  - `SLSeparator.swift`
  - `SLTitleBar.swift`
  - `SLTabBar.swift`
- Create: `Tests/SnaplineUITests/`
- Modify:
  - `Package.swift`: the `SnaplineUI` target, which depends on AppKit only; `Editor` and `AppShell` depend on it.
  - `Sources/Editor/EditorToolbar.swift`, `OptionsBar.swift`, `EditorWindowController.swift`: replace NSToolbar with `SLTitleBar`, and NSSegmentedControl, NSSlider, NSButton and NSPopover with kit controls.

**Interfaces (produces):**
- `public enum SLTheme`: static dynamic colours `accent`, `label`, `info`, `barBackground`, `controlFill`, `controlHover`, `controlPressed`, `selectionFill`, `separator`, `popoverBackground`; and metrics `controlHeight = 24`, `segmentWidth = 30`, `bottomBarHeight = 48`, `titleBarHeight = 38`, `cornerRadius = 6`.
- `public enum SLIcon: CaseIterable`:
  - Cases: arrow, text, rectangle, freehand, oval, line, crop, copy, save, pin, drag, close, edit, gear, keyboard, upload, lineSolid, lineDashed, fillNone, fillTranslucent, fillOpaque, chevronDown, check, menuBar.
  - `func path(in rect: CGRect) -> CGPath`, drawn on a 20×20 design grid and scaled.
  - `func image(pointSize: CGFloat, color: NSColor) -> NSImage`
- `@MainActor open class SLControl: NSView`: `isEnabled`, `toolTip`, `onPress: (() -> Void)?`; hover and pressed state redraw.
- `SLSegmentedBar`:
  - `init(items: [SLSegmentedBar.Item], mode: .selectOne | .momentary)`
  - `selectedIndex: Int?`, `onChange: ((Int) -> Void)?`
  - `func index(at point: CGPoint) -> Int?`
  - `setEnabled(_:at:)`
- `SLStepSlider`: `init(steps: Int)`, `step: Int`, `onChange`, `func step(at x: CGFloat) -> Int`.
- `SLCheckbox`: `title`, `isOn`, `onChange(Bool)`.
- `SLDropdown`: `init(options: [String])`, `selectedIndex`, `onChange(Int)`. It opens an `SLPopover` list.
- `SLTextField`: `stringValue`, `onChange(String)`. It wraps a borderless field inside kit-drawn chrome.
- `SLPopover`: `show(content: NSView, relativeTo: NSView, edge: .below | .above)`, `close()`. It is a borderless child panel; outside-click monitors exist only while it is shown.
- `SLTitleBar`: `init(leading: [NSView], center: [NSView], trailing: [NSView])`. Leading inset clears the traffic lights. `static func install(in window: NSWindow) -> SLTitleBar` sets `fullSizeContentView` and a transparent titlebar.
- `SLTabBar`: `init(items: [(SLIcon, String)])`, `selectedIndex`, `onChange`.

**Tests (SnaplineUITests):**
- Theme hex values: accent #FF0C01, label light #282828 / dark #D0D0D0.
- Every `SLIcon` path is non-empty and inside its rect.
- `SLSegmentedBar.index(at:)` maps x to the segment, with 30 pt segments.
- `.selectOne` keeps one selection; `.momentary` reports the index but keeps no selection.
- A disabled segment is ignored.
- `SLStepSlider.step(at:)` clamps to 0…steps−1 and snaps to the nearest tick.
- `SLCheckbox` toggles on press and reports the change.
- `SLDropdown` selection reports its index.

**Steps:**
1. Write the tests and watch them fail.
2. Implement the kit until they pass.
3. Migrate the editor to the kit; the EditorTests canvas tests must still pass.
4. Run `make app && make editortest`, and re-measure the closed footprint (the open item from Task 10).
5. Commit.

Tasks 11–14 build every new UI piece from kit controls: thumbnail buttons, toast, onboarding, settings tabs, checkboxes, dropdowns, text fields and the shortcut recorder chrome.

### Task 11: Drawing tools, selection, text, crop, undo

**Files:**
- Create: `Sources/Editor/ToolController.swift`, `Sources/Editor/TextEditingController.swift`
- Modify: `Sources/Editor/CanvasView.swift`, `Sources/Editor/EditorWindowController.swift`
- Test: `Tests/EditorTests/ToolControllerTests.swift`

**Interfaces:**
- Consumes: `EditorDocument.apply/undo/redo`, `annotation(at:tolerance:)` (Task 8), `Tool`, `CanvasView.sync` (Task 10).
- Produces:
  - `@MainActor final class ToolController`:
    - `init(tool: Tool, style: AnnotationStyle)`
    - `func mouseDown(_ p: CGPoint, shift: Bool, hit: Annotation?) -> ToolFeedback`
    - `func mouseDragged(_ p: CGPoint, shift: Bool) -> ToolFeedback`
    - `func mouseUp(_ p: CGPoint) -> EditOp?`
  - `enum ToolFeedback { case preview(Annotation), cropPreview(CGRect), moving(Annotation), none }`
  - Behaviour: on mouse-down over an existing annotation (`hit != nil`) with any non-crop tool, a drag moves it, and mouseUp returns `.update(old:new:)`. Otherwise a drag creates a new annotation of the tool's shape, and mouseUp returns `.add`.
  - A shape smaller than 2 px in both dimensions returns nil, except for text.

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test @MainActor func dragCreatesArrow() {
      let t = ToolController(tool: .arrow, style: .default)
      _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil); _ = t.mouseDragged(CGPoint(x: 100, y: 10), shift: false)
      guard case .add(let a)? = t.mouseUp(CGPoint(x: 100, y: 10)), case .arrow(let f, let to) = a.shape else { Issue.record(); return }
      #expect(f == CGPoint(x: 10, y: 10) && to == CGPoint(x: 100, y: 10))
  }
  @Test @MainActor func clickWithoutDragAddsNothing() {
      let t = ToolController(tool: .rectangle, style: .default)
      _ = t.mouseDown(CGPoint(x: 10, y: 10), shift: false, hit: nil)
      #expect(t.mouseUp(CGPoint(x: 11, y: 10)) == nil)
  }
  @Test @MainActor func draggingExistingAnnotationMovesIt() {
      let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 10, height: 10)), style: .default)
      let t = ToolController(tool: .arrow, style: .default)
      _ = t.mouseDown(CGPoint(x: 5, y: 5), shift: false, hit: a); _ = t.mouseDragged(CGPoint(x: 25, y: 15), shift: false)
      guard case .update(let old, let new)? = t.mouseUp(CGPoint(x: 25, y: 15)), case .rect(let r) = new.shape else { Issue.record(); return }
      #expect(old == a && r.origin == CGPoint(x: 20, y: 10))
  }
  @Test @MainActor func shiftConstrainsLineTo45Degrees() {
      let t = ToolController(tool: .line, style: .default)
      _ = t.mouseDown(.zero, shift: true, hit: nil); _ = t.mouseDragged(CGPoint(x: 100, y: 8), shift: true)
      guard case .add(let a)? = t.mouseUp(CGPoint(x: 100, y: 8)), case .line(_, let to) = a.shape else { Issue.record(); return }
      #expect(to.y == 0)
  }
  ```

- [ ] **Step 2: Run, verify failure, implement `ToolController`, run, verify pass**

  Run: `swift test --scratch-path $B/spm-test --filter EditorTests`

- [ ] **Step 3: Wire the canvas**

  - **Mouse events:**
    - While dragging, the preview annotation uses one temporary `AnnotationLayer`, and only that layer redraws.
    - On mouseUp, call `apply(op)`.
    - Clicking an annotation selects it: dashed bounds plus handles.
    - Delete/Backspace removes the selected annotation (`.remove`).
  - **Tool keys:** A, T, R, D, O, L and V switch tools when no text is being edited.
  - **Edit menu:** Undo ⌘Z / Redo ⌘⇧Z call `document.undo()/redo()`, then `canvas.sync`.

- [ ] **Step 4: Implement `TextEditingController`**

  - With the Text tool, a click places an `NSTextView` that has a transparent background, the style's colour and the system font at `fontSize × magnification`.
  - A click outside or ⌘Return commits `.add(.text)`. Esc commits as well; an empty text produces no op.
  - Double-clicking an existing text annotation reopens it for editing, and commit gives `.update`.

- [ ] **Step 5: Implement crop**

  - The Crop/Select tool (V) drags a rect, shows it with a dim outside, and Return commits `.crop(old:new:)`, clamped to the image.
  - Esc clears the pending crop.
  - Edit → Reset Crop applies `.crop(old: current, new: full image)`.

- [ ] **Step 6: Manual check**

  `make app`, then in the editor:
  - each tool draws
  - Shift constrains lines to 45°
  - dragging an existing shape moves it
  - Delete removes it
  - text can be placed and re-edited
  - crop and undo/redo work across all of it

- [ ] **Step 7: Commit**

  `git commit -m "editor: drawing tools, selection/move, text, crop, undo"`

---

### Task 12: Copy, save, drag-out, thumbnail, toast

**Files:**
- Create: `Sources/Editor/PasteboardWriter.swift`, `DragOutSource.swift`, `ThumbnailPanel.swift`, `Toast.swift`, plus `public enum ThumbnailHide: String, Sendable { case auto, manual }` in `ThumbnailPanel.swift`
- Test: `Tests/EditorTests/PasteboardWriterTests.swift`

**Interfaces:**
- Consumes: `ImageEncoder`, `SaveService`, `FileNameTemplate` (Task 3), `Exporter` (Task 9).
- Produces:
  - `@MainActor public final class PasteboardWriter`:
    - `static let shared`
    - `func write(_ image: CGImage, to pb: NSPasteboard = .general) async`
    - It encodes PNG **off the main thread** (`Task.detached`), then on the main actor calls `clearContents()` and writes an `NSPasteboardItem` with `setData(png, forType: .png)` plus `setDataProvider(TIFFProvider(png:), forTypes: [.tiff])`.
    - The `CGImage` is not retained after encoding, so memory returns to idle while the clipboard holds only the compressed PNG.
  - `final class TIFFProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable`:
    - **Not** `@MainActor`, because the protocol methods are `NS_SWIFT_NONISOLATED`.
    - Holds `let png: Data` and builds the TIFF from it only on request.
    - `PasteboardWriter` keeps it alive until `pasteboardFinishedWithDataProvider`.
  - `final class DragOutSource: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable`:
    - `init(image: CGImage, fileName: String)`, taken as a snapshot when the drag starts.
    - `filePromiseProvider(_:writePromiseTo:completionHandler:)` is `nonisolated` and encodes PNG there.
    - `operationQueue(for:)` returns a private background `OperationQueue`.
  - `@MainActor public final class ThumbnailPanel`:
    - `static func show(image: CGImage, scale: CGFloat, hide: ThumbnailHide, actions: ThumbnailActions)`
    - `static func dismiss()`
  - `public struct ThumbnailActions { edit, copy, save, close: @MainActor () -> Void }`
  - `@MainActor public enum Toast { static func show(_ text: String) }`

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test @MainActor func pasteboardHasPNGAndLazyTIFF() async throws {
      let pb = NSPasteboard(name: .init("snapline-test-\(UUID())"))
      await PasteboardWriter.shared.write(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), to: pb)
      #expect(pb.types?.contains(.png) == true && pb.types?.contains(.tiff) == true)
      let data = try #require(pb.data(forType: .png))
      #expect(NSBitmapImageRep(data: data)?.pixelsWide == 8)
      #expect(NSBitmapImageRep(data: try #require(pb.data(forType: .tiff)))?.pixelsWide == 8)
      pb.releaseGlobally()
  }
  ```

  If `NSPasteboard` data providers don't fire inside the `swift test` process, keep the PNG assertion, move the TIFF check to Step 6's manual check, and note it in the commit.

- [ ] **Step 2: Run, verify failure, implement `PasteboardWriter` and `TIFFProvider` as above, run, verify pass**

- [ ] **Step 3: Implement `Toast`**

  - A 360×54 pt borderless panel containing an `NSVisualEffectView` (`.hudWindow`), placed bottom-centre on the cursor screen.
  - It fades out after 1.5 s using a one-shot `DispatchWorkItem`, not a repeating timer.

- [ ] **Step 4: Implement `ThumbnailPanel`**

  - A floating panel 240 pt wide (height from the aspect ratio, max 200 pt), placed 16 pt from the bottom-right of the cursor screen's `visibleFrame`.
  - Hover buttons: Edit, Copy, Save, Close.
  - Dragging the image uses `DragOutSource`.
  - With `.auto`, add an `NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown)` while the panel is shown that dismisses it on a click outside. Remove the monitor on dismiss, so no idle monitors remain.
  - A new thumbnail replaces the old one.

- [ ] **Step 5: Wire the editor actions in `EditorWindowController`**

  - **Copy:**
    - Exports and writes to the pasteboard.
    - Esc and ⌘C copy too when `escCopies` is on. Esc also closes the window.
    - ⌘⇧C copies without closing.
  - **Save (⌘S):**
    - Saves through `SaveService` into the configured folder and shows a "Saved" toast.
    - On `SaveError.folderUnavailable`, shows the toast "Save folder unavailable — image copied instead" and copies the image.
  - **Save As (⌘⇧S):** an `NSSavePanel` with a format popup (PNG/JPEG/HEIC).
  - **Drag handle:** uses `DragOutSource` with a file name from the template.

- [ ] **Step 6: Manual check**

  - Copy, then paste into Notes: the image appears.
  - Paste into Finder or a file picker works.
  - Save lands in the folder with a name like `SCR-20261114-xxxx.png`.
  - Dragging from the toolbar handle into Finder creates the file.
  - With the save folder set to a non-existent path, the error toast appears and the clipboard has the image.

- [ ] **Step 7: Commit**

  `git commit -m "editor: lazy pasteboard, save/save-as, drag-out, thumbnail, toast"`

---

### Task 13: Capture flows, menu bar, onboarding

**Files:**
- Create: `Sources/AppShell/StatusMenu.swift`, `CaptureCoordinator.swift`, `AfterCapturePlan.swift`, `CountdownHUD.swift`, `OnboardingWindow.swift`
- Modify: `Sources/AppShell/AppDelegate.swift` (remove Task 7 and 10's debug items)
- Test: `Tests/AppShellTests/AfterCapturePlanTests.swift`

**Interfaces:**
- Consumes: `Settings`, `HotkeyCenter` (Task 4), `CaptureService`, `Permissions` (Task 5), `OverlayController` (Task 7), `EditorWindowController` (Task 10), `ThumbnailPanel`, `PasteboardWriter`, `Toast` (Task 12), `SaveService` (Task 3).
- Produces:
  - `public enum CaptureKind: Sendable { case fullscreen, area, repeatArea, activeWindow, anyWindow, delayed }`
  - `public enum Presentation: Sendable, Equatable { case editor, thumbnail, none }`
  - `public struct AfterCapturePlan: Equatable, Sendable { copy: Bool; save: Bool; present: Presentation; static func resolve(_ kind: CaptureKind, show: Bool, copy: Bool, save: Bool, areaPresentation: AreaPresentation) -> AfterCapturePlan }`
    - Rule: `present = show ? (kind ∈ {area, repeatArea, activeWindow, anyWindow} ? areaPresentation-as-Presentation : .editor) : .none`
  - `@MainActor public final class CaptureCoordinator { func perform(_ kind: CaptureKind) async }`

- [ ] **Step 1: Write the failing tests**

  ```swift
  @Test func fullscreenAlwaysOpensEditorWhenShowing() {
      #expect(AfterCapturePlan.resolve(.fullscreen, show: true, copy: true, save: false, areaPresentation: .thumbnail)
              == AfterCapturePlan(copy: true, save: false, present: .editor))
  }
  @Test func areaUsesAreaPresentation() {
      #expect(AfterCapturePlan.resolve(.area, show: true, copy: false, save: true, areaPresentation: .thumbnail).present == .thumbnail)
  }
  @Test func showOffPresentsNothing() {
      #expect(AfterCapturePlan.resolve(.delayed, show: false, copy: true, save: false, areaPresentation: .editor).present == .none)
  }
  ```

- [ ] **Step 2: Run, verify failure, implement `AfterCapturePlan`, run, verify pass**

  Run: `swift test --scratch-path $B/spm-test --filter AppShellTests`

- [ ] **Step 3: Implement `CaptureCoordinator.perform`**

  1. If `!Permissions.screenCaptureGranted`, show `OnboardingWindow` and return.
  2. Capture by kind:
     - `fullscreen`: `captureDisplay` of the cursor's display.
     - `area` / `anyWindow`: `OverlayController.run(.area / .window)`. A `.window(id)` result goes to `captureWindow(id:, ignoreShadow: settings.windowBackground == .trimShadow)`.
     - `activeWindow`: the frontmost app's first layer-0 window from `WindowHitTester.candidates()`, then `captureWindow`.
     - `repeatArea`: `settings.lastArea` → `captureRect`. If it is nil, behave like `area`.
     - `delayed`: `CountdownHUD` shows 3, 2, 1 (one-shot dispatches), then fullscreen.
  3. After every `.area` result, store `settings.lastArea`.
  4. Apply `AfterCapturePlan`: copy (`PasteboardWriter`), save (`SaveService`, with the error toast as in Task 12), then present.
  5. Keep the strong reference to the editor controllers in a `Set`, and remove each on `windowWillClose`.
  6. `CaptureError.permissionDenied` → `OnboardingWindow`. Other errors → `Toast("Capture failed")` plus a log entry.

  Call `capture.prefetchShareableContent()` as soon as a window-related hotkey fires.

  `captureCursor == .auto` means include the cursor for `delayed` only, and exclude it otherwise. Images from Open File and Load From Clipboard open with scale 1.

- [ ] **Step 4: Implement `StatusMenu`**

  Phase-1 items, in this order:
  1. Fullscreen Screenshot
  2. Area Capture
  3. Repeat Area Capture
  4. Capture Active Window
  5. Capture Any Window
  6. Delayed Screenshot (3s)
  7. separator
  8. Open File… (⌘⇧O: an `NSOpenPanel` for png/jpeg/heic, then the editor)
  9. Load From Clipboard (⌘⇧V)
  10. separator
  11. Settings… (⌘,)
  12. Launch at Login (a checkmark item bound to `Settings.launchAtLogin`, the same as the General pane)
  13. Quit (⌘Q)

  If `Settings.hideMenuBarIcon` is true, no status item is created. Reopening the app (`applicationShouldHandleReopen`) then opens Settings, so the app stays reachable.

  Each menu item shows its hotkey from settings as its key equivalent display.

- [ ] **Step 5: Implement `OnboardingWindow`**

  - A small AppKit window that explains the Screen Recording permission.
  - Buttons: "Open System Settings" (`Permissions.openScreenCaptureSettings`) and "Relaunch Snapline", which relaunches via `NSWorkspace.openApplication` on its own bundle and then terminates.
  - It is shown on launch when permission is missing.

- [ ] **Step 6: Wire `AppDelegate`**

  - Install `MainMenu`.
  - Settings → `HotkeyCenter` registrations → `coordinator.perform`. Pass `ContinuousClock.now`, taken first thing in the hotkey callback, down to `OverlayController.run(triggeredAt:)`.
  - Failed registrations are kept in `Settings.hotkeyErrors` for the Settings window.
  - Re-register on `Settings.didChange`.

- [ ] **Step 7: Manual check, every flow on both displays**

  - ⌘⇧1 opens the editor with the cursor screen.
  - ⌘⇧2 → selection → editor (or thumbnail when set).
  - Repeat Area grabs the same rect.
  - Active Window and Any Window produce window images with or without shadow according to the setting.
  - Delayed shows 3-2-1.
  - Turning Screen Recording off in System Settings, then capturing, shows onboarding rather than a wallpaper image.

- [ ] **Step 8: Commit**

  `git commit -m "appshell: capture flows, status menu, onboarding"`

---

### Task 14: Settings window (General, Hotkeys) and launch at login

**Files:**
- Create: `Sources/AppShell/SettingsWindowController.swift`, `GeneralSettingsPane.swift`, `HotkeysSettingsPane.swift`

**Interfaces:**
- Consumes: `Settings`, `ShortcutRecorderView`, `HotkeyCenter` (Task 4).
- Produces: `@MainActor final class SettingsWindowController { static func show() }`
  - It creates the window lazily and releases it on close (`isReleasedWhenClosed = false` plus dropping the static reference in `windowWillClose`).

- [ ] **Step 1: Implement the window**

  `NSTabViewController` with `tabStyle = .toolbar`, panes about 520 pt wide, and tabs **General** (`gearshape`) and **Hotkeys** (`keyboard`). Plain AppKit with Auto Layout `NSGridView`.

- [ ] **Step 2: Implement the General pane**

  - **After screenshot:** checkboxes for Show, Copy and Save.
  - **After area capture show:** popup with Editor or Thumbnail.
  - **Hide thumbnail:** popup with Automatically or Manually.
  - **Window screenshot background:** Transparent or Trim shadow.
  - **Capture cursor:** Auto, Include or Exclude.
  - **Screenshots folder:** path control plus "Choose…" (`NSOpenPanel`, directories).
  - **Save format:** Auto, PNG, JPEG or HEIC.
  - **Downscale Retina to 1×** checkbox.
  - **File name template:** a text field with a live preview from `FileNameTemplate.render(…, date: .now, timeZone: .current)`.
  - **Esc copies** checkbox.
  - **Hide menu bar icon** checkbox (`Settings.hideMenuBarIcon`, default false). The status item is removed or re-added immediately.
  - **Launch at login:** `SMAppService.mainApp.register()` / `unregister()`. Show an error alert if it throws.

- [ ] **Step 3: Implement the Hotkeys pane**

  - One row per `HotkeyAction` except `.ocr` (phase 2): a label plus a `ShortcutRecorderView`.
  - On change: unregister, register, and store. On `.alreadyTaken`, show a red "Already in use" note on that row and keep the old hotkey.
  - A footnote about reassigning macOS's ⌘⇧3/⌘⇧4 in System Settings → Keyboard → Keyboard Shortcuts → Screenshots.
  - A second footnote saying that macOS can't tell Snapline when another app uses the same shortcut, so if a shortcut does nothing the user should check other screenshot apps.

- [ ] **Step 4: Manual check**

  - Changing each setting changes behaviour on the next capture.
  - Recording ⌘⇧1 for Area while Fullscreen holds it shows "Already in use".
  - After `make install` and launching `/Applications/Snapline.app`, Launch at login appears in System Settings → General → Login Items.
  - After closing Settings, the idle footprint (Task 15 script) is back to the idle level.

- [ ] **Step 5: Commit**

  `git commit -m "appshell: settings window (general, hotkeys), launch at login"`

---

### Task 15: Performance check and phase 1 review

**Files:**
- Create: `scripts/perf-check.sh`, `README.md` (build steps, the certificate step, the permissions note, and the "Open Anyway" note), `LICENSE` (MIT)

**Interfaces:**
- Consumes: the `.notice` perf log lines `overlay-latency-ms=<n>` (Task 7) and `editor-open-ms=<n>` (Task 10).

- [ ] **Step 1: Write `scripts/perf-check.sh`**

  Steps, printing PASS or FAIL against the budgets for each:
  1. Find the PID of `Snapline` (start it with `open` if it isn't running) and wait 5 s.
  2. Read the `Footprint:` line from `footprint -p <pid>`; it must be ≤ 25 MB.
  3. Run `ps -o %cpu= -p <pid>` 5 times, 1 s apart; the average must be ≤ 0.1.
  4. `du -sk $B/Snapline.app` must be ≤ 5120 KB.
  5. Run `log show --last 10m --predicate 'subsystem == "dev.snapline.Snapline" AND category == "perf"' --style compact`. The lines are `.notice`, so no `--info` is needed. Report the max and median of `overlay-latency-ms` (≤ 100 for every run) and `editor-open-ms` (≤ 200).

- [ ] **Step 2: Run the performance procedure (user at keyboard)**

  1. Quit Shottr, then run `make app && make install`, open `/Applications/Snapline.app`, and run `scripts/perf-check.sh`.
  2. Do 10 area captures across both screens, opening the editor each time on the LG 4K, then close every editor.
  3. Run `scripts/perf-check.sh` again.

  Expected:
  - all PASS
  - footprint after closing the editors within 5 MB of the first run

  For any FAIL: profile with Instruments (Time Profiler / Allocations), fix it in the owning task's files, and commit separately.

- [ ] **Step 3: Phase 1 review with the user**

  - Show the editor and overlay next to Shottr on the same screen.
  - Write the user's look-and-feel notes into `docs/superpowers/plans/phase1-review-notes.md`, to feed into the phase 2 plan.

- [ ] **Step 4: Check disk hygiene**

  - `ls $TMPDIR | grep -i snapline` must be empty after captures with save off.
  - `du -sh $B` is reported to the user, along with how to `make clean`.

- [ ] **Step 5: Commit**

  `make tidy && git add scripts/perf-check.sh README.md LICENSE docs && git commit -m "phase 1: perf check script, README, license, review notes"`
