#!/bin/bash
# Builds build/Tarn.app without needing Xcode: the agent, with the panel nested inside it as
# Contents/Helpers/TarnPanel.app. Then installs it over the copy in ~/Documents/App (if that
# folder exists, else /Applications) and opens it.
#
#   INSTALL=0      only build; releases and CI never install
#   UNIVERSAL=1    build for Intel Macs too (releases do)
#   SIGN_ID=<id>   sign with this identity ("-" is ad hoc)
#   SCRATCH=<dir>  SwiftPM's build folder, .build by default
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL="${INSTALL:-1}"
[ -z "${CI:-}" ] || INSTALL=0

# 1. Both executables.
FLAGS=(-c release --scratch-path "${SCRATCH:-.build}")
if [ "${UNIVERSAL:-0}" = 1 ]; then FLAGS+=(--arch arm64 --arch x86_64); fi
swift build "${FLAGS[@]}" --product Tarn
swift build "${FLAGS[@]}" --product TarnPanel
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)"

# 2. The bundle.
APP="build/Tarn.app"
PANEL="$APP/Contents/Helpers/TarnPanel.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$PANEL/Contents/MacOS" "$PANEL/Contents/Resources"
cp "$BIN/Tarn" "$APP/Contents/MacOS/Tarn"
cp "$BIN/TarnPanel" "$PANEL/Contents/MacOS/TarnPanel"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Panel-Info.plist "$PANEL/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/AppIcon.icns "$PANEL/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/LICENSE"
# The panel always carries the app's version, so only Resources/Info.plist needs bumping.
for key in CFBundleShortVersionString CFBundleVersion; do
    value="$(/usr/libexec/PlistBuddy -c "Print :$key" Resources/Info.plist)"
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$PANEL/Contents/Info.plist"
done

# 3. Signing, inside out: the panel, then the app that seals it. Local installs use the Mac's
#    Apple Development identity when it has one, so what macOS remembers about Tarn (login item,
#    folder access) survives rebuilds: an ad hoc signature changes with every build.
SIGN="${SIGN_ID:-}"
if [ -z "$SIGN" ] && [ "$INSTALL" = 1 ]; then
    SIGN="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ && !id {id = $2} END {print id}')"
fi
SIGN="${SIGN:--}"
codesign --force --options runtime --sign "$SIGN" "$PANEL"
codesign --force --options runtime --sign "$SIGN" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $PWD/$APP"

# 4. Install. The old copy stays until the new one is in place, so a failure loses nothing.
if [ "$INSTALL" != 1 ]; then exit 0; fi
if [ -d "$HOME/Documents/App" ]; then FOLDER="$HOME/Documents/App"; else FOLDER="/Applications"; fi
DEST="$FOLDER/Tarn.app"

# The processes running exactly this executable, never another copy or a similar name.
pids_of() {
    ps -axo pid=,comm= | EXE="$1" awk '{pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == ENVIRON["EXE"]) print pid}'
}
# SIGTERM, then wait. The panel finishes a running import before it exits, so it may take a while.
quit() {
    local exe="$1" seconds="$2" pid
    for pid in $(pids_of "$exe"); do kill -TERM "$pid" 2>/dev/null || true; done
    for _ in $(seq $((seconds * 10))); do
        if [ -z "$(pids_of "$exe")" ]; then return 0; fi
        sleep 0.1
    done
    echo "$(basename "$exe") is still running, so $DEST was not replaced. Try again in a moment." >&2
    return 1
}

NEW="$FOLDER/.Tarn.new.app"
OLD="$FOLDER/.Tarn.old.app"
rm -rf "$NEW"
trap 'rm -rf "$NEW"' EXIT
ditto "$APP" "$NEW"
quit "$DEST/Contents/Helpers/TarnPanel.app/Contents/MacOS/TarnPanel" 60
quit "$DEST/Contents/MacOS/Tarn" 10
if [ -d "$DEST" ]; then
    rm -rf "$OLD"
    mv "$DEST" "$OLD"
fi
if ! mv "$NEW" "$DEST"; then
    if [ -d "$OLD" ]; then mv "$OLD" "$DEST"; fi
    exit 1
fi
rm -rf "$OLD"
open "$DEST"
echo "Installed $DEST"
