#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Playlist Studio.app"

cd "$ROOT"
echo "GitHub main에서 최신 MORO WAVES 코드를 가져옵니다..."
git pull --ff-only origin main

echo "실행 중인 MORO WAVES 앱을 종료합니다..."
osascript -e 'tell application "MORO WAVES Playlist Studio" to quit' >/dev/null 2>&1 || true
sleep 2

echo "최신 버전을 빌드하고 설치합니다..."
bash "$ROOT/macos/install_moro_waves_client.sh"

echo "업데이트 완료. 새 앱을 실행합니다."
open "$APP"
