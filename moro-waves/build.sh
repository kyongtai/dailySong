#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES Playlist Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/usr/bin/swiftc -O -parse-as-library "$ROOT/MoroWavesApp.swift" -o "$APP/Contents/MacOS/MoroWavesPlaylistStudio" -framework SwiftUI -framework AppKit
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
/usr/bin/codesign --force --deep --sign - "$APP" >/dev/null
printf 'Built: %s\n' "$APP"
