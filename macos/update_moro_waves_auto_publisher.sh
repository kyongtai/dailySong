#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Auto Publisher.app"

[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS 전용입니다."; exit 1; }

echo "실행 중인 MORO WAVES Auto Publisher를 종료합니다..."
osascript -e 'tell application id "com.moro.waves-auto-publisher" to quit' >/dev/null 2>&1 || true
sleep 2

cd "$ROOT"
echo "GitHub main에서 최신 Auto Publisher 코드를 가져옵니다..."
git pull --ff-only origin main

echo "최신 Auto Publisher를 빌드하고 설치합니다..."
bash "$ROOT/macos/install_moro_waves_auto_publisher.sh"

echo "업데이트 완료: $APP"
