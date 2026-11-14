#!/usr/bin/env bash
# Assemble and sign Snapline.app on the internal disk (the repo lives on exFAT).
set -euo pipefail
cd "$(dirname "$0")/.."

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
