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

## Redaction

Before an image leaves the Mac (a chat, an issue, a PR, a doc), hide what shouldn't go with it.
`doc redact` reads the document's text on device (nothing is sent anywhere) and covers each email,
phone number, card number (Luhn-checked), API key or token, IP address, IBAN, street address and
link with its own conceal, as one undo step. Names are opt-in (`--kinds name` or `all`): the
tagger flags ordinary capitalised words too.

```sh
inlay doc redact d1 --dry-run                               # what it would hide, nothing changes
inlay doc redact d1                                         # hide it all (Settings ▸ Privacy's kinds and style)
inlay doc redact d1 --kinds email,key,card --style pixelate # only these, pixelated
inlay doc preview d1 --out ./check.png                      # look before you share
```

- Each finding comes back as `{kind, text_preview, rect, annotation, already_hidden}`. Previews are
  masked (`sk-…9f2a`, `j…@example.com`, `••4242`): results never carry a whole secret, so don't try
  to recover one from the image.
- `--style` is `blur`, `pixelate` or `solid` (filled with the colour around it). The conceals are
  ordinary blur annotations: `doc update`, `doc delete` and `doc undo` work on them.
- Running it again adds nothing for text already hidden (`already_hidden: true`).
- OCR can miss text (tiny, low-contrast or rotated): check the preview, and cover anything left
  with a blur of your own, e.g. `inlay doc add d1 blur --rect 40,120,300,32`.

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

## MCP

`inlay mcp` serves the same commands to MCP clients (stdio, JSON-RPC). Each app command is a tool
named by its words with underscores (`capture_window`, `doc_add`, `doc_preview`), with arguments
named as on the wire (`window_id`, `max_side`) and points and rects as JSON arrays (`[x,y]`,
`[x,y,w,h]`). Paths must be absolute. `doc_preview` returns the image itself, so you can look at it;
so do captures and `doc_export` with `base64: true`. Only `app_launch` starts the app. Not offered
over MCP: `app quit`, `history clear`, and the CLI's own `describe`, `batch`, `install` and
`uninstall`. Errors come back as tool errors with the same `code`, `message` and `hint`.

## Recording

`inlay record start` records the screen to an MP4 and answers at once with an id; `inlay record
stop` ends it and writes the file. Quiet like captures: nothing shows on screen unless `--show`,
but the menu-bar icon shows the user that the screen is being recorded. Inlay's own windows are
never in the video.

```sh
inlay record start                                   # the display with the pointer
inlay record start --rect 100,120,1280,720 --clicks  # an area; a ring at each click
inlay record start --window-id 4242 --keys           # one window; shortcuts shown (needs Accessibility)
inlay record stop --out ./demo.mp4 --gif --gif-width 480   # → {path, duration, bytes, gif: {path, …}}
inlay record status                                  # what's running, and ended recordings waiting
inlay record cancel                                  # stop without keeping anything
```

- A recording stops by itself after `--max-seconds` (120 by default, at most 3600); `record stop`
  still collects it (`stopped_by: max-seconds`), as it does one the user stopped from the menu bar.
- `--audio system|mic|both` adds sound (the microphone asks the user once). What a recording
  couldn't have (keystrokes without Accessibility, the microphone without access) is left out and
  listed in `warnings`; nothing fails.
- `--keys` shows shortcuts only (⌘C, ⇧⌘4, Return), never typed text.
- One recording at a time. The user's own recordings can't be stopped or cancelled from here:
  `busy` or `invalid_state` means ask the user.

## Pins

`inlay doc pin` floats a document's image over everything; pins are numbered `p1`, `p2`, … As a
design overlay a pin can be see-through and click-through, so a mockup lies over the real app and
the app under it still takes the clicks.

```sh
inlay doc pin d1 --opacity 0.5 --click-through   # → {pinned, pin: "p1"}
inlay pin list                                   # → {pins: [{id, frame, opacity, click_through, locked, difference, zoom}]}
inlay pin set p1 --x 120 --y 80 --locked         # top-left in global points (y down), then fixed there
inlay pin set p1 --opacity 0.3 --no-click-through
inlay pin set p1 --difference                    # what lines up goes black (needs Screen Recording)
inlay pin close p1                               # or: inlay pin close all
```

- Booleans are flags: `--click-through` / `--no-click-through`, `--locked` / `--no-locked`.
- Quiet: no pill or toast for your changes. Close the pins you made when you're done with them.
- The user gets a click-through pin back with ⌥⌘P, by holding ⌘ over it, or from the menu bar's
  Pins section. Over a pin, 1 to 0 and ⌥-scroll set its opacity and the arrow keys nudge it.
- New pins start from Settings: `settings set pin-opacity 60`, `settings set pin-click-through true`.

## Before and after

Check your own UI change: capture the area, change the code, then `capture after` takes the same
area (or the same window, framed the same way) again, quietly, and says what changed as boxes.

```sh
inlay capture area --rect 0,0,1280,800 --no-file             # → d1 (the before)
# … change the code, reload the page or rebuild …
inlay capture after --mode difference                        # → doc d2, diff {changed_percent, regions, identical}, compare_doc d3
inlay doc preview d3 --out ./diff.png                        # look: unchanged areas grey, changes outlined in blue
inlay capture after --of d1 --compare-out ./pr.png --mode side --labels   # again against the first; a side-by-side for the PR
```

- Read `diff.identical` first (no regions and the same size), then `changed_percent` and
  `regions` (`{x, y, w, h, pixels}` in canvas pixels from the top-left, top to bottom). A change you
  expected should show up as a region where you expected it; a region you didn't expect is a
  regression to look at. Divide by the capture's `scale` for points.
- Without `--of`, the before is the latest capture taken this run (so repeated `capture after`
  calls step forward one change at a time); `--of d1` (or a kept capture id) always compares
  against that one. Captures of an area, the full screen, the previous area or a window can be
  taken again; scrolling captures and opened files can't.
- `--threshold` (0–255, default 24) is how far a channel must move to count; it ignores
  antialiasing and colour noise. `--min-area` (default 8 pixels) drops specks; `--merge` (default
  8 pixels) joins nearby changes, so a changed line of text is one box.
- `inlay diff` compares any two images: documents (`d1`, `last`), kept captures (`latest`,
  `latest~1`, an id) or files (`--file a.png --file b.png`, or one of each). Same flags, plus:

```sh
inlay diff d1 d2                                             # just the numbers
inlay diff --file before.png --file after.png --mode slider --position 0.4 --out ./slider.png --gif ./sweep.gif
inlay diff latest~1 latest --open                            # the Compare window, for the human
```

- `--mode`: `side` or `stacked` (each image at its own size, captioned with `--labels`), `slider`
  (a still with the divider at `--position`), `difference`, `onion` (`--opacity`). Any mode makes
  a new hidden document (`compare_doc`), so `doc backdrop`, `doc add` and `doc export` work on it.
- Different sizes: `size_mismatch` is true and the canvas grows to fit both (`--align top-left`,
  the default, or `center`); new or removed parts count as changed. `--align scale` stretches the
  after image to the before's size instead.

## Guides

A guide is a how-to made of captures: a title, then numbered steps, each a screenshot (annotated
if you like) and a caption. Write one for an app by capturing each step, adding it, then exporting:

```sh
inlay guide start --title "Turn on dark mode"                # one guide is on at a time
inlay capture window --app "System Settings"                 # -> d1
inlay doc add d1 --type rect --rect 40,120,220,36            # optional: mark what to click
inlay guide add --doc d1 --caption "Open Appearance in the sidebar."
inlay capture window --app "System Settings"                 # -> d2
inlay guide add --caption "Click Dark."                      # no --doc: the newest capture document
inlay guide caption 1 "Open System Settings and click Appearance."
inlay guide list                                             # the steps, numbered from 1
inlay guide export --format image --out ./dark-mode.png      # one tall image
inlay guide export --format markdown --out ./dark-mode       # a folder: guide.md + images/step-01.png …
inlay guide export --format pdf --pdf-layout flow --out ./dark-mode.pdf
inlay guide end                                              # stop; the guide is kept
```

- `guide add` takes a document as `doc export` gives it (annotations, crop and backdrop in), an
  image `--file`, or, with neither, the newest document a capture made. Steps keep each capture's
  sharpness: exports draw every step at its size in points.
- While a guide is on, captures the human takes (hot keys, the menu bar) become steps by
  themselves; your CLI captures don't, so you decide what goes in. The human sees the same guide
  in its window (menu bar ▸ Show Guide), where they can reorder steps, edit captions and annotate.
- The tall image puts every screenshot on a card of one width (small ones at their own size, not
  blown up); `--background sonoma` (a preset, `builtin:NAME`, `#RRGGBB` or two of them) sets the
  guide on a backdrop. PDFs: `pages` (default) puts each step on its own page, `flow` runs them on.
- Guides are kept until deleted (Application Support/…/Guides). `--guide g-…` (from `guide list`)
  picks a kept one for `list`, `caption` and `export`; otherwise they use the guide that's on, or
  the most recent.

## Store images

`inlay store-image` makes App Store and social images at their exact pixel size: the screenshot on a
device (or a plain framed card), a headline and subline above or below it, on a background. No
alpha channel, as the stores require.

```sh
inlay store-image --file home.png --preset appstore-6.9 \
  --caption "Plan your week in minutes" --subcaption "Every task in one calm timeline" --out ./store/
inlay store-image --doc d1 --preset x --device laptop --background sonoma --caption "Screenshots, finished" --out ./x.png
inlay store-image --file a.png,b.png,c.png --preset appstore-6.5 --brand --caption "Your week, sorted" --out ./shots/
```

- Presets: `appstore-6.9` 1320×2868, `appstore-6.5` 1284×2778, `ipad-13` 2064×2752, `mac`
  2880×1800, `x` 1600×900, `linkedin` 1200×627, `producthunt` 1270×760, `og` 1200×630, or `WxH`.
- `--device auto` picks from the screenshot's shape (tall: phone, 3:4: tablet, wide: laptop);
  `none` shows it as a card with rounded corners and a soft shadow. `--finish dark` for a black device.
- The words: `--caption-position top|bottom`, `--align`, `--weight`, `--caption-size` (pixels;
  default about 7% of the short side), `--caption-color` (`auto` picks white or near-black for the
  background), `--font "Avenir Next"`. A long headline steps down in size to stay within three lines.
- Backgrounds are the `mockup` ones: presets, `builtin:NAME`, `#RRGGBB`, two colours,
  `--background-image`, `--unsplash` (show its attribution), `--background-finish`.
- Several inputs make a batch with one look: into a folder (`--out DIR/`) they're named
  `store-01-PRESET.png`, `store-02-…`; to a file they get `-1`, `-2`. Existing files need `--force`.
- The reply's `images[].headline` and `device_frame` are pixel rects, to check nothing collides.

The brand kit (kept in Settings) gives `--brand` its colours (the first two as the background
gradient), font, weight, caption colour and placement (flags still win), a logo in a corner and a
watermark:

```sh
inlay brand set --colors "#0B1B3F,#3A5BD9" --font "Avenir Next" --weight heavy --align left
inlay brand set --logo ~/Desktop/logo.png --logo-corner top-left --watermark example.com --watermark-opacity 0.4
inlay brand get
inlay brand set --reset
```
