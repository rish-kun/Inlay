# Snapline theme: cream, charcoal and one green

Date: 2026-12-09. Branch: `r15-premium`. Status: design spec, ready to implement.

## Revision 1 (user feedback, 2026-12-09): neutral surfaces, system accent, green as a brand touch

**This revision overrides sections 1, 2, 3 and 7 wherever they disagree.** The user saw the mock and found it too "paper" (especially light mode) and too green: "the blue was better; don't make it too green or too paperish; the system blue was fine; just add a hue-ish thing, make the icon feel related to the app, not a standalone thing."

1. **Surfaces stay the neutral macOS greys and whites Snapline had** (`main` at d13cc54), with at most a barely perceptible warm tint (red minus blue of 2–3 levels). Never cream or beige. Dark mode is neutral charcoal close to the old values; the old blue cast (`#323236`, `#31333B`) goes neutral. Text stays neutral grey.
2. **Selection is the system accent colour** (`NSColor.controlAccentColor`, blue by default): options-panel segments, checkboxes, radios, sliders, the primary button, tile-picker rings, the menu-row highlight, the Settings tab's ink, focus rings, the editor's annotation selection outline, the window-pick highlight. No solid green tiles anywhere. The editor toolbar's selected tool keeps its old **neutral** chip (`toolSelected`, `label` icon), as before this round.
3. **The icon's green is a small brand touch only** (`SLTheme.brand`): the onboarding mark's square, the success status mark (brand family), and at most one or two other places where the app's identity shows (e.g. a header beside the app icon). Never for selection, never for large areas.
4. **Kept from the spec:** `statusError` split from Shottr's red (annotation red untouched, §3.8); the raised-tile recipe (§4.2) for the selected options-panel segment and the primary button, in the system accent; the floating-surface recipe, hairlines, radii and motion (§4.3–4.5, §6); translucent neutrals through `SLTheme.warmBlack(_:)` / `SLTheme.cream(_:)` instead of `NSColor(white:alpha:)` (at these alphas the warmth is imperceptible).
5. **Dropped:** the green accent family as selection (`accent` is now the system accent), the `AccentColor` asset / `NSAccentColorName` (§2.5, not needed), the cream `hudText`, and the white-on-accent ≥ 4.5:1 test (system colours are the user's choice).

### Revised tokens (`SLTheme`, sRGB; L / D)

| Token | Value | Was on `main` |
|---|---|---|
| `windowBackground` | `#F6F5F3` / `#2A2A29` | `#F5F5F5` / `#29292C` |
| `barBackground` | `#EDECEA` / `#333332` | `#ECECEC` / `#323236` |
| `surfaceRaised` (= `toastBackground`, `popoverBackground`) | `#FCFCFA` / `#2F2F2E` | toast `#FDFDFD`, popover `#FAFAFA` / `#2E2E31` |
| `fieldBackground`, `toggleOff` | `#FFFFFF` / `#3F3F3E`, `#454544` | `#FFFFFF` / `#3E3E40`, `#444447` |
| `canvasBackground` | `#DBDAD8` / `#242423` | `#DADADA` / `#232325` |
| `checkerLight` / `checkerDark` | unchanged: `#FFFFFF` / `#E4E4E4`, `#535353` / `#484848` | same |
| `thumbnailBackground` (card, both appearances) | `#2F2F2E` | `#31333B` |
| `hudBackground` | `#1C1C1B` @ 0.90 | white 0.08 @ 0.88 |
| `label` | `#282828` / `#E6E6E6` | same |
| `info` | `#6B6B6B` / `#AAAAAA` (4.5:1 on bar and field) | `#747474` / `#A2A2A2` |
| `tabInactive` | `#6E6E6E` / `#9A9A9A` | `#6E6E6E` / `#9A9A9B` |
| `hudText` | `#F2F2F2` | white 0.95 |
| `separator`, `toolbarDivider` | warmBlack @ 0.12, 0.18 / cream @ 0.12, 0.20 | black @ 0.12, 0.18 / `#444447`, `#59595C` |
| `surfaceHairline` (= `toastBorder`) | warmBlack @ 0.10 / cream @ 0.16 | black @ 0.10 / white @ 0.17 |
| `fieldEdge`, `toggleEdge` | warmBlack @ 0.16, 0.22 / clear, cream @ 0.20 | black @ 0.14, 0.22 / none |
| `controlFill` / `controlHover` / `controlPressed` | warmBlack @ 0.06 / 0.08 / 0.17; cream @ 0.08 / 0.08 / 0.20 | black / white at the same alphas |
| `toolSelected` | warmBlack @ 0.11 / `#4C4C4B` | black @ 0.11 / `#4C4C4F` |
| `tabSelected` (kept) | warmBlack @ 0.09 / `#545453` | black @ 0.09 / `#545459` |
| `sliderTrack` | warmBlack @ 0.18 / cream @ 0.20 | black @ 0.16 / `#48484B` |
| `sliderKnob` (new) | white / white | white |
| `accent`, `accentInk`, `accentOnImage` | `controlAccentColor` | (`accent` was the red) |
| `controlAccent` | alias of `accent` | `controlAccentColor` |
| `accentHover` / `accentPressed` | accent 10 % toward white / 20 % toward black | same blends, inline in `SLButton` |
| `accentSoft` | accent @ 0.18 / @ 0.30 | inline `controlAccent @ 0.18` |
| `focusRing` | `keyboardFocusIndicatorColor` | same, inline |
| `onAccent` | white | white |
| `brand` (new) | `#3B6B42` / `#4E8A58` (dark one step brighter: 3:1 on the dark bar and raised surface) | — |
| `brandInk` (new) | `#33633B` / `#84C290` | — |
| `statusSuccess` | `#2F8A4C` / `#5FBF78` (brand family) | `#23A550` / `#34D164` |
| `statusWarning` | `#C97A00` / `#FFB224` (3.3:1 on raised, light) | `#E38B00` / `#FFB224` |
| `statusError` (new; was `accent`'s job) | `#B93827` / `#F27A6A` (4.5:1 as text on bar, window and raised) | `#FF0C01` |
| `tileShadow`, `floatingAmbientShadow`, `floatingContactShadow` | as §4.2 / §4.3 | — |

For the other lanes: §3.3 card — `thumbnailBackground` `#2F2F2E`, icons `hudText`, hover pills stay as they were (white-ish, not cream), no green except possibly one brand detail. §3.4 overlay — window-pick highlight stays the system accent (`SLTheme.accentOnImage`), mode-bar chip `accentSoft` with `accentInk` (system accent), countdown ring `accentInk`, scroll frame `accentOnImage`, loupe unchanged, dim stays neutral black. §3.6 — shortcut recorder `accentSoft` + `focusRing`/`accent` edge, hotkey conflict text `statusError`. Status-menu glyph per §5 (template, no colour).

## Original spec (read with Revision 1 above)

This spec retunes Snapline's colours, depth and motion to match the new app icon: a warm cream plate, charcoal pieces and one forest-green square, in soft matte layers. It does not change layout, behaviour or user content.

Reference renders made while writing it (not in the repo):

- `~/Library/Caches/Snapline-theme-mock/theme-mock.png`: the palette applied to a toolbar, options panel, toasts, Settings controls, a menu and the capture card, light and dark.
- `~/Library/Caches/Snapline-theme-mock/menubar-glyph.png`: the menu-bar glyph candidates at 16 and 18 pt.

Colours sampled from the icon's final renders: plate `#F5EEE6` (light) and `#232324` (dark), charcoal piece `#2C2C2B`, cream piece `#EEE7DC`, green `#2D5832` (light render) and `#37673E` (dark render). The flat artwork's green is `#3B6B42`. Under the charcoal piece the plate darkens to `#A9A193`, so the icon's shadows are warm, not grey.

## 1. The feel

Snapline should feel like the icon looks: a few solid pieces resting on a warm plate, lit softly from above.

- **Warm.** Surfaces are cream paper in light mode and warm charcoal in dark mode. No blue-greys, no pure white or pure black for large areas.
- **Calm.** Almost everything is cream, charcoal and warm grey. Green is the only hue the chrome owns, and it means one thing: *this is the chosen one* (the selected tool, the checked box, the default button, the focused field).
- **Tactile and matte.** Depth comes from stacked solid layers and the shadow each casts on the one below. Fills are flat. Edges are hairlines.
- **Restrained.** One accent, one shadow recipe for floating things, one for raised tiles, one short family of motion curves.

Avoid:

- gradients, gloss, glows, coloured shadows and translucent or blurred materials (the toast is solid so that it reads the same over anything; keep that everywhere);
- a second accent colour, or green used for body text, large backgrounds or decoration;
- any blue in the chrome (the system accent no longer shows; see section 2.5);
- springs that bounce, looping motion other than the spinner, and anything that moves when Reduce Motion is on.

The canvas behind the user's image is the one place the theme steps back. It keeps only a trace of warmth, so that it does not shift how the screenshot's colours look.

## 2. Palette

All values are sRGB. "L" is light (`.aqua`), "D" is dark (`.darkAqua`). Translucent tokens are written as *colour @ alpha*. Two base inks carry every translucent neutral: **warm black `#2B2418`** in light mode and **cream `#F3EEE3`** in dark mode. Never use `NSColor(white:alpha:)` for chrome again; that is what makes the current UI read cold.

### 2.1 Surfaces

| Token (`SLTheme.`) | L | D | Used for |
|---|---|---|---|
| `windowBackground` | `#F6F2EA` | `#1E1E1D` | Settings body, plain window backgrounds |
| `barBackground` | `#EEE9DF` | `#242423` | editor title bar and toolbar, Settings header, onboarding and Accessibility prompt |
| `surfaceRaised` (new; `toastBackground` and `popoverBackground` become aliases) | `#FCFAF5` | `#282827` | toast, options panel, popovers, menus, mode bar, size pill, countdown, scroll HUD, pin pills |
| `fieldBackground` | `#FFFDF9` | `#343432` | text fields, dropdowns, path fields, secondary buttons |
| `toggleOff` | `#FFFDF9` | `#343432` | unchecked checkboxes and radios |
| `canvasBackground` | `#DFDBD3` | `#171716` | behind the image in the editor |
| `checkerLight` / `checkerDark` | `#FFFFFF` / `#E6E3DC` | `#4A4A48` / `#3F3F3D` | transparency checkerboard |
| `thumbnailBackground` | `#262625` | `#262625` | post-capture card (dark in both appearances) |
| `thumbnailWell` | black @ 0.30 | same | the well behind the card's image |
| `hudBackground` | `#1C1C1B` @ 0.92 | same | loupe label strip, tooltips |

The order of lightness is deliberate. In light mode the window is the plate, the bar is one step darker, and anything floating is lighter than both (paper lifted toward the light). In dark mode the window is darkest and each layer above it is one step lighter.

Delete the unused tokens `cardBackground`, `cardBorder` and `thumbnailBorder`.

### 2.2 Text

| Token | L | D | Contrast, lowest surface it sits on |
|---|---|---|---|
| `label` | `#232322` | `#ECE6DA` | L 13.0:1 on bar; D 10.0:1 on field |
| `info` (`tabInactive` takes the same values) | `#67635B` | `#A9A397` | L 4.94:1 on bar; D 4.97:1 on field |
| `hudText` (on always-dark surfaces) | `#EDE7DB` | same | 12.3:1 on the card |
| `onAccent` (new) | `#FFFFFF` | `#FFFFFF` | see 2.4 |

Disabled text stays `label` at 40–45 % alpha, as today.

`info` is for bars, windows and raised surfaces. Do not put `info` text directly on `canvasBackground` (4.33:1 in light mode).

### 2.3 Lines and neutral states

| Token | L | D | Used for |
|---|---|---|---|
| `separator` | warm black @ 0.13 | cream @ 0.12 | dividers, tile outlines |
| `toolbarDivider` | warm black @ 0.20 | cream @ 0.20 | lines between toolbar groups, key caps, swatch edge |
| `surfaceHairline` (new; `toastBorder` becomes an alias) | warm black @ 0.12 | cream @ 0.14 | the 1-device-pixel edge of every floating surface |
| `fieldEdge` (new) | warm black @ 0.16 | clear | fields, dropdowns, secondary buttons (replaces the hard-coded `NSColor(white: 0, alpha: 0.14)` in `SLFieldDrawing.strokeLight`) |
| `toggleEdge` (new) | warm black @ 0.30 | cream @ 0.30 | unchecked checkbox and radio outline (replaces `NSColor(white: 0, alpha: 0.22)` in `SLToggleDrawing.strokeOff`; dark mode now draws it too) |
| `contrastBorder` (in `SLFloatingSurface`) | warm black @ 0.55 | cream @ 0.55 | every hairline and edge above under Increase Contrast (3.5:1 and 5.1:1) |
| `controlFill` | warm black @ 0.06 | cream @ 0.08 | quiet idle fills |
| `controlHover` | warm black @ 0.07 | cream @ 0.08 | hover backing |
| `controlPressed` | warm black @ 0.16 | cream @ 0.18 | pressed backing, step-slider track |
| `toolSelected` | warm black @ 0.11 | `#3A3A38` | neutral "on" backing; now only the countdown's ring track |
| `tabSelected` | removed | removed | replaced by `accentSoft` |
| `sliderTrack` | warm black @ 0.20 | cream @ 0.22 | empty slider track (1.49:1 and 1.95:1 on raised surfaces; the existing test needs 1.3) |
| `sliderKnobEdge` | warm black @ 0.22 | clear | unchanged in role |
| `selectionShadow` | warm black @ 0.22 | black @ 0.40 | slider knob shadow |

A default unchecked box edge is 1.7:1 against the window in light mode. That matches the system's own controls and is below WCAG 1.4.11's 3:1; under Increase Contrast it becomes 3.5:1. The checked state does not depend on the edge.

### 2.4 The green accent

| Token | L | D | Used for |
|---|---|---|---|
| `accent` | `#3B6B42` | `#457D4F` | solid selected fills ("tiles"), primary button, slider fill, menu highlight |
| `accentHover` | `#4B7751` | `#4C8255` | a hovered primary button or tile |
| `accentPressed` | `#335C39` | `#3B6B44` | a pressed one |
| `accentSoft` | `#3B6B42` @ 0.16 | `#457D4F` @ 0.32 | tinted selected backings where a solid tile would be too heavy |
| `accentInk` | `#33633B` | `#84C290` | green icons and labels on neutral or tinted surfaces; the countdown ring |
| `focusRing` | `#4E8A58` | `#6FB07C` | keyboard focus rings, the editing text field's edge |
| `accentOnImage` | `#3FA35C` | `#3FA35C` | chrome drawn over arbitrary image content (section 3.5) |

Light mode uses the flat artwork's green as it is. Dark mode needs a slightly brighter one: the icon's own `#37673E` is only 2.3:1 against a charcoal panel, which is fine for a picture and too weak for a selected state.

Contrast:

| Pair | L | D |
|---|---|---|
| `onAccent` text on `accent` / `accentHover` / `accentPressed` | 6.24 / 5.18 / 7.69 | 4.88 / 4.53 / 6.23 |
| `accent` fill against window / bar / raised | 5.58 / 5.15 / 5.98 | 3.42 / 3.18 / 3.02 |
| `accent` fill against the card (`#262625`) | n/a | 3.10 |
| `accentInk` on window / bar / raised | 6.29 / 5.81 / 6.74 | 8.02 / 7.47 / 7.10 |
| `accentInk` on `accentSoft` over window / bar / raised | 5.04 / 4.70 / 5.37 | 5.67 / 5.32 / 5.09 |
| `focusRing` against window / bar / raised / field | 3.69 / 3.40 / 3.95 / 4.05 | 6.50 / 6.05 / 5.75 / 4.86 |
| `accentOnImage` against white / black | 3.18 / 6.60 | same |

Every text pair passes WCAG AA (4.5:1) and every fill or ring passes 3:1. The dark accent has almost no room to move: a lighter green drops white text under 4.5:1 and a darker one drops under 3:1 against the raised panel. If a dark surface is later made lighter than `#282827`, re-check this pair first.

`accentSoft` alone is only about 1.3:1 against its surface, so a tinted selection must also change its content to `accentInk`. That ink change carries the state.

Two ways to show "selected", and when to use each:

- **Tile**: solid `accent` with `onAccent` content. For compact, icon-sized choices: toolbar tool, options-panel segment, checkbox, radio, primary button, highlighted menu row.
- **Tint**: `accentSoft` backing with `accentInk` icon and `label` or `accentInk` title. For wide, labelled choices: Settings tab, capture mode-bar chip, the shortcut recorder while recording.

### 2.5 The system accent colour

**Decision: Snapline's chrome is always Snapline green. There is no "Follow system accent" setting in this round.**

Reasons: the palette is tuned as a set, and system blue, purple or yellow on cream looks like a different app; the contrast figures above hold only for these greens (white on system yellow fails outright); and a setting doubles the states to check in `make uxshots`.

What to do:

- `SLTheme.controlAccent` stops returning `.controlAccentColor` and becomes a deprecated alias of `SLTheme.accent`. Migrate call sites to the specific tokens in section 3 and then remove it.
- Replace every direct `.controlAccentColor`, `.systemBlue` and `.keyboardFocusIndicatorColor` in the list in section 3.
- Optional, for the few system-drawn parts (text selection in fields, focus rings AppKit draws itself, the main-menu highlight, Open and Save panels): add a colour set named `AccentColor` (`#3B6B42` / `#457D4F`) to the asset catalogue that `scripts/build-app.sh` compiles with `actool`, and set `NSAccentColorName` to `AccentColor` in the Info.plist. macOS then uses it while the user's accent preference is Multicolour and uses the user's own choice otherwise. This touches the icon agent's build step, so do it with them.

If a follow-system option is wanted later, every accent use will already go through the seven tokens in 2.4, so it is one switch in `SLTheme`: `accent` = the system colour, hover = 8 % toward white, pressed = 14 % toward black, soft = accent @ 0.16 (L) or 0.32 (D), ink and focus = accent, `onAccent` = white or black by luminance.

### 2.6 Status colours

| Token | L | D | Against raised surface |
|---|---|---|---|
| `statusSuccess` | `#2F8A4C` | `#5FBF78` | 4.14 / 6.47 |
| `statusWarning` | `#B86E00` | `#EBAA3B` | 3.82 / 7.27 |
| `statusError` (new) | `#B93827` | `#F0705F` | 5.50 / 5.05 |
| neutral (info, progress) | `info` | `info` | 5.73 / 5.88 |

- Success is the accent's brighter sibling, so "done" and "chosen" feel related without being the same colour.
- Warning is a burnt amber and error a brick red: both sit in the icon's warm family, and the error is still plainly red.
- Marks are a filled shape with the glyph knocked out, so the figures above (all at least 3:1) are what matters. Each mark also has its own shape (disc with a tick, triangle, disc with a bar), so none relies on hue.
- `statusError` is also safe as small text on window, bar and raised surfaces (5.14 / 4.75 / 5.50 light; 5.71 / 5.32 / 5.05 dark). `statusWarning` is for marks only; a warning sentence uses `label`.

Today's `SLTheme.accent` is Shottr's red `#FF0C01` and does two unrelated jobs: errors, and chrome highlights. Split it. Errors move to `statusError`; highlights move to the green tokens; the red itself survives only as the first annotation colour (section 3.8).

## 3. Where each token goes

### 3.1 Controls (`Sources/SnaplineUI`)

| Component | File | Change |
|---|---|---|
| Selected toolbar tool chip | `SLSegmentedBar.swift:301` (`backing`) and `:241` (`onAccent`) | Selected backing is `SLTheme.accent` for both looks (toolbar and grouped). Content is `onAccent` whenever selected, not only for `.grouped`. Draw it as a raised tile (section 4.2). Hover and pressed backings stay neutral. |
| Options-panel selected segment (blue today) | same | Same tile, radius 5. This is the "selected option in blue" fix. |
| Primary button | `SLButton.swift:34` | Fill `accent`; hovered `accentHover`; pressed `accentPressed` (replace the blend-with-white and blend-with-black). Title `onAccent`. Raised tile. |
| Secondary button | `SLButton.swift:39`, `SLPathField.swift:8` | Fill `fieldBackground`, edge `fieldEdge`. |
| Checkbox, on | `SLCheckbox.swift:39` | Fill `accent`, tick `onAccent`. Flat (no shadow at 16 pt). |
| Checkbox and radio, off | `SLCheckbox.swift:75–85` | Fill `toggleOff`, edge `toggleEdge` in both appearances. |
| Radio, selected | `SLRadioGroup.swift:105` | Disc `accent`, dot `onAccent`. |
| Slider | `SLSlider.swift:77`, `SLStepSlider.swift:92` | Filled track `accent`, empty track `sliderTrack`. Knob `#FFFDF9` (L) / `#ECE6DA` (D) with `selectionShadow`; it is a raised piece, so it stays lighter than the panel. |
| Ticked step slider | `SLStepSlider.swift:75–85` | Unchanged: neutral track, `label` knob. It reads as a size scale, not a selection. |
| Settings tab | `SLTabBar.swift:64–67` | Selected backing `accentSoft` (radius 8), icon and title `accentInk`. Unselected `tabInactive`. |
| Tile picker | `SLTilePicker.swift:113` | Selected ring `accent`, 3 pt as today. Unselected outline `separator`. |
| Text field | `SLTextField.swift:69` | Editing edge `focusRing`, 2 pt, full alpha. Idle edge `fieldEdge`. |
| Keyboard focus ring | `SLControl.swift:77` | `SLTheme.focusRing`, 2.5 pt as today. |
| Menu row highlight (red today) | `SLMenuPanel.swift:194` and `:209` | Fill `accent`, radius 5; title and tick `onAccent`; shortcut `onAccent` @ 0.8. |
| Dropdown list highlight | `SLDropdown.swift:178` | Stays `controlHover` (neutral); the tick stays `label`. |
| Swatch ring | `SLSwatch.swift:27` | Unchanged (`label` when selected). The swatch shows user colour; a green ring would sit badly beside it. |
| Popover chrome | `SLPopover.swift:173–176` | `surfaceRaised` and `surfaceHairline` through the aliases. Replace `hasShadow = true` with the floating recipe when convenient (section 4.3). |
| Tooltip | `SLTip.swift:61–111` | Fill `hudBackground`; text `hudText`; secondary ink cream @ 0.62 and @ 0.5; key-cap fill cream @ 0.07, edge cream @ 0.26. |
| Status marks | `SLFloatingSurface.swift:221` | `.error` tint becomes `SLTheme.statusError`. |
| Card palette | `SLFloatingSurface.swift:39` | Border cream @ 0.16 instead of white @ 0.16. |

### 3.2 Editor (`Sources/Editor`)

| Component | File | Change |
|---|---|---|
| Window and toolbar | `SLTitleBar.swift:61`, `EditorWindowController.swift:239` | Through `barBackground` and `canvasBackground`; no code change beyond the tokens. |
| Toolbar readouts | `SLInfoItem.swift` | Through `label` and `info`. |
| Options panel focus ring | `OptionsPanel.swift:404` (`KeyRingView`) | `SLTheme.focusRing`. |
| Backdrop bar preset ring | `BackdropBar.swift:502` | `SLTheme.accent` resolved in the view's appearance (`SLTheme.cgColor(_:in:)`, not `.cgColor`, which today ignores the appearance). |
| Annotation selection outline and handle rings | `CanvasView.swift:135`, `:145` | `accentOnImage` instead of the hard-coded red. See 3.5. |
| Crop border and dim | `CanvasView.swift:136–139` | Unchanged: white border, black @ 0.45. |
| Toast | `Toast.swift:299–301` | No code change; it picks up `surfaceRaised`, `surfaceHairline`, `label` and the status tokens. |
| Zoom HUD | `CanvasHUD.swift` | No code change. |

### 3.3 Post-capture card and pin

| Component | File | Change |
|---|---|---|
| Card surface | `ThumbnailPanel.swift:89`, `:1119–1122` | Stays dark in both appearances; `#262625` with a cream hairline. It becomes the dark icon: a charcoal plate carrying cream pieces. |
| Card well | `ThumbnailPanel.swift:1019` | `thumbnailBackground` blended 30 % toward black, as today (comes out near `#1B1B1A`). |
| Card buttons and close badge | `ThumbnailPanel.swift:1152–1170` | Icons `hudText`. Badge fill black @ 0.6, edge cream @ 0.25. |
| Hover pills (Copy, Save) | `ThumbnailHoverOverlay.swift:134–141` | Fill `#F3EEE3` (cream) at the alpha used today; text `#232322`. Both stay cream; neither is green, because neither is "the chosen one". |
| Hover dim and size chip | `ThumbnailHoverOverlay.swift:34–47` | Unchanged values; chip text `hudText` @ 0.92. |
| Pin border and pills | `PinWindowController.swift:234`, `:340`, `:393` | Through `surfaceHairline`, `surfaceRaised` and `label`. |

### 3.4 Capture overlay (`Sources/Overlay`, `Sources/ScrollCapture`, countdown)

| Component | File | Change |
|---|---|---|
| Dim over the frozen screen | `OverlayLayers.swift:38` | `#14130F` @ 0.36 (was black @ 0.35). |
| Area selection border | `OverlayLayers.swift:205` | Stays white, 1 pt. It must read over anything, and the dim outside it supplies the contrast. |
| Selection handles | `OverlayLayers.swift:67–69` | Stay white with a dark hairline. |
| Window-pick highlight (system blue today) | `OverlayLayers.swift:205–206` | Border `accentOnImage`, 2 pt; fill `accentOnImage` @ 0.14. |
| Crosshair | `OverlayLayers.swift:55–59` | Unchanged (white core, dark edge). |
| Size-label pill | `OverlayLayers.swift:21–22`, `:93` | No code change: `surfaceRaised`, `surfaceHairline`, `label`. |
| Magnifier (loupe) | `LoupeLayer.swift:22–53` | Frame edge cream @ 0.6; label strip `hudBackground` with `hudText`; grid and centre box unchanged. **No green on the loupe**: it exists to show true colours, and a coloured ring would bias the reading. |
| Mode bar, selected chip | `CaptureModeBar.swift:194–195`, `:231` | `chipSelected` = `accentSoft`; the palette's `accent` = `accentInk` (was `.controlAccentColor`); title `label`. Hover and pressed stay neutral. |
| Countdown | `CountdownHUD.swift:168–169` | Ring `accentInk`; track `toolSelected`. |
| Scroll-capture frame | `ScrollHUD.swift:215` | Dashed outline `accentOnImage` (was the red). |

### 3.5 Chrome drawn over images

`accentOnImage` (`#3FA35C`) is the one brighter green. It is used only where chrome sits directly on image content: the annotation selection outline and handle rings in the editor, the window-pick highlight in the overlay, and the scroll-capture frame. The UI green is too dark to see on dark screenshots.

No single colour is visible on every image (this green is 1.24:1 on mid-grey). So the editor's selection outline gets a halo: a second `CAShapeLayer` under `selectionLayer`, same path, 1 pt wider, undashed, black @ 0.30. Handles keep their white fill and the shadow they have.

The selection outline is chrome, not content, so it moves away from red on purpose: the default annotation colour is red, and a red outline round a red arrow was the least legible case.

### 3.6 Settings, onboarding and the app shell (`Sources/AppShell`)

| Component | File | Change |
|---|---|---|
| Settings header and body | `SettingsWindowController.swift:99–108` | Through `windowBackground`, `barBackground`, `separator`. |
| Shortcut recorder, recording | `ShortcutRecorderView.swift:101–103` | Fill `accentSoft`, edge `focusRing`. |
| Hotkey conflict text | `HotkeysSettingsPane.swift:76` | `statusError`. |
| Window-background tiles | `GeneralSettingsPane.swift:250–304` | Leave the pictures as they are: they illustrate the user's wallpaper and captured window, which are content. Only the tile's selection ring changes (through `SLTilePicker`). |
| Onboarding mark | `OnboardingWindow.swift:77` | Draw the two-tone glyph (section 5): brackets and L in `label`, square in `accent`. Or show the app icon itself once it ships. No red. |
| Onboarding and Accessibility prompt background | `OnboardingWindow.swift:69`, `AccessibilityPrompt.swift:75` | Through `barBackground`. The call to action is an `SLButton(style: .primary)`. |
| Status menu | `StatusMenu.swift:30` | New glyph (section 5); rows through `SLMenuPanel`. |

### 3.7 Call sites to clear

After the change, this search should return nothing outside `Sources/Annotations`, the test hosts (`SelfTest.swift`, `UXSnapshots*.swift`, `FlowCoverage.swift`) and the Settings preview tiles:

```
grep -rnE "controlAccentColor|systemBlue|keyboardFocusIndicatorColor|NSColor\(white:|rgb\(0xFF0C01\)" Sources
```

The remaining `NSColor(white:alpha:)` uses that draw over image content (overlay handles, crosshair, loupe grid, crop dim) may stay; list them in the commit message so that they are known exceptions.

### 3.8 What does not change: user content

These are things the user makes or picks. They are not chrome and must keep their values:

- the annotation palette `RGBAColor.palette` (`AnnotationStyle.swift:15`), including the default first colour `#FF0C01`, and `highlighterPalette` (`:19`); `ExportBoundaryTests` and `PixelReaderTests` assert the red;
- `AnnotationStyle.default`, the text insertion-point colour (it follows the annotation's colour) and counter discs;
- Backdrop gradients, colours, picture and its exported shadow (black; it is baked into the image);
- the spotlight and blur tools, the eyedropper's sampled colour and the swatch a "Copied #…" toast shows;
- the solid colours offered for a captured window's background.

## 4. Depth and material

The icon has three levels: the plate, pieces resting on it, and the shadows between. Snapline gets the same three, and nothing else.

### 4.1 Levels

| Level | What it is | Treatment |
|---|---|---|
| 0, plate | windows, bars, the canvas | Flat fill. Regions are divided by a `separator` line, never by a shadow. |
| 1, raised piece | selected tiles, primary buttons, slider knobs | Flat fill, a contact shadow below, a faint top highlight (4.2). |
| 2, floating surface | toast, options panel, popovers, menus, mode bar, size pill, countdown, card, pin pills | `SLFloatingSurface`: solid fill, hairline, ambient shadow and contact shadow (4.3). |

Inset things (slider tracks, text fields, the card's image well, unchecked boxes) are a darker or lighter flat tone with a hairline. **No inner shadows.** In the icon nothing is carved in; pieces only sit on top.

### 4.2 The raised tile

For a selected chip, a selected segment and a primary button:

1. Fill the rounded shape with the flat colour.
2. Contact shadow: offset 1 pt down, blur 2 pt, warm black `#2B2418` @ 0.22 in light mode, black @ 0.48 in dark.
3. Top highlight: a 1 pt stroke just inside the shape, offset 0.5 pt down and clipped to the shape, white @ 0.16 in both modes. Only the top edge ends up visible.

Put it in one helper in the kit, for example `SLTheme.drawRaisedTile(_ path: NSBezierPath, fill: NSColor)`, so that every tile is the same. Shapes under 20 pt (checkbox, radio) get step 1 only; a shadow that small turns to mud. The shadow needs 3 pt below the shape; where a control has less room, halve the blur and offset and do not let it clip.

A pressed tile uses `accentPressed` and drops steps 2 and 3, so it visibly sits down.

### 4.3 The floating surface

The toast's recipe is the recipe. Keep the geometry in `SLFloatingSurface` as it is and warm the shadow in light mode:

| | Offset | Blur radius | Colour, L | Colour, D |
|---|---|---|---|---|
| Ambient | 5 pt down | 14 pt | `#2B2418` @ 0.20 | black @ 0.50 |
| Contact | 1 pt down | 1.5 pt | `#2B2418` @ 0.14 | black @ 0.40 |

- Set `shadowColor` on both layers in `applyColors(for:shadowsFor:)` (it is the default black today).
- Fill is solid, edge is `surfaceHairline` at one device pixel, corners are continuous.
- `shadowMargin` stays 28 pt.
- The always-dark card keeps taking its shadow strength from the desktop's appearance (`shadowsFor:`), as now.
- Move `SLPopover` (which uses the window server's `hasShadow`) and the pin window onto this recipe when someone is next in those files; until then they are the only odd ones out.

### 4.4 Corner radii

Pieces in the icon have a radius of about 0.23 of their short side. The radii already in the code follow that, so name them and stop adding new ones:

| Radius | For |
|---|---|
| 4 | checkbox (16 pt), key caps |
| 5 | segments inside a 24 pt bar, menu rows |
| 6 | controls 24–28 pt high: buttons, fields, dropdowns; the card's well; pin image |
| 7 | the 30 pt toolbar chip |
| 8 | Settings tabs, menus, tooltips, loupe |
| 10 | options panel, popovers |
| 12 | post-capture card |
| height / 2 | capsules: toast (18), mode bar, size pill, zoom HUD, hover pills |

Rules: a shape nested in a rounded one takes the outer radius minus the inset (the mode bar already does this). Layers use `cornerCurve = .continuous`. No sharp corners on chrome; the only square corners are the image and the selection.

### 4.5 Hairlines

- One device pixel on floating surfaces (`SLFloatingSurface.hairline(for:)`), 1 pt elsewhere.
- Always translucent warm black or cream, so the line takes the tone of what it sits on.
- Under Increase Contrast, every hairline and edge uses `contrastBorder`.

## 5. Menu-bar glyph

A template image: one colour, full alpha, `isTemplate = true`. No green in the menu bar; the system tints the glyph and a coloured one breaks on tinted and dark bars.

Draw it for an 18 × 18 pt image on a half-point grid, so that every edge lands on a device pixel at 2×. Coordinates are in points, y down:

- **Brackets**: four corners, stroke 1.5 pt, round caps and joins. Corner points at (1.75, 1.75), (16.25, 1.75), (16.25, 16.25), (1.75, 16.25). Each arm runs 3.75 pt from its corner point; the corner is filleted with radius 2.
- **L**: a filled shape. Outer box x 4.5–12.5, y 4.5–12.5; both arms 4 pt thick (top bar y 4.5–8.5, stem x 4.5–8.5). Outer corner radius 1.5, inner (notch) radius 1.
- **Square**: filled, x 9.5–14.5, y 9.5–14.5, radius 1.25.

How the square reads at this size:

- **The gap is the whole trick.** The square sits in the L's notch with exactly 1 pt (two device pixels) of clear space on both inner sides. Never let it drop below two device pixels; below that the two shapes fuse into a blob.
- The square pushes 2 pt past the L's right and bottom edges, as in the icon, so its outline is not hidden inside the L's box.
- It keeps 1 pt clear of the bottom-right bracket. The L keeps 2 pt clear of the top-left one. That asymmetry is the icon's and helps the eye separate the pieces.
- Do not outline the L, and do not lower either piece's alpha: both were tried in `menubar-glyph.png` and read as a wiry tangle or as a disabled item.

Other notes:

- `SLIcon` draws on a 20-unit grid, and `StatusMenu.swift:30` asks for 18 pt, so each unit is 0.9 pt and nothing lands on a pixel. Draw `.menuBar` on its own 18-unit grid, or multiply the coordinates above by 20/18 when writing them into the 20-unit case.
- At 16 pt, scale the same drawing; the gap becomes 0.89 pt and stays visible at 2×. If Snapline ever needs a real 1× image, add a second representation on whole points: brackets 1 pt wide centred on 1.5 and 16.5 with 4 pt arms, L at 4–12 with 4 pt arms, square at 9–14, radii 1.
- Fallback if the bottom-right corner looks crowded on a real menu bar: drop the bottom-right bracket and grow the square to x 9.5–16, y 9.5–16 (variant C in the mock). Try the full version first.
- Inside the app (onboarding, an About box) use the same drawing in two colours: brackets and L in `label`, square in `accent`.

## 6. Motion

The toast's motion is the house style. Its constants live in `SLFloatingSurface`; use them and do not invent new ones.

| Moment | Duration | Curve | What moves |
|---|---|---|---|
| Surface appears | 0.26 s (fade 0.16 s) | `easeOut` (0.2, 0.9, 0.25, 1) | rises 8 pt and grows from 0.94 while fading in |
| Surface leaves | 0.18 s | `easeIn` | sinks 4 pt and shrinks to 0.97 while fading out |
| Surface changes size | 0.24 s | `easeOut` | fill, hairline and both shadows morph together |
| Status mark arrives | 0.30 s | `pop` (0.3, 1.5, 0.5, 1) | scales up from 0.5 with one small overshoot |
| Repeat acknowledged | 0.22 s | ease in-out | swells to 1.04 and back |
| Hover backing | 0.12 s | linear | neutral fill fades in and out (`SLSegmentedBar.hoverFadeDuration`) |
| Press | none down, 0.12 s up | `easeOut` | fill changes at once on mouse-down |

Principles:

- **Quick out, long settle.** Things arrive fast and come to rest gently. Leaving is faster than arriving.
- **Things move as one piece.** A surface and its shadows never separate; content does not animate independently of the surface it sits on, except a mark's pop.
- **Selection does not animate between items.** The green tile appears at once on the new item. A sliding tile in a 16-tool bar would draw the eye every time; colour is feedback enough.
- **Colour changes are not animated**, apart from the hover fade. The appearance switch (light to dark) applies inside a transaction with actions disabled, as the toast does.
- **Nothing loops** except the progress spinner.
- **Reduce Motion**: opacity only. No rise, sink, scale, pop or nudge; hover backings switch without fading; the spinner pulses instead of turning. All of this is already what `SLFloatingSurface` and `SLSegmentedBar` do; new motion must follow the same check (`SLFloatingSurface.reduceMotion()`).

## 7. Implementation plan

The working tree on `r15-premium` currently has uncommitted edits by other agents in most of the files below. Start each lane from a tree where those have landed, and do step 0 first: the other lanes need its token names.

### Step 0: tokens (one small commit, before anything else)

`Sources/SnaplineUI/SLTheme.swift` only.

1. Rename today's red `accent` to `statusError` with the values in 2.6, and update its five call sites in the same commit (`SLFloatingSurface.swift:221`, `SLMenuPanel.swift:194`, `ScrollHUD.swift:215`, `HotkeysSettingsPane.swift:76`, `OnboardingWindow.swift:77`) so that nothing silently turns green. Three of them (menu row, scroll frame, onboarding mark) stay red until their lane moves them to a green token. The same commit updates the two tests that name it: `SnaplineUITests.swift:15` and `ToastTests.swift:29`.
2. Add `accent`, `accentHover`, `accentPressed`, `accentSoft`, `accentInk`, `focusRing`, `accentOnImage`, `onAccent`, `surfaceRaised`, `surfaceHairline`, `fieldEdge`, `toggleEdge`, and private `warmBlack` / `cream` helpers that take an alpha.
3. Replace every existing token's values with sections 2.1–2.3. Keep `toastBackground`, `popoverBackground`, `toastBorder` and `controlAccent` as aliases for now.
4. Delete `cardBackground`, `cardBorder`, `thumbnailBorder`, `tabSelected` (after `SLTabBar` is moved in lane A; until then alias it to `accentSoft`).

### Lane A: the kit (`Sources/SnaplineUI`, `Tests/SnaplineUITests`)

1. `SLTheme.swift`: add `drawRaisedTile` (4.2).
2. `SLFloatingSurface.swift`: warm `shadowColor` and contact opacity (4.3); `contrastBorder` and `Palette.card` border in cream.
3. `SLControl.swift`: focus ring colour.
4. `SLSegmentedBar.swift`: accent tile for both looks; `onAccent` content when selected.
5. `SLButton.swift`, `SLCheckbox.swift` (with `SLToggleDrawing`), `SLRadioGroup.swift`, `SLSlider.swift`, `SLStepSlider.swift`, `SLTabBar.swift`, `SLTilePicker.swift`, `SLTextField.swift`, `SLPathField.swift` (with `SLFieldDrawing`), `SLMenuPanel.swift`, `SLTip.swift`: as in 3.1.
6. `SLIcon.swift`: the new `.menuBar` drawing (section 5).
7. Tests: rewrite `themeMatchesShottr` (`SnaplineUITests.swift:14–21`) as a palette test against this spec's hex values; keep `sliderTracksStandOutOnEveryPanel`; add one test that white on `accent`, `accentHover` and `accentPressed` is at least 4.5:1 and `accent` against `surfaceRaised` at least 3:1, in both appearances.

### Lane B: editor, card and pin (`Sources/Editor`, `Sources/Pin`, `Tests/EditorTests`)

1. `CanvasView.swift`: selection outline and handle rings in `accentOnImage`, plus the halo layer (3.5).
2. `OptionsPanel.swift`: `KeyRingView` colour.
3. `BackdropBar.swift`: preset ring.
4. `ThumbnailPanel.swift`, `ThumbnailHoverOverlay.swift`: cream inks, edges and pills (3.3).
5. `PinWindowController.swift`: nothing beyond checking that the aliases resolve; move to `surfaceHairline` by name.
6. Tests: `ToastTests.swift:29` is already moved to `statusError` in step 0; add nothing unless a card or canvas test asserts a colour.

### Lane C: overlay and app shell (`Sources/Overlay`, `Sources/ScrollCapture`, `Sources/AppShell`)

1. `OverlayLayers.swift`: dim colour, window-pick highlight.
2. `LoupeLayer.swift`: cream frame edge, `hudBackground` strip.
3. `CaptureModeBar.swift`: `chipSelected` and the palette's accent.
4. `ScrollHUD.swift`: dashed frame.
5. `CountdownHUD.swift`: ring.
6. `ShortcutRecorderView.swift`, `HotkeysSettingsPane.swift`, `OnboardingWindow.swift`: as in 3.6.
7. `StatusMenu.swift`: nothing if lane A keeps the `SLIcon.menuBar` name; check the glyph on a real menu bar, light and dark.
8. With the icon agent: the `AccentColor` colour set and `NSAccentColorName` (2.5), in `scripts/build-app.sh` and the Info.plist it writes.

### Last, after all three lanes

Remove the aliases (`controlAccent`, `toastBackground`, `popoverBackground`, `toastBorder`) or keep only those still used by name, then run the search in 3.7.

### What to check in `make uxshots`

Run the whole set, then `make settingsshot`. For every shot, in both appearances:

- no blue and no Shottr red anywhere in the chrome (red is allowed only in annotations and error marks);
- no pure white or neutral grey panel next to a cream one.

Shot by shot:

| Shots | Look for |
|---|---|
| `editor-r15-styles`, `editor-light-r15-styles` | Green tile on the selected tool, with white glyph; green tiles on the two selected segments in the options panel; slider fill green; selection outline green with its halo, readable over the light and dark parts of the mock image; annotations still red, teal and blue. |
| `editor-r15-toolbar-700`, `-995`, `-wide` | The tile's contact shadow is not clipped by the bar; dividers are warm; readout captions are legible (`info` on `barBackground`). |
| `editor-dark-r15-backdrop`, `editor-light-r15-backdrop`, `…-backdrop-presets` | Checkbox green; dropdowns and "Remove Backdrop" on `fieldBackground` with a warm edge; preset ring green in the right appearance; the popover reads as lifted above the panel. |
| `editor-r15-extended-fit`, `editor-light-r15-extended-fit` | Canvas and checkerboard are near-neutral; the image does not look colour-shifted. |
| `editor-r15-zoom-hud` | HUD pill matches the toast. |
| `toast-light-*`, `toast-dark-*`, `toasts-light`, `toasts-dark`, `toast-editor-*` | Pills are cream paper or warm charcoal; success, warning, error and info marks are told apart at a glance; shadows in light mode are warm, not grey or muddy. |
| `card-light-*`, `card-dark-*` (single, hover, stack, fanned, stack-hover) | Card is warm charcoal, not blue-grey; cream icons; Copy and Save pills cream with charcoal text; the card still separates from a dark desktop. |
| `pin-light`, `pin-dark` | Hairline and pills match the toast. |
| `modebar-*` and `modebar-timer-*` (light and dark, on black and on white) | Selected chip tinted green with a green icon; hover chip clearly weaker than selected; key caps legible. |
| `countdown-*` | Ring green, track visible on both surfaces. |
| `sizepill-*`, `crosshair-*` | Unchanged in shape; pill warm; loupe has no green. |
| `make settingsshot` | Selected tab tinted with green ink; radios, checkboxes and sliders green; the recording shortcut field tinted with a green edge; hotkey conflict text brick red. |

Not covered by a shot today, so check by hand: the menu-bar glyph on a light, a dark and a tinted menu bar; the status menu's green row highlight; onboarding; keyboard focus rings in the options panel and Settings (Tab through them); Increase Contrast (edges darken); Reduce Motion (no movement).

If the solid green toolbar tile reads as too loud once it is on screen, the fallback is the tint treatment for the `.toolbar` look only: `accentSoft` backing with an `accentInk` icon. It is a two-line change in `SLSegmentedBar.backing` and the content colour. Keep the solid tile in the options panel either way.
