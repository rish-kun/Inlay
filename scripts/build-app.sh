#!/usr/bin/env bash
# Assemble and sign Snapline.app on the internal disk (the repo lives on exFAT).
set -euo pipefail
cd "$(dirname "$0")/.."

B="$HOME/Library/Caches/Snapline-build"
# SELFTEST=1 builds a separate Snapline-selftest.app with the self-test hooks compiled in.
# Same bundle ID and signing identity, so it shares the screen-recording grant; the
# normal app never contains the hooks.
if [[ "${SELFTEST:-0}" == "1" ]]; then
  SCRATCH="$B/spm-selftest"; APPNAME="Snapline-selftest.app"; EXTRA=(-Xswiftc -DSNAPLINE_SELFTEST)
else
  SCRATCH="$B/spm"; APPNAME="Snapline.app"; EXTRA=()
fi
FLAGS=(-c release --scratch-path "$SCRATCH" -Xswiftc -Osize -Xlinker -dead_strip "${EXTRA[@]}")
swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)   # build-system layout differs between swiftbuild and native
APP="$B/$APPNAME"; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp -X "$BIN/Snapline" "$APP/Contents/MacOS/Snapline"
cp -X Support/Info.plist "$APP/Contents/Info.plist"
strip -x "$APP/Contents/MacOS/Snapline"
xattr -cr "$APP"
codesign --force --sign "Snapline Dev" --identifier dev.snapline.Snapline "$APP"
codesign --verify --strict "$APP"
du -sh "$APP"
