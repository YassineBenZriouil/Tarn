#!/bin/bash
# Regenerates Resources/AppIcon.icns and docs/icon.png (1024 px) from scripts/make-icon.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift scripts/make-icon.swift "$WORK"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET" Resources docs
for size in 16 32 128 256 512; do
    cp "$WORK/$size.png" "$ICONSET/icon_${size}x${size}.png"
    cp "$WORK/$((size * 2)).png" "$ICONSET/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
cp "$WORK/1024.png" docs/icon.png
echo "Wrote Resources/AppIcon.icns and docs/icon.png"
