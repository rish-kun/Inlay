---
name: inlay
description: Take, read and annotate macOS screenshots with the Inlay app's `inlay` CLI. Use when the user wants a screenshot of a window, an area or the screen, wants text or details read off the screen, or wants an image marked up with arrows, boxes, text, blur or a backdrop and exported.
---

# Inlay

`inlay` drives the Inlay screenshot app on this Mac. The app does the work in the background; each
command prints one JSON object, `{"ok":true,"result":{…}}` or `{"ok":false,"error":{…}}`.

## Privacy rules

- The screen can show private things. Ask the user before every capture, unless they asked for this one.
- Prefer one window or a small area over a whole display.
- Never upload, send or copy a screenshot to the clipboard unless the user asks.
- Before sharing one, hide emails, keys and card numbers: `inlay doc redact d1` (try `--dry-run` first).
- When done, close each document (`inlay doc close d1`) and delete the files you wrote.

## Check first

Run `inlay status`. It never launches the app.

- Exit 3 (`app_unreachable`): the app can't be reached. A sandbox may block its local socket. Ask the user.
- Exit 8 (`disabled`), or `cli_enabled:false`: ask the user to turn on Settings ▸ Advanced ▸ Allow command-line control. You can't.
- Exit 4 (`permission_denied`): ask the user to allow Inlay under Screen Recording in System Settings.

## Learn the commands from the CLI

- `inlay describe` prints every command, flag, type and exit code as JSON. No app needed.
- `inlay describe doc` lists one group; `inlay describe doc add` shows one command with examples.
- Add `--markdown` for a readable version, e.g. `inlay describe capture window --markdown`.
- A `usage` error (exit 2) means a wrong flag: check `inlay describe <command>` and fix it.

## Core loop

```sh
inlay windows list --app Safari                       # or: inlay displays list
inlay capture window --window-id 4242 --out ./win.png # returns "doc": "d1"
inlay doc preview d1 --labels --grid 200 --out ./check.png   # read this image
inlay doc add d1 rect --rect 812,402,180,48 --color red --size 3
inlay doc export d1 --out ./final.png
inlay doc close d1
```

Annotation positions are pixels of the captured image, origin top-left. Look at the preview before you
hand anything over.

Captures start in the look the user keeps for that app (`style_applied` in the result); see it with
`inlay prefs get --app Safari`, skip it with `--no-style`.

For recipes and details (areas, OCR, blur, backdrops, effects, callouts, errors), read `reference.md`
next to this file, or run `inlay describe --skill`.
