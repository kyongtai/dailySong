#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO dailySong.app"
mkdir -p "$APP/Contents/MacOS" "$HOME/.config/dailysong" "$HOME/Applications"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi
swiftc -parse-as-library "$ROOT/macos/client/DailySongClient.swift" -o "$APP/Contents/MacOS/DailySongClient" -framework SwiftUI -framework AppKit
cp "$ROOT/macos/client/Info.plist" "$APP/Contents/Info.plist"
printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
chmod +x "$ROOT/macos/run_daily.sh" "$ROOT/macos/show-popup.sh" "$ROOT/macos/client-control.sh"
echo "설치 완료: $APP"
echo "Finder의 응용 프로그램이 아니라 ~/Applications에서 실행하거나 다음 명령을 사용하세요:"
echo "open \"$APP\""
