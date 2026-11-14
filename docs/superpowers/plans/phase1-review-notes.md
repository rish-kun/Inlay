# Phase 1 review notes

Look-and-feel notes from comparing Snapline with Shottr side by side go here; they feed the phase 2 plan.

## Automated results (2026-11-14)

```
overlay-latency-ms=67.4
overlay-latency-ms=31.1
overlay-latency-ms=45.8
overlay-latency-ms=40.7
overlay-latency-ms=55.3
footprint-idle-mb=13.1
editor-open-ms<=52.6 footprint-open-mb=20.2 released=yes
footprint-closed-mb=19.8
editor-open-ms<=42.3 footprint-open-mb=20.9 released=yes
footprint-closed-mb=20.0
editor-open-ms<=33.6 footprint-open-mb=21.1 released=yes
footprint-closed-mb=19.9
```

make perf: idle 15 MB (≤25), CPU 0% (≤0.1), bundle 908 KB (≤5120), overlay max 75.1 ms (≤100), editor open max 43.4 ms (≤200) — all PASS.

## Hands-on checklist (needs a person at the keyboard)

## Task 7 — overlay (menu bar → Debug: Area / Debug: Window until Task 13)
- [ ] (a) The frozen screen appears instantly on both the built-in screen and the LG, with the dim; the loupe follows the cursor showing the hex value
- [ ] (b) The size label shows pixels (100 pt drag on the built-in 2× screen → `200×…`)
- [ ] (c) Dragging past the screen edge clamps
- [ ] (d) Space toggles window highlighting; clicking a highlighted window returns it
- [ ] (e) Esc cancels
- [ ] (g) Return, Esc and arrows work; a synthetic ⌘C (`osascript -e 'tell application "System Events" to keystroke "c" using command down'`) does NOT confirm the selection
- [ ] (h) Moving between screens updates the loupe on the non-key screen

## Task 11 — editor tools (menu bar → Debug: Editor until Task 13)
- [ ] Every tool draws (A T R D O L V); Shift constrains lines/arrows to 45° and rects/ovals to squares/circles
- [ ] Dragging an existing shape moves it; clicking selects it (red dashed outline); Delete removes it
- [ ] Text: click to place, type, click outside/Esc/⌘Return commits; double-click re-edits; emptying it removes it
- [ ] Crop (V): drag, Return applies, Esc cancels; Edit → Reset Crop; undo/redo across all of it
- [ ] Changing colour/size/line/fill with a shape selected restyles it

## Task 12 — output
- [ ] Copy (button/⌘C/⌘⇧C/Esc) → paste into Notes shows the image; pasting into Finder or a file picker works
- [ ] Save lands in the folder as SCR-YYYYMMDD-xxxx.png with a "Saved" toast; a missing folder shows "Save folder unavailable — image copied instead" and the image is on the clipboard
- [ ] Dragging the top-bar grip (or the thumbnail) into Finder creates the PNG
- [ ] Thumbnail: hover shows Edit/Copy/Save/Close; double-click opens the editor; a click elsewhere hides it (auto mode)

## Task 13 — flows (quit Shottr first; it also binds ⌘⇧1/⌘⇧2)
- [ ] Menu-bar icon (viewfinder) opens the kit-drawn menu, with hotkeys shown next to items
- [ ] ⌘⇧1 opens the editor on the screen under the cursor; ⌘⇧2 → select → editor (or thumbnail if set)
- [ ] Repeat Area grabs the same rect; Active Window / Any Window produce window images (shadow per setting)
- [ ] Delayed shows 3-2-1, then captures
- [ ] Open File… and Load From Clipboard open the editor
- [ ] Turning Screen Recording off and capturing shows the onboarding window, not a wallpaper image

## Task 14 — settings
- [ ] Each General setting changes behaviour on the next capture
- [ ] Recording ⌘⇧1 for Area while Fullscreen holds it shows "Already in use" and keeps the old shortcut
- [ ] After `make install`, launch Snapline from /Applications: Launch at login appears in System Settings → General → Login Items
- [ ] Hide menu bar icon removes the icon; reopening Snapline from Finder opens Settings

## Notes

- 
