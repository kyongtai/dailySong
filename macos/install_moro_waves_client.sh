#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Playlist Studio.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Xcode Command Line Tools가 필요합니다. 터미널에서 xcode-select --install 을 실행하세요." >&2
  exit 1
fi

mkdir -p "$HOME/Applications" "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "MORO WAVES 앱을 빌드하고 설치합니다..."
bash "$ROOT/moro-waves/build.sh"
rm -rf "$APP"
ditto "$ROOT/moro-waves/build/MORO WAVES Playlist Studio.app" "$APP"
chmod +x "$APP/Contents/MacOS/MoroWavesPlaylistStudio"
echo "설치 완료: $APP"
echo "실행: open \"$APP\""
