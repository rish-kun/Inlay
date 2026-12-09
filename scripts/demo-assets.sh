#!/usr/bin/env bash
# Copies a finished `make demovideo` run into the site, all or nothing:
#   demo-assets.sh <run folder> <site/assets> [light|dark]   (an appearance: only that one's files)
# Nothing is copied unless the run's report ends `RESULT ok` and every expected file is there,
# non-empty and the very file the run wrote and read back (its SHA-256 in demo-manifest.txt): each
# video DEMO_SIZE (default 1816x1360) and 5–60 s long, its poster and first-frame JPEGs decoding at
# the video's size, and the stills decoding at their recorded size. The files are then prepared in a
# temporary folder (stills at most 1200 px wide, never scaled up; light keeps the plain name, dark
# gets -dark), copied next to their targets under temporary names, and only once all of them are
# there renamed into place. Lists what it wrote.
set -euo pipefail
src="${1:?run folder}"; dst="${2:?assets folder}"; only="${3:-}"
size="${DEMO_SIZE:-1816x1360}"
fail() { echo "demo-assets: $*; nothing copied" >&2; exit 1; }
[ -d "$src" ] || fail "no demo output in $src"
[ -d "$dst" ] || fail "no folder $dst"
case "$only" in "") looks="light dark" ;; light|dark) looks="$only" ;; *) fail "unknown appearance '$only'" ;; esac
[ "$(tail -n 1 "$src/demo.txt" 2>/dev/null)" = "RESULT ok" ] || fail "the run didn't finish cleanly (see $src/demo.txt)"
manifest="$src/demo-manifest.txt"
[ -s "$manifest" ] || fail "no $manifest"

dims() { sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{if (w && h) print w "x" h}'; }

# check <file name>: the file is the one in the manifest; prints "WxH seconds|-".
check() {
  local f="$src/$1" w h secs sha
  [ -s "$f" ] || fail "$1 is missing or empty"
  read -r w h secs sha < <(awk -v n="$1" '$1 == n { print $2, $3, $4, $5; found = 1 } END { exit !found }' "$manifest") \
    || fail "$1 isn't in the manifest"
  [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$sha" ] || fail "$1 isn't the file the run wrote and checked"
  case "$1" in
    *.mp4) awk -v s="$secs" 'BEGIN { exit !(s >= 5 && s <= 60) }' || fail "$1 lasts $secs s" ;;
    *) [ "$(dims "$f")" = "${w}x$h" ] || fail "$1 doesn't decode at ${w}x$h" ;;
  esac
  echo "${w}x$h $secs"
}

stage=$(mktemp -d "${TMPDIR:-/tmp}/demo-assets.XXXXXX")
names=()
cleanup() {
  rm -rf "$stage"
  for n in ${names[@]+"${names[@]}"}; do rm -f "$dst/.$n.partial"; done
}
trap cleanup EXIT

for look in $looks; do
  info=$(check "demo-$look.mp4") || exit 1; vsize=${info%% *}
  [ "$vsize" = "$size" ] || fail "demo-$look.mp4 is $vsize, not $size"
  cp -X "$src/demo-$look.mp4" "$stage/"; names+=("demo-$look.mp4")
  for poster in "demo-$look.jpg" "demo-$look-start.jpg"; do
    info=$(check "$poster") || exit 1; psize=${info%% *}
    [ "$psize" = "$vsize" ] || fail "$poster is $psize, not the video's $vsize"
    cp -X "$src/$poster" "$stage/"; names+=("$poster")
  done
  for still in annotate-markup annotate-redact annotate-backdrop; do
    f="$still-$look-full.png"
    info=$(check "$f") || exit 1; ssize=${info%% *}
    if [ "$look" = dark ]; then name="$still-dark.png"; else name="$still.png"; fi
    if [ "${ssize%x*}" -gt 1200 ]; then
      sips --resampleWidth 1200 "$src/$f" --out "$stage/$name" > /dev/null || fail "$f wasn't scaled"
    else
      cp -X "$src/$f" "$stage/$name"
    fi
    [ -n "$(dims "$stage/$name")" ] || fail "$name doesn't decode after scaling"
    names+=("$name")
  done
done

# Next to their targets first (same disk, so each rename is atomic), then all renamed into place.
for n in "${names[@]}"; do cp -X "$stage/$n" "$dst/.$n.partial" || fail "couldn't copy $n into $dst"; done
for n in "${names[@]}"; do mv -f "$dst/.$n.partial" "$dst/$n"; done

cd "$dst"
for n in "${names[@]}"; do
  case "$n" in
    *.mp4) printf '%s %s KB\n' "$n" "$(( $(stat -f %z "$n") / 1024 ))" ;;
    *) printf '%s %s %s KB\n' "$n" "$(dims "$n")" "$(( $(stat -f %z "$n") / 1024 ))" ;;
  esac
done
