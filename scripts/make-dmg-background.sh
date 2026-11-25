#!/bin/zsh
# Render Packaging/dmg-background.svg to Packaging/dmg-background.tiff, with a 2x image for Retina displays.
# Needs rsvg-convert (brew install librsvg).
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
rsvg-convert -w 660 -h 400 Packaging/dmg-background.svg -o "$TMP/1x.png"
rsvg-convert -w 1320 -h 800 Packaging/dmg-background.svg -o "$TMP/2x.png"
sips -s format tiff "$TMP/1x.png" --out "$TMP/1x.tiff" >/dev/null
sips -s format tiff -s dpiWidth 144 -s dpiHeight 144 "$TMP/2x.png" --out "$TMP/2x.tiff" >/dev/null
tiffutil -cathidpicheck "$TMP/1x.tiff" "$TMP/2x.tiff" -out Packaging/dmg-background.tiff
echo "→ Packaging/dmg-background.tiff"
