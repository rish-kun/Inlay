#!/usr/bin/env bash
# End-to-end test of the `inlay` CLI against the self-test app (spec §7.5): describe, install, status,
# displays, an area capture by corners (PNG = region × scale), a fullscreen capture, an annotation, an
# export and a preview, checked on disk, and that the frontmost app and window never changed. Prints
# PASS/FAIL/SKIP per step and exits non-zero if any step failed.
#
# Usage: scripts/cli-e2e.sh [path/to/Inlay-selftest.app]   (`make clitest` builds it, runs this, and
# deletes it). Needs the screen unlocked and the self-test build's Screen Recording grant (it shares
# the app's). Never touches the user's running Inlay, its socket, its settings or ~/.local/bin:
#   - its own socket and output folder in a temp dir (INLAY_SOCKET, INLAY_OUT_DIR);
#   - Allow command-line control is turned on for this run only (INLAY_ALLOW_CLI=1, which only
#     self-test builds read, and the argument domain), never written to the user's defaults;
#   - `inlay install` goes into a temp folder;
#   - every CLI call passes --no-launch, so nothing but this script starts an app.
set -uo pipefail
cd "$(dirname "$0")/.."
B="${INLAY_BUILD_DIR:-${SNAPLINE_BUILD_DIR:-$HOME/Library/Caches/Snapline-build}}"
SAPP="${1:-$B/Inlay-selftest.app}"
CLI="$SAPP/Contents/Helpers/inlay"
EXE="$SAPP/Contents/MacOS/Inlay"

# Short paths: a socket path must fit in 104 bytes.
W=$(mktemp -d /tmp/inlay-e2e.XXXXXX)
export INLAY_SOCKET="$W/s.sock" INLAY_OUT_DIR="$W/out"
mkdir -p "$INLAY_OUT_DIR"

fail=0; pid=""
pass() { echo "PASS  $1${2:+: $2}"; }
failed() { echo "FAIL  $1${2:+: $2}"; fail=1; }
skip() { echo "SKIP  $1${2:+: $2}"; }

cleanup() {
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    "$CLI" app quit --no-launch >/dev/null 2>&1
    for _ in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    kill "$pid" 2>/dev/null
  fi
  rm -rf "$W"
}
trap cleanup EXIT

# js FILE EXPR: evaluates EXPR (JavaScript, `j` is the parsed JSON) and prints it; fails on bad JSON.
# JavaScript for Automation ships with macOS, so no jq or python is needed. EXPR is always a literal
# written in this script (never data from the reply), so evaluating it is safe.
js() {
  osascript -l JavaScript - "$1" "$2" <<'EOF' 2>/dev/null
function run(argv) {
  const text = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js;
  const j = JSON.parse(text);
  const v = new Function("j", "return (" + argv[1] + ");")(j);
  return v === undefined || v === null ? "" : (typeof v === "object" ? JSON.stringify(v) : String(v));
}
EOF
}

# run NAME ARGS…: runs the CLI with --no-launch; stdout → $W/NAME.json, stderr → $W/NAME.err;
# sets $code. Prints the error line on failure.
run() {
  local name=$1; shift
  "$CLI" "$@" --no-launch >"$W/$name.json" 2>"$W/$name.err"; code=$?
  last="$W/$name.json"
}
why() { # the reply's error, or stderr
  local e; e=$(js "$last" 'j.ok ? "" : j.error.code + ": " + j.error.message' || true)
  [[ -n "$e" ]] && echo "exit $code, $e" || echo "exit $code, $(head -c 300 "${last%.json}.err")"
}
# The frontmost app and its frontmost window ("name (pid):window number"); CLI work must never
# change them. Read through AppKit and CGWindowList: no Automation or Screen Recording prompt.
front() {
  osascript -l JavaScript <<'EOF' 2>/dev/null
ObjC.import('AppKit'); ObjC.import('CoreGraphics');
function run() {
  const app = $.NSWorkspace.sharedWorkspace.frontmostApplication;
  const pid = app.processIdentifier;
  const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly | $.kCGWindowListExcludeDesktopElements, 0)));
  const w = list.find(w => w.kCGWindowOwnerPID === pid && w.kCGWindowLayer === 0);
  return app.localizedName.js + " (" + pid + "):" + (w ? w.kCGWindowNumber : "none");
}
EOF
}
ok() { [[ $code == 0 && "$(js "$last" 'j.ok')" == "true" ]]; }
size() { sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{if (w) print w "x" h}'; }

echo "inlay e2e: $SAPP"
[[ -x "$CLI" ]] || { failed "bundle" "no helper at Contents/Helpers/inlay"; exit 1; }
codesign --verify --deep --strict "$SAPP" 2>/dev/null && pass "bundle" "helper present, signature valid" || failed "bundle" "codesign --verify --deep --strict failed"

# 1. describe: no app needed; valid JSON with the whole table, matching the checked-in copy.
"$CLI" describe >"$W/describe.json" 2>"$W/describe.err"; code=$?
n=$(js "$W/describe.json" 'j.commands.length')
if [[ $code == 0 && -n "$n" && "$n" -gt 0 ]]; then
  pass "describe" "valid JSON, $n commands"
  if [[ -f docs/agents/inlay-commands.json ]]; then
    same=$(js "$W/describe.json" "JSON.stringify(j) === JSON.stringify(JSON.parse(\$.NSString.stringWithContentsOfFileEncodingError('$PWD/docs/agents/inlay-commands.json', \$.NSUTF8StringEncoding, null).js))")
    [[ "$same" == "true" ]] && pass "describe = docs/agents/inlay-commands.json" || failed "describe = docs/agents/inlay-commands.json" "drifted; run make cli-docs"
  fi
else
  failed "describe" "exit $code, $(head -c 200 "$W/describe.err")"
fi

# 2. install / uninstall into a temp folder (never ~/.local/bin).
run install install --dir "$W/bin"
if ok && [[ "$(readlink "$W/bin/inlay")" == "$CLI" ]]; then
  run uninstall uninstall --dir "$W/bin"
  if ok && [[ ! -e "$W/bin/inlay" && ! -L "$W/bin/inlay" ]]; then pass "install/uninstall" "temp folder"; else failed "uninstall" "$(why)"; fi
else
  failed "install" "$(why)"
fi

# 3. status before the app runs: never launches it.
run status-down status
if ok && [[ "$(js "$last" 'j.result.running')" == "false" ]]; then pass "status (app not running)" "running:false"
else failed "status (app not running)" "$(why)"; fi

# 4. Start the self-test app on our socket, with the setting on for this run only.
open -n -g -j --env INLAY_SOCKET="$INLAY_SOCKET" --env INLAY_OUT_DIR="$INLAY_OUT_DIR" --env INLAY_ALLOW_CLI=1 \
  "$SAPP" --args -allowCommandLine YES
for _ in $(seq 1 100); do [[ -S "$INLAY_SOCKET" ]] && break; sleep 0.1; done
pid=$(pgrep -f "^$EXE" | head -1)
if [[ ! -S "$INLAY_SOCKET" ]]; then
  failed "app" "no socket at $INLAY_SOCKET after 10 s (is the server started in AppDelegate?)"
  echo "$( [[ $fail == 0 ]] && echo PASSED || echo FAILED )"; exit 1
fi
pass "app" "listening (pid ${pid:-?})"
front0=$(front)
echo "      frontmost: $front0"

run status status
if ok && [[ "$(js "$last" 'j.result.running && j.result.cli_enabled && j.result.protocol === 1')" == "true" ]]; then
  pass "status" "running, enabled, protocol 1, screen recording $(js "$last" 'j.result.permissions.screen_recording')"
else
  failed "status" "$(why)"
fi

# 5. Displays, then an area on display 1 by two corners (display-local points): the PNG must be the
#    region × the display's scale.
run displays displays list
scale=$(js "$last" 'j.result.displays.find(d => d.index === 1).scale')
full=$(js "$last" '(d => d.pixel_size[0] + "x" + d.pixel_size[1])(j.result.displays.find(d => d.index === 1))')
if ok && [[ -n "$scale" ]]; then pass "displays list" "$(js "$last" 'j.result.count') display(s); display 1 is $full px at scale $scale"
else failed "displays list" "$(why)"; scale=""; fi

shot="$W/area.png"; doc=""
if [[ -n "$scale" ]]; then
  want=$(awk -v s="$scale" 'BEGIN { printf "%dx%d", 400 * s + 0.5, 300 * s + 0.5 }')
  run capture capture area --display 1 --from 100,80 --to 500,380 --no-cursor --out "$shot"
  doc=$(js "$last" 'j.result.doc')
  if ok && [[ -n "$doc" ]]; then
    got=$(size "$shot")
    dims=$(js "$last" 'j.result.width + "x" + j.result.height')
    if [[ -z "$got" ]]; then failed "capture area --from/--to" "no PNG at --out"
    elif [[ "$got" != "$dims" ]]; then failed "capture area --from/--to" "PNG is $got, reply says $dims"
    elif [[ "$got" != "$want" ]]; then failed "capture area --from/--to" "PNG is $got, want 400x300 pt × $scale = $want"
    else pass "capture area --from/--to" "$doc, $got (400x300 pt × $scale)"; fi
  else
    failed "capture area --from/--to" "$(why)"; doc=""
  fi
  front_now=$(front)
  if [[ "$front_now" == "$front0" ]]; then pass "focus after capture" "frontmost app and window unchanged"
  else failed "focus after capture" "was $front0, now $front_now"; fi

  # The whole display too.
  run fullscreen capture fullscreen --display 1 --no-cursor --out "$W/full.png"
  got=$(size "$W/full.png")
  if ok && [[ "$got" == "$full" ]]; then pass "capture fullscreen" "$got"
  elif ok; then failed "capture fullscreen" "PNG is ${got:-missing}, display 1 is $full"
  else failed "capture fullscreen" "$(why)"; fi
  fdoc=$(js "$last" 'j.result.doc')
  [[ -n "$fdoc" ]] && run fclose doc close "$fdoc" --discard
else
  skip "capture area --from/--to" "no display 1"
fi

if [[ -z "$doc" ]]; then
  for s in "doc add" "doc export" "doc preview" "doc undo" "open" "doc close"; do skip "$s" "no document from the area capture"; done
else
  # 7. An annotation, an export, a preview.
  run add doc add "$doc" rect --rect 40,40,240,140 --color red --size 3
  aid=$(js "$last" 'j.result.annotation.id')
  if ok && [[ -n "$aid" ]]; then pass "doc add rect" "$aid"; else failed "doc add rect" "$(why)"; fi

  run export doc export "$doc" --out "$W/final.png"
  got=$(size "$W/final.png")
  if ok && [[ -n "$got" ]]; then
    if [[ "$got" != "$(size "$shot")" ]]; then failed "doc export" "exported $got, captured $(size "$shot")"
    elif [[ -n "$aid" ]] && cmp -s "$shot" "$W/final.png"; then failed "doc export" "identical to the capture (no annotation drawn)"
    else pass "doc export" "$got, $(js "$last" 'j.result.bytes') bytes"; fi
  else
    failed "doc export" "$(why)"
  fi

  run preview doc preview "$doc" --labels --grid 200 --out "$W/preview.png"
  got=$(size "$W/preview.png")
  if ok && [[ -n "$got" ]]; then
    longest=$(echo "$got" | awk -Fx '{print ($1 > $2) ? $1 : $2}')
    [[ $longest -le 1600 ]] && pass "doc preview" "$got, preview_scale $(js "$last" 'j.result.preview_scale')" || failed "doc preview" "$got is over 1600 px"
  else
    failed "doc preview" "$(why)"
  fi

  run undo doc undo "$doc"
  run annotations doc annotations "$doc"
  if ok && [[ "$(js "$last" 'j.result.annotations.length')" == "0" ]]; then pass "doc undo" "no annotations left"; else failed "doc undo" "$(why)"; fi

  # 8. A file opens as a document of the same size.
  run open open "$shot"
  doc2=$(js "$last" 'j.result.doc')
  if ok && [[ "$(js "$last" 'j.result.width + "x" + j.result.height')" == "$(size "$shot")" ]]; then pass "open" "$doc2"
  else failed "open" "$(why)"; fi

  run close doc close "$doc" --discard
  if ok; then pass "doc close" "$doc"; else failed "doc close" "$(why)"; fi
  [[ -n "$doc2" ]] && run close2 doc close "$doc2" --discard
fi

# 9. Nothing the CLI did took focus.
front_now=$(front)
if [[ "$front_now" == "$front0" ]]; then pass "focus after the run" "frontmost app and window unchanged"
else failed "focus after the run" "was $front0, now $front_now"; fi

# 10. Quit through the CLI.
run quit app quit
if ok; then
  for _ in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then failed "app quit" "still running after 5 s"; else pass "app quit"; fi
else
  failed "app quit" "$(why)"
fi

echo "$( [[ $fail == 0 ]] && echo PASSED || echo FAILED )"
exit $fail
