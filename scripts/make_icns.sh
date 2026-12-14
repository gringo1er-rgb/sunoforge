#!/bin/bash
# Régénère AppIcon.icns à partir de scripts/make_icon.swift (1024 px → iconset → icns)
set -e
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
swiftc scripts/make_icon.swift -o "$TMP/mkicon" \
    -framework CoreGraphics -framework CoreText -framework ImageIO \
    -framework UniformTypeIdentifiers -framework Foundation
(cd "$TMP" && "$TMP/mkicon")
PNG="$TMP/icon_1024.png"
[ -f "$PNG" ] || { echo "échec de génération du PNG"; exit 1; }
mkdir -p "$TMP/AppIcon.iconset"
for s in 16 32 128 256 512; do
    sips -z $s $s "$PNG" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s*2)); sips -z $d $d "$PNG" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o AppIcon.icns
echo "AppIcon.icns généré."
