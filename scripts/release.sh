#!/bin/bash
# Builds dist/Tarn.zip for a GitHub release: universal (Apple silicon and Intel), plus its
# SHA-256. With a Developer ID it's signed for distribution and notarised, so it opens without
# a warning however it was downloaded:
#
#   TARN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   TARN_NOTARY_PROFILE=tarn   # once: xcrun notarytool store-credentials tarn
#
# Without them the app is signed ad hoc; a browser download then needs "Open Anyway" once.
# The zip's name is fixed, with no version: download links point at releases/latest/download/Tarn.zip.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)"
IDENTITY="${TARN_IDENTITY:-}"
PROFILE="${TARN_NOTARY_PROFILE:-}"
# Ad hoc whatever SIGN_ID says: a development signature must never ship.
UNIVERSAL=1 INSTALL=0 SIGN_ID=- ./scripts/build.sh
APP="build/Tarn.app"
PANEL="$APP/Contents/Helpers/TarnPanel.app"

if [ -n "$IDENTITY" ]; then
    # Inside out: the panel first, then the app that seals it.
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$PANEL"
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
fi
codesign --verify --deep --strict "$APP"
for binary in "$APP/Contents/MacOS/Tarn" "$PANEL/Contents/MacOS/TarnPanel"; do
    echo "$(basename "$binary"): $(lipo -archs "$binary"), macOS $(vtool -show-build "$binary" | awk '/minos/ && !v {v = $2} END {print v}')+"
done

mkdir -p dist
ZIP="dist/Tarn.zip"
# No resource forks or extended attributes: as AppleDouble "._" files they'd land inside the
# bundle when unzipped by anything but ditto or Archive Utility, and break its signature.
pack() {
    rm -f "$ZIP"
    ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
}
pack

if [ -n "$IDENTITY" ] && [ -n "$PROFILE" ]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$APP"
    pack
    spctl --assess --type execute --verbose "$APP"
fi

(cd dist && shasum -a 256 Tarn.zip > Tarn.zip.sha256)
echo "Tarn $VERSION: $ZIP ($(du -h "$ZIP" | cut -f1)), SHA-256 $(cut -c1-16 dist/Tarn.zip.sha256)…"
