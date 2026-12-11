---
name: inlay
description: Take and annotate macOS screenshots with the Inlay app's `inlay` CLI — capture the screen, a window or an area, OCR, arrows, boxes, text, blur, backdrop, then export or copy. Use when the user wants a screenshot taken, an image marked up, or text read off the screen.
---

# Inlay CLI

`inlay` drives the Inlay screenshot app running on this Mac. The app does the work; the CLI sends one
request and prints one JSON object: `{"ok":true,"result":{…}}` or
`{"ok":false,"error":{"code","message","hint"}}` (`--pretty` indents it).

## Privacy first

- The screen can show private things (messages, mail, passwords). **Ask the user before every
  capture** unless they asked for this one. Prefer one window or a small area over a whole display.
- Never upload or send a screenshot anywhere without asking. Don't copy to the clipboard unless asked.
- When done: `inlay doc close D`, and delete the files you wrote.

## Quiet by default

CLI work happens in the background: no overlay, card, sound, animation or focus change, and the
user's frontmost app keeps focus. While a request runs, the menu-bar icon shows a small static dot.
Only `--show` (open the document in a visible editor) and `--interactive` (the user selects on
screen) are visible, so use them only when the user is at the Mac and expects it. The user can turn
on Settings ▸ Advanced ▸ "Notify when the command line captures" (off by default) to see a notice
for each capture.

## Check first

```sh
inlay status    # never launches the app
```

- `running:false` → any other command launches it (or `inlay app launch`).
- `cli_enabled:false`, error `disabled` (exit 8), or "Inlay didn't answer" although the app is open →
  command-line control is off. Ask the user to turn on Settings ▸ Advanced ▸ Allow command-line
  control. You can't turn it on.
- `permissions.screen_recording:false` → captures fail with `permission_denied` (exit 4). Ask the
  user to allow Inlay in System Settings ▸ Privacy & Security ▸ Screen Recording
  (`inlay permissions request screen-recording` opens the pane).
- `app_unreachable` (exit 3) with a hint about a sandbox → your sandbox blocks the app's local socket
  (in the per-user temp folder) or launching apps. Ask the user to allow it, or to run the command
  outside the sandbox. Don't retry in a loop.

## First workflow: capture part of a screen

```sh
inlay displays list         # {"count":2,"displays":[{"index":1,"main":true,"frame":[0,0,1512,982],"scale":2,…},…]}
inlay capture area --display 1 --from 100,80 --to 900,600 --out ./area.png
```

Then read `./area.png` as an image. **Coordinates:** screen positions are points with the origin at
the top-left and y pointing down — with `--display N`, from that display's top-left; without it,
global (from the main display's top-left, as `frame` reports). The PNG is (region × `scale`) pixels,
so a Retina display gives 1600×1040 px for the 800×520 pt area above.

## Windows, even covered ones

```sh
inlay windows list --app Safari    # {"windows":[{"id":4242,"app":"Safari","title":"…","frame":[…],…}]}
inlay capture window --window-id 4242 --out ./win.png
inlay capture window --app Safari --title Inbox --out ./win.png
```

A window capture takes that window's own content without activating or raising it, even when other
windows cover it. Minimized windows can't be captured (you get an error saying so): ask the user to
restore the window first.

## Annotate, check, export

Document coordinates are **pixels of the captured image** (origin top-left, y down): a point on
screen is (point − area origin) × `scale`. OCR boxes and `doc preview --grid` labels are in these
pixels too.

```sh
inlay ocr --doc d1                                    # {text, lines:[{text, box}]}: aim with the boxes
inlay doc add d1 rect --rect 812,402,180,48 --color red --size 3
inlay doc add d1 arrow --from 620,300 --to 805,420 --kind curved
inlay doc add d1 text --at 560,250 --text "Click here" --style background
inlay doc add d1 counter --at 300,200                 # numbered step badge
inlay doc add d1 blur --rect 40,90,400,30 --mode blur-text   # hides words only; no_text if none
inlay doc add d1 highlight --rect 100,300,420,28
inlay doc update d1 a2 --color blue                   # only the given fields change
inlay doc undo d1                                     # or: inlay doc delete d1 a2
inlay doc backdrop d1 --preset sonoma --padding 64    # frame it; --off removes it
inlay doc preview d1 --labels --grid 200 --out ./check.png
inlay doc export d1 --out ./final.png
```

- Every capture returns `doc` (e.g. `d1`); `last` works in place of it. `doc add` returns
  `{"annotation":{"id":"a3",…}}` for `doc update`, `delete`, `move`.
- **Look before you hand anything over:** read the `doc preview` image. `--labels` tags each
  annotation with its id; the grid is labelled in document pixels. To map a preview pixel yourself:
  document = `origin` + preview ÷ `preview_scale`. Fix with `doc update`, `doc move` or `doc undo`,
  then `doc export --out`.
- Any edit also takes `--export PATH`, which re-exports to that path after each step (overwriting it).
- Write files into your workspace (`--out ./…`) if you can only read there. Otherwise existing files
  are kept unless `--force`.
- Also: `capture fullscreen --display N`, `--delay S` (silent wait; the countdown shows only with
  `--show`), `open FILE` (an existing image), `history restore latest`
  (the user's last capture), `doc copy` (clipboard, only if asked), `doc save`, `doc crop`,
  `doc rotate`. Colours: `#RRGGBB` or `red teal blue navy cream purple yellow pink`; `--size 0..7`.
  A flag a type doesn't take is a `usage` error.

## Effects

Whole-picture effects on the screenshot, under the annotations (which stay sharp) and before the
backdrop: `motion-blur`, `grain`, `dither`, `halftone`, `chromatic-aberration`, `vignette`. A
document holds one of each type, applied in the order added, so you name an effect by its type:
the first `doc effect` call adds it with that type's defaults, later calls change only the flags
given. Each call is one undo step; the user can adjust them in the editor (Image ▸ Effects).

```sh
inlay doc effect d1 motion-blur --amount 20 --angle 30   # pt of travel; degrees, counterclockwise
inlay doc effect d1 grain --amount 35 --size 1.5         # %; grain size in pt
inlay doc effect d1 dither --palette gray --size 2       # mono | gray | color | retro; --method floyd-steinberg
inlay doc effect d1 grain --no-enabled                   # keep it, but don't draw it
inlay doc effect d1 grain --index 0                      # move it first in the stack
inlay doc effect d1 vignette --remove                    # or: inlay doc effect d1 --clear
inlay doc effects d1                                     # the stack (also in doc info)
```

Ranges differ by type (`inlay describe doc effect`); a value outside one is a `usage` error that
names the range. Check the result with `doc preview` before exporting.

## Zoom callouts

"Magnify the due date": a lens beside the detail shows it enlarged, smooth, with a ring, a soft
shadow and thin lines back to it. Find the detail's box with OCR, then give it as `--source`:

```sh
inlay ocr --doc d1                                        # find the line, e.g. "Due Dec 12" box [812,402,96,22]
inlay doc add d1 magnifier --source 812,402,96,22 --zoom 2.5   # lens placed beside it, on the canvas
inlay doc add d1 magnifier --source 812,402,96,22 --at 1100,300 --radius 70   # put it there; zoom fits
inlay doc add d1 magnifier --source 40,300,360,120 --look lift # raise a card in place, ~1.15×
inlay doc update d1 a5 --look glass --connector cone          # also --shape circle|rounded, --pixel
```

- Without `--at` the lens goes beside the detail where the screenshot is emptiest, inside the canvas
  and off the detail. The lens takes a little room around an OCR box; a wide or tall box gets a
  rounded lens (`--shape` to choose).
- `--look ring` (default) borders it in `--color`; `glass` is a clear glass loupe; `lift` lifts the
  detail itself a little bigger on a deep shadow, with no connector (zoom 1–1.5 suits it).
- `--connector none|lines|cone`; `--pixel` shows pixels as squares. A plain `--at X,Y --radius R`
  magnifier is still the in-place pixel loupe.
- The result's `source` is the area the lens shows. Read the `doc preview` before exporting.

## Layouts

"Make a collage of my tweets": capture each one, then lay the documents out into one new document
(hidden, like the others) and export it. Inputs are documents (as `doc export` gives them, edits in)
and image files; documents come first, in the order given, then files.

```sh
inlay windows list                                         # find the posts' windows (or use capture area)
inlay capture window --window-id 4127                      # → d1; repeat for each post → d2, d3, …
inlay layout --doc d1,d2,d3,d4,d5 --kind masonry --columns 3 --gap 24 --padding 64 \
  --radius 16 --shadow 0.35 --background monterey          # → d6, with each tile's rect
inlay doc preview d6 --out ./check.png                     # look before exporting
inlay doc export d6 --out ./collage.png                    # or: add --out to the layout call
```

- `--kind`: `grid` (uniform cells, `--align top|center|bottom`), `masonry` (columns, shapes kept;
  best for posts and cards), `row` (equal heights), `column` (equal widths), `stack` (overlapping
  cards; `--rotation` turns the backmost, `--gap` is each card's step back).
- `--background transparent` (default), a backdrop preset (`sonoma`, `monterey`, `white`, …; not
  `desktop`), `#RRGGBB`, or `#RRGGBB,#RRGGBB` for a gradient. `--aspect 16:9` pads to a ratio;
  `--max-width 1600` (points) shrinks the tiles to fit.
- Output is at the inputs' largest scale (Retina stays sharp; a 144 dpi file counts as 2x), capped
  at 100 MP. `tiles[].rect` is each input's place in the new document's pixels, in input order:
  aim annotations at it (`doc add d6 text --at …`). `doc backdrop` works on the result too, but
  give it `--shadow 0` over a transparent layout (its shadow follows the whole rectangle).

## Device shots

"Show it on my MacBook and iPhone": `inlay mockup` puts screenshots on drawn devices (laptop, phone,
tablet, display, browser window) in one new hidden document, at their real relative sizes.

```sh
inlay capture window --app Ellie                         # the Mac screenshot → d1
inlay capture window --app "iPhone Mirroring" --no-shadow # the phone screen → d2 (or use a screenshot file)
inlay mockup --doc d1 --doc d2 --out ./devices.png       # auto: laptop + phone in front of its corner
```

- Inputs: `--doc` ids (their crop goes on the screen; their annotations draw over the device, so a
  callout past the crop breaks out) and `--file` images (an iPhone screenshot from AirDrop/Photos).
  Docs come first, then files. `--device` defaults to auto: tall → phone, 3:4 → tablet, wide → laptop.
- `--preset`: `laptop-phone`, `tablet-phone`, `laptop-tablet-phone`, `side-by-side`, `staircase`
  (phones stepping down), `rise` (large, cropped by the bottom edge), `single`; auto picks one.
- Per-image flags take one value for all or one per image: `--finish light|dark`,
  `--tilt -8,6` (degrees), `--perspective left|right|back`, `--scale 1.2`, `--offset "0,0 0.1,-0.05"`,
  `--fit fill|fit`. Canvas: `--background sky|#RRGGBB|#A,#B|transparent` or `--background-image PATH`,
  `--aspect 4:5`, `--padding 8` (%), `--shadow`, `--width`.
- `devices[].screen` / `screen_corners` are each screen's place in the new document's pixels.
- One screenshot on a device in its own editor (undoable, editable): `inlay doc backdrop d1 --device
  phone --finish dark` (`--device none` removes it). The crop sits 1:1 on the screen.

## Per-app styles

Inlay remembers the look the user finishes each app's captures with (backdrop, device, effects), so
don't ask again which background goes with which app. Once the last two finished captures from an
app looked the same, or the user pinned a rule, a new capture from that app starts in that look.

```sh
inlay capture window --app Safari            # result: "style_applied": {"app":"Safari","source":"learned"}
inlay capture window --app Safari --no-style # leave the document plain
inlay prefs list                             # every app with a style: pinned, learned, learning or off
inlay prefs get --app Safari                 # the style its next capture gets
inlay doc style apply d1 --app Safari        # put Safari's style on any document now (one undo step)
inlay prefs pin --from-doc d1                # make d1's look the rule for the app it came from
inlay prefs forget --app Safari
```

- `style_applied` is null when nothing applied; `source_app` says which app the capture came from.
  The style goes on the document, not the capture's file: `doc export` shows it.
- Finishing a document (`doc export`, `doc save`, `doc copy`, `doc pin`) teaches its app's style, just
  as the user's Copy or Save does. Asked for a one-off look? Use `--no-style`, or pin only when told to.
- Pinned rules beat learned ones. `settings set learn-app-styles false` stops learning (pins still apply).

## Photo backgrounds and finishes

A backdrop's background can be a scene Inlay draws (no download), a photo of the user's, or an
Unsplash photo, and any background can take a finish. The finish treats the background only: the
screenshot, the device and the annotations are drawn over it untouched.

```sh
inlay doc backdrop d1 --background builtin:ridges --background-finish risograph   # dunes ridges clouds paper aurora bloom
inlay doc backdrop d1 --background-image ~/Pictures/beach.jpg --background-finish watercolor --finish-amount 80
inlay doc backdrop d1 --unsplash "palm shadows" --background-finish dither         # palm shadows printed as a one-bit dither
inlay doc backdrop d1 --unsplash id:Dwu85P9SOIk                                    # or a photo's unsplash.com link
inlay doc backdrop d1 --background-finish none                                     # keep the photo, drop the finish
inlay mockup --doc d1 --device laptop --background builtin:dunes --background-finish oil
inlay layout --doc d1,d2 --kind row --background builtin:paper --background-finish newsprint
```

- Finishes: `risograph`, `newsprint`, `halftone`, `dither` (one-bit), `oil`, `watercolor`, `ink`
  (ink wash), `fluted-glass`, `cinematic` (a film grade), `soft-blur`. `--finish-amount 0–100` sets
  how strongly it shows; each has its own default. (`--finish light|dark` is the device's colour.)
- `--unsplash` is the only flag that goes online. A search takes the top landscape result; the
  reply's `backdrop.attribution` (also in `doc info`, and `attribution` on `layout`/`mockup`) is
  "Photo by NAME on Unsplash" with links: show it wherever the image is published.
- Photos are copied into Inlay's background store, so the document keeps its background if the
  file moves.

Scene effects are effects (see Effects): attention on one area, or the picture fading out.

```sh
inlay doc effect d1 focus --rect 40,320,880,64 --amount 14 --size 25   # blur (pt) and dim (%) everything but that row
inlay doc effect d1 fade --size 40 --color dark                        # fade the bottom 40% into dark
inlay doc effect d1 fade --angle 90 --color background                 # toward the top, into the backdrop
```

## Errors

Read `error.code` and `error.hint` (often the next command to run).

| Exit | Code | Do |
|---|---|---|
| 2 | `usage`, `unknown_command` | fix the arguments (`inlay describe <command>`) |
| 3 | `app_unreachable` | ask the user (see the sandbox note above) |
| 4 | `permission_denied` | ask the user to grant `error.permission` |
| 5 | `cancelled` | the user cancelled: ask, don't retry |
| 6 | `not_found` | check ids with `doc list`, `windows list`, `displays list` |
| 7 | `busy` | the user is capturing: retry once after 2 s, then ask |
| 8 | `disabled` | ask the user to turn on Allow command-line control |
| 1 | `no_text`, `invalid_state`, `io_error`, … | read the message |
| 124 | `timeout` | too slow; `inlay cancel` stops a capture in flight |
| 130 | — | interrupted (Ctrl-C); the request was cancelled |

Exits 3, 4, 5 and 8 need the user: ask instead of retrying.

## Everything else

`inlay describe` prints the full machine-readable reference (no app needed); `inlay describe doc add`
shows one command with every flag, type, default and example; `inlay <noun> --help` is the readable
form.
