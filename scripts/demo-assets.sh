#!/usr/bin/env bash
# Copies `make demovideo`'s output into the site: the videos and posters as they are, the stills
# at most 1200 px wide, never scaled up (light keeps the plain name, dark gets -dark). Lists what it wrote.
set -euo pipefail
src="$1"; dst="$2"
test -d "$src" || { echo "no demo output in $src"; exit 1; }
for f in "$src"/demo-{light,dark}.{mp4,jpg}; do [ -f "$f" ] && cp -X "$f" "$dst/"; done
for f in "$src"/annotate-*-full.png; do
  [ -f "$f" ] || continue
  base=$(basename "$f" -full.png)            # annotate-markup-light
  name=${base%-light}; [ "$name" = "$base" ] || base=$name
  w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}')
  if [ "$w" -gt 1200 ]; then sips --resampleWidth 1200 "$f" --out "$dst/$base.png" > /dev/null; else cp -X "$f" "$dst/$base.png"; fi
done
cd "$dst"
for f in demo-*.mp4 demo-*.jpg annotate-markup*.png annotate-redact*.png annotate-backdrop*.png; do
  [ -f "$f" ] || continue
  case "$f" in
    *.mp4) printf '%s %s KB\n' "$f" "$(( $(stat -f %z "$f") / 1024 ))" ;;
    *) printf '%s %s %s KB\n' "$f" "$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/{printf "%s", (n++ ? "x" : "") $2}')" "$(( $(stat -f %z "$f") / 1024 ))" ;;
  esac
done
