#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES YouTube Publisher.app"
EXECUTABLE="MoroWavesYouTubePublisher"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -parse-as-library "$ROOT/PublisherApp.swift" -o "$APP/Contents/MacOS/$EXECUTABLE" -framework SwiftUI -framework AppKit -framework Network -framework Security
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
chmod 755 "$APP/Contents/MacOS/$EXECUTABLE"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "Built: $APP"