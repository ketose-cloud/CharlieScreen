#!/bin/bash
# Baut CharlieScreen.app aus dem Swift-Paket.
#   scripts/make-app.sh <Ausgabeordner> [arm64|x86_64|universal]
# Ergebnis: <Ausgabeordner>/CharlieScreen.app (ad hoc signiert; install-macos.command signiert ggf. neu).
# Braucht nur die Xcode Command Line Tools (swift, codesign, iconutil, sips).
set -euo pipefail

OUT="${1:-dist}"
ARCH="${2:-$(uname -m)}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
APP="$OUT/CharlieScreen.app"
cd "$ROOT"

echo "CharlieScreen $VERSION – Build ($ARCH)"
if [ "$ARCH" = "universal" ]; then
    swift build -c release --arch arm64 --arch x86_64
    BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/CharlieScreen"
else
    swift build -c release --arch "$ARCH"
    BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)/CharlieScreen"
fi
[ -x "$BIN" ] || { echo "Programm nicht gefunden: $BIN"; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CharlieScreen"
sed "s/__VERSION__/$VERSION/g" "$ROOT/scripts/Info.plist" > "$APP/Contents/Info.plist"

# App-Symbol: mit AppKit gezeichnet (scripts/make-icon.swift) – wenn das scheitert, geht es ohne
ICONSET="$(mktemp -d)/CharlieScreen.iconset"
mkdir -p "$ICONSET"
if swift "$ROOT/scripts/make-icon.swift" "$ICONSET/icon_512x512@2x.png" >/dev/null 2>&1; then
    for s in 16 32 128 256 512; do
        sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        if [ $s -lt 512 ]; then
            sips -z $((s * 2)) $((s * 2)) "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
        fi
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/CharlieScreen.icns" && echo "App-Symbol erstellt."
else
    echo "Hinweis: App-Symbol übersprungen."
fi

codesign --force --sign - "$APP"
echo "Gebaut: $APP"
