#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO dailySong.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HOME/.config/dailysong" "$HOME/Applications"

echo "앱을 사용자 응용 프로그램 폴더에 설치합니다..."
swiftc -parse-as-library "$ROOT/macos/client/DailySongClient.swift" -o "$APP/Contents/MacOS/DailySongClient" -framework SwiftUI -framework AppKit
cp "$ROOT/macos/client/Info.plist" "$APP/Contents/Info.plist"

ICON_PNG="$ROOT/macos/client/AppIcon.png"
if [[ -f "$ICON_PNG" ]]; then
  ICONSET="$ROOT/macos/client/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 64 128 256 512; do
    sips -z "$SIZE" "$SIZE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z "$DOUBLE" "$DOUBLE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
fi

printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
chmod +x "$ROOT/macos/run_daily.sh" "$ROOT/macos/show-popup.sh" "$ROOT/macos/client-control.sh"

echo "설치 완료: $APP"
echo "관리자 암호 없이 업데이트할 수 있습니다."
