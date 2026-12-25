#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES YouTube Publisher.app"
BUILT="$ROOT/youtube-publisher/build/MORO WAVES YouTube Publisher.app"
[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS 전용입니다."; exit 1; }
command -v swiftc >/dev/null || { echo "Xcode Command Line Tools가 필요합니다."; exit 1; }
mkdir -p "$HOME/Applications"
bash "$ROOT/youtube-publisher/build.sh"
[[ -x "$BUILT/Contents/MacOS/MoroWavesYouTubePublisher" ]] || { echo "빌드 실패"; exit 1; }
rm -rf "$APP"; ditto "$BUILT" "$APP"; xattr -cr "$APP" 2>/dev/null || true
codesign --force --deep --sign - "$APP"; codesign --verify --deep --strict "$APP"
echo "설치 완료: $APP"
open "$APP"