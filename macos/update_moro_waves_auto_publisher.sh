#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Auto Publisher.app"
EXECUTABLE="$APP/Contents/MacOS/MoroWavesAutoPublisher"
LOG_DIR="$HOME/dailySong/AutomationData"
LOG="$LOG_DIR/auto-publisher-update.log"

mkdir -p "$LOG_DIR"
exec > >(tee -a "$LOG") 2>&1

[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS 전용입니다."; exit 1; }

echo "[1/4] GitHub에서 최신 버전을 확인합니다."
cd "$ROOT"
git pull --ff-only origin main

echo "[2/4] 새 버전을 빌드합니다. 빌드가 끝날 때까지 현재 앱을 유지합니다."
bash "$ROOT/moro-waves-auto-publisher/build.sh"

echo "[3/4] 앱을 교체하기 위해 현재 창을 닫습니다."
osascript -e 'tell application id "com.moro.waves-auto-publisher" to quit' >/dev/null 2>&1 || true
for _ in {1..30}; do
  if ! pgrep -f "$EXECUTABLE" >/dev/null 2>&1; then break; fi
  sleep 1
done
if pgrep -f "$EXECUTABLE" >/dev/null 2>&1; then
  echo "기존 앱이 종료되지 않아 업데이트를 중단합니다."
  exit 1
fi

echo "[4/4] 새 버전을 설치하고 자동 실행을 등록합니다."
SKIP_BUILD=1 SKIP_QUIT=1 bash "$ROOT/macos/install_moro_waves_auto_publisher.sh"

echo "업데이트 설치 완료. LaunchAgent가 새 앱을 한 번 실행합니다."
