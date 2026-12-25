#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES Playlist Studio.app"
EXECUTABLE="MoroWavesPlaylistStudio"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

/usr/bin/swiftc -O -parse-as-library "$ROOT/MoroWavesApp.swift" "$ROOT/GeminiService.swift" "$ROOT/AutomationSupport.swift" -o "$APP/Contents/MacOS/$EXECUTABLE" -framework SwiftUI -framework AppKit -framework Security
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"

# Build the macOS app icon from the square source artwork.
ICON_SOURCE="$ROOT/AppIcon.png"
if [[ -f "$ICON_SOURCE" ]]; then
  ICONSET="$OUT/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 128 256 512; do
    /usr/bin/sips -z "$SIZE" "$SIZE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    /usr/bin/sips -z "$DOUBLE" "$DOUBLE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  /usr/bin/iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
chmod 755 "$APP/Contents/MacOS/$EXECUTABLE"

PLIST_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")
if [[ "$PLIST_EXECUTABLE" != "$EXECUTABLE" || ! -x "$APP/Contents/MacOS/$EXECUTABLE" ]]; then
  echo "앱 실행 파일 또는 CFBundleExecutable 설정이 올바르지 않습니다." >&2
  exit 1
fi

/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
echo "Built and verified: $APP"
