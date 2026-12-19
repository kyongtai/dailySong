#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_APP="$HOME/Applications/MORO dailySong.app"
APP="/Applications/MORO dailySong.app"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources" "$HOME/.config/dailysong" "$HOME/Applications"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi

swiftc -parse-as-library "$ROOT/macos/client/DailySongClient.swift" -o "$BUILD_APP/Contents/MacOS/DailySongClient" -framework SwiftUI -framework AppKit
cp "$ROOT/macos/client/Info.plist" "$BUILD_APP/Contents/Info.plist"

ICON_PNG="$ROOT/macos/client/AppIcon.png"
if [[ -f "$ICON_PNG" ]]; then
  ICONSET="$ROOT/macos/client/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 64 128 256 512; do
    sips -z "$SIZE" "$SIZE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z "$DOUBLE" "$DOUBLE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$BUILD_APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
else
  echo "아이콘 파일 없음: $ICON_PNG (아이콘 없이 설치합니다)"
fi

printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
chmod +x "$ROOT/macos/run_daily.sh" "$ROOT/macos/show-popup.sh" "$ROOT/macos/client-control.sh"

echo "/Applications에 앱을 설치합니다. 관리자 암호를 입력해야 할 수 있습니다."
sudo rm -rf "$APP"
sudo ditto "$BUILD_APP" "$APP"
echo "설치 완료: $APP"
echo "Finder > 응용 프로그램에서 MORO dailySong을 실행하면 됩니다."
echo "open \"$APP\""
