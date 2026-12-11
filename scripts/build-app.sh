#!/usr/bin/env bash
# Assemble and sign Inlay.app on the internal disk (the repo lives on exFAT).
set -euo pipefail
cd "$(dirname "$0")/.."

# INLAY_BUILD_DIR or SNAPLINE_BUILD_DIR (the name from before the rename) overrides it; the default
# keeps the old folder name so existing builds are reused.
B="${INLAY_BUILD_DIR:-${SNAPLINE_BUILD_DIR:-$HOME/Library/Caches/Snapline-build}}"
# SELFTEST=1 builds a separate Inlay-selftest.app with the self-test hooks compiled in.
# Same bundle ID and signing identity, so it shares the screen-recording grant; the
# normal app never contains the hooks.
if [[ "${SELFTEST:-0}" == "1" ]]; then
  SCRATCH="$B/spm-selftest"; APPNAME="Inlay-selftest.app"; EXTRA=(-Xswiftc -DSNAPLINE_SELFTEST)
else
  SCRATCH="$B/spm"; APPNAME="Inlay.app"; EXTRA=()
fi
FLAGS=(-c release --scratch-path "$SCRATCH" -Xswiftc -Osize -Xlinker -dead_strip "${EXTRA[@]}")
swift build "${FLAGS[@]}"   # every product: the app (Inlay) and the command line (InlayCLI)
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)   # build-system layout differs between swiftbuild and native
APP="$B/$APPNAME"; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp -X "$BIN/Inlay" "$APP/Contents/MacOS/Inlay"
cp -X Support/Info.plist "$APP/Contents/Info.plist"
# The Unsplash access key (the Unsplash tab and `--unsplash`): from Support/unsplash-access-key, or
# $INLAY_UNSPLASH_ACCESS_KEY. Empty: the tab says Unsplash isn't set up and nothing else changes.
# Never printed.
UNSPLASH_KEY="${INLAY_UNSPLASH_ACCESS_KEY:-$(tr -d '[:space:]' < Support/unsplash-access-key 2>/dev/null || true)}"
if [[ -n "$UNSPLASH_KEY" ]]; then
  /usr/libexec/PlistBuddy -c "Add :InlayUnsplashAccessKey string $UNSPLASH_KEY" "$APP/Contents/Info.plist" > /dev/null
fi
unset UNSPLASH_KEY
# App icon: compile the Icon Composer source (Liquid Glass on macOS 26, plus an .icns).
# Copied off exFAT first so actool never sees ._ files.
ICON="$B/icon"; rm -rf "$ICON"; mkdir -p "$ICON/out" "$APP/Contents/Resources"
rsync -a --exclude '._*' Support/AppIcon.icon "$ICON/"
xcrun actool "$ICON/AppIcon.icon" --compile "$ICON/out" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --target-device mac --output-partial-info-plist "$ICON/partial.plist" \
  --errors --warnings > /dev/null
cp -X "$ICON/out/Assets.car" "$ICON/out/AppIcon.icns" "$APP/Contents/Resources/"
# The `inlay` command line. Not in MacOS/: on a case-insensitive disk `inlay` would be the app's `Inlay`.
mkdir -p "$APP/Contents/Helpers"
cp -X "$BIN/InlayCLI" "$APP/Contents/Helpers/inlay"
# The agent skill file; `inlay describe --skill` prints it.
install -m 0644 docs/agents/inlay-skill.md "$APP/Contents/Resources/inlay-skill.md"
# The short skill (SKILL.md) that the app and `describe --skill --install` put in agents' skills
# folders, with the guide above beside it as reference.md.
install -m 0644 skills/inlay/SKILL.md "$APP/Contents/Resources/inlay-skill-small.md"
strip -x "$APP/Contents/MacOS/Inlay"
strip "$APP/Contents/Helpers/inlay"   # exports nothing, so every symbol can go (~50 KB)
xattr -cr "$APP"
# The app was called Snapline. Its bundle identifier and signing identity keep that name on purpose:
# Screen Recording and Accessibility grants (TCC), settings, Caches, capture history and the login
# item are all tied to them, so renaming them would make everyone grant permissions again.
# Nested code is signed first, with the same identity, then the bundle that seals it.
codesign --force --sign "Snapline Dev" --identifier dev.snapline.inlay "$APP/Contents/Helpers/inlay"
codesign --force --sign "Snapline Dev" --identifier dev.snapline.Snapline "$APP"
codesign --verify --deep --strict "$APP"
du -sh "$APP"
