#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO dailySong.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HOME/.config/dailysong" "$HOME/Applications"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi
swiftc -parse-as-library "$ROOT/macos/client/DailySongClient.swift" -o "$APP/Contents/MacOS/DailySongClient" -framework SwiftUI -framework AppKit
cp "$ROOT/macos/client/Info.plist" "$APP/Contents/Info.plist"

ICON_PNG="$ROOT/macos/client/AppIcon.png"
if [[ -f "$ICON_PNG" ]]; then
  ICONSET="$ROOT/macos/client/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 64 128 256 512; do
    sips -z "$SIZE" "$SIZE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z "$DOUBLE" "$DOUBLE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
else
  echo "아이콘 파일 없음: $ICON_PNG (아이콘 없이 설치합니다)"
fi

printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
chmod +x "$ROOT/macos/run_daily.sh" "$ROOT/macos/show-popup.sh" "$ROOT/macos/client-control.sh"
echo "설치 완료: $APP"
echo "Finder의 ~/Applications 또는 Dock에서 실행할 수 있습니다."
echo "open \"$APP\""
