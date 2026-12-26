#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES Auto Publisher.app"
EXECUTABLE="MoroWavesAutoPublisher"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/usr/bin/swift "$ROOT/generate_icon.swift" "$OUT"
ICONSET="$OUT/MoroWavesIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" "128 128x128" "256 128x128@2x" "256 256x256" "512 256x256@2x" "512 512x512" "1024 512x512@2x"; do
  size="${spec%% *}"
  name="${spec#* }"
  /usr/bin/sips -z "$size" "$size" "$OUT/MoroWavesIcon.png" --out "$ICONSET/icon_${name}.png" >/dev/null
done
/usr/bin/iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
/usr/bin/swiftc -O -parse-as-library "$ROOT/AutoPublisherApp.swift" "$ROOT/GeminiService.swift" "$ROOT/AutomationSupport.swift" -o "$APP/Contents/MacOS/$EXECUTABLE" -framework SwiftUI -framework AppKit -framework Security -framework AVFoundation
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
chmod 755 "$APP/Contents/MacOS/$EXECUTABLE"
SIGNING_IDENTITY="$(bash "$ROOT/../macos/ensure_auto_publisher_signing.sh")"
echo "Persistent signing identity: $SIGNING_IDENTITY"
/usr/bin/codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP"
echo "Code-signing identity details (for Keychain prompt diagnosis):"\n/usr/bin/codesign -dv --verbose=4 "$APP" 2>&1 | /usr/bin/grep -E "^(Identifier|CDHash|Authority|TeamIdentifier)=" || true\necho "Designated requirement:"\n/usr/bin/codesign -dr - "$APP" 2>&1 || true\n/usr/bin/codesign --verify --deep --strict "$APP"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
echo "Built and verified: $APP"