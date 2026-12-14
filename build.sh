#!/bin/bash
# SunoForge — build en une commande : ./build.sh
# Produit un SunoForge.app UNIVERSEL (Apple Silicon + Intel), sans dépendance externe.
# Option : INSTALL=1 ./build.sh installe dans ~/Applications au lieu d'ouvrir depuis le dépôt.
set -e
cd "$(dirname "$0")"
HERE="$PWD"
APP="SunoForge.app"
LAME_LIB="lame-3.100/libmp3lame/.libs/libmp3lame.a"

# 1) Encodeur LAME 3.100, statique et universel (arm64 + x86_64)
if [ ! -f "$LAME_LIB" ] || ! lipo -info "$LAME_LIB" 2>/dev/null | grep -q x86_64; then
    echo "[1/3] Compilation de libmp3lame (universelle)…"
    [ -f lame-3.100.tar.gz ] || curl -fL -o lame-3.100.tar.gz \
        https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz
    rm -rf lame-3.100
    tar xzf lame-3.100.tar.gz
    (cd lame-3.100 \
      && ./configure --enable-static --disable-shared --with-pic --disable-frontend \
           --disable-mp3rtp CFLAGS="-O2 -w -arch arm64 -arch x86_64" >/dev/null \
      && make -C mpglib >/dev/null \
      && make -C libmp3lame -j"$(sysctl -n hw.ncpu)" >/dev/null)
else
    echo "[1/3] libmp3lame universelle déjà construite."
fi

# 2) Application Swift — un binaire par tranche d'architecture, puis lipo
echo "[2/3] Compilation de SunoForge (arm64 + x86_64)…"
mkdir -p build
COMMON=(-import-objc-header LameBridge.h -Xcc -I"$HERE/lame-3.100/include"
        -L"$HERE/lame-3.100/libmp3lame/.libs" -lmp3lame
        -framework AppKit -framework AVFoundation -framework UniformTypeIdentifiers)
swiftc -O main.swift -target arm64-apple-macos13.0  "${COMMON[@]}" -o build/SunoForge-arm64
swiftc -O main.swift -target x86_64-apple-macos13.0 "${COMMON[@]}" -o build/SunoForge-x86_64
lipo -create -output build/SunoForge build/SunoForge-arm64 build/SunoForge-x86_64

# 3) Assemblage du .app
echo "[3/3] Assemblage de $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/SunoForge "$APP/Contents/MacOS/SunoForge"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force -s - "$APP" 2>/dev/null || true

# relancer proprement (open ne remplace pas une instance déjà lancée)
osascript -e 'tell application "SunoForge" to quit' 2>/dev/null || true
sleep 1
if [ "${INSTALL:-0}" = "1" ]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/SunoForge.app"
    cp -R "$APP" "$HOME/Applications/"
    open "$HOME/Applications/SunoForge.app"
    echo "Installé : $HOME/Applications/$APP"
else
    open "$APP"
    echo "Terminé : $HERE/$APP — $(lipo -info build/SunoForge)"
fi
