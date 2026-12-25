#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES YouTube Publisher.app"
BUILT="$ROOT/youtube-publisher/build/MORO WAVES YouTube Publisher.app"
BUNDLE_ID="com.moro.youtube-publisher"
EXECUTABLE="$APP/Contents/MacOS/MoroWavesYouTubePublisher"
[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS 전용입니다."; exit 1; }
command -v swiftc >/dev/null || { echo "Xcode Command Line Tools가 필요합니다."; exit 1; }
mkdir -p "$HOME/Applications"

# 새 앱을 먼저 빌드한다. 빌드 실패 시 현재 실행 중인 앱은 건드리지 않는다.
echo "앱 빌드를 시작합니다."
bash "$ROOT/youtube-publisher/build.sh"
echo "앱 빌드가 완료되었습니다."
[[ -x "$BUILT/Contents/MacOS/MoroWavesYouTubePublisher" ]] || { echo "빌드 실패"; exit 1; }

# 실행 중인 기존 앱을 정상 종료한 뒤 교체해 중복 실행과 구버전 프로세스를 방지한다.
echo "기존 앱을 종료하고 새 버전을 설치합니다."
if pgrep -f "$EXECUTABLE" >/dev/null 2>&1; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in {1..30}; do
    pgrep -f "$EXECUTABLE" >/dev/null 2>&1 || break
    sleep 1
  done
  if pgrep -f "$EXECUTABLE" >/dev/null 2>&1; then
    echo "실행 중인 앱이 종료되지 않아 설치를 중단했습니다." >&2
    exit 1
  fi
fi

rm -rf "$APP"
ditto "$BUILT" "$APP"
xattr -cr "$APP" 2>/dev/null || true
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "설치 완료: $APP"

# LaunchServices를 통해 한 번만 실행한다. -n 옵션은 사용하지 않는다.
open -a "$APP"
