#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MORO WAVES Playlist Studio.app"
EXECUTABLE="MoroWavesPlaylistStudio"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

/usr/bin/swiftc -O -parse-as-library "$ROOT/MoroWavesApp.swift" "$ROOT/GeminiService.swift" -o "$APP/Contents/MacOS/$EXECUTABLE" -framework SwiftUI -framework AppKit -framework Security
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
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
