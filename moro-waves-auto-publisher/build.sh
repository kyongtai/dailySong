#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES Auto Publisher.app"
EXECUTABLE="MoroWavesAutoPublisher"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
/usr/bin/swiftc -O -parse-as-library "$ROOT/AutoPublisherApp.swift" "$ROOT/GeminiService.swift" "$ROOT/AutomationSupport.swift" -o "$APP/Contents/MacOS/$EXECUTABLE" -framework SwiftUI -framework AppKit -framework Security -framework AVFoundation
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
chmod 755 "$APP/Contents/MacOS/$EXECUTABLE"
/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
echo "Built and verified: $APP"